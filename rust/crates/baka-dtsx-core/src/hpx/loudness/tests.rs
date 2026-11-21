use super::*;

#[test]
fn fused_log10_is_finite_across_positive_normal_and_subnormal_inputs() {
    assert_eq!(log10::positive(1.), 0.);
    for x in [
        f32::from_bits(1),
        f32::MIN_POSITIVE,
        1e-14,
        0.1,
        0.5,
        2.,
        10.,
        100.,
        10000.,
        f32::MAX,
    ] {
        let result = log10::positive(x);
        assert!(result.is_finite());
        assert!((f64::from(result) - f64::from(x).log10()).abs() < 0.000004);
    }
}

#[test]
#[ignore = "requires BAKA_HPX_LOG10_ORACLE with frozen runtime observations"]
fn original_runtime_log10_fused_rounding() {
    let path = std::env::var_os("BAKA_HPX_LOG10_ORACLE").expect("runtime oracle");
    let bytes = std::fs::read(path).unwrap();
    assert_eq!(bytes.len(), 65544 * 8);
    for b in bytes.as_chunks::<8>().0.iter() {
        let input = u32::from_le_bytes(b[..4].try_into().unwrap());
        let expected = u32::from_le_bytes(b[4..].try_into().unwrap());
        assert_eq!(
            log10::positive(f32::from_bits(input)).to_bits(),
            expected,
            "input {input:08x}"
        );
    }
}

#[test]
fn compensation_target_tracks_internal_target_and_active_processing() {
    for (enabled, discard, target) in [
        (true, false, Some(-24)),
        (false, false, None),
        (true, true, None),
        (false, true, None),
    ] {
        let mut config = profile(OutputLayout::Stereo, false);
        config.controls.enabled = enabled;
        config.controls.process_discard = discard;
        assert_eq!(
            LoudnessProcessor::new(config).compensation_target_db(),
            target
        );
    }
}

#[test]
#[ignore = "requires BAKA_HPX_LOUDNESS_ORACLE with local licensed SDK observations"]
fn original_sdk_loudness_pcm_and_analysis_history() {
    let path = std::path::PathBuf::from(
        std::env::var_os("BAKA_HPX_LOUDNESS_ORACLE").expect("local oracle directory"),
    );
    let read = |name| std::fs::read(path.join(name)).unwrap();
    let words = |b: Vec<u8>| {
        b.as_chunks::<4>()
            .0
            .iter()
            .map(|b| u32::from_le_bytes(*b))
            .collect::<Vec<_>>()
    };
    let mut p =
        LoudnessProcessor::new(LoudnessProfile::from_bytes(&read("loudness.profile")).unwrap());
    let input = words(read("sdk.f32.loudness-input"));
    let pcm = words(read("sdk.f32.loudness"));
    let history = words(read("sdk.f32.loudness-history"));
    let n = p.input_layout().channels() * FRAMES;
    assert!(!input.is_empty() && input.len().is_multiple_of(n));
    assert_eq!(pcm.len(), input.len());
    assert_eq!(history.len(), input.len() / n * 7);
    let mut out = vec![0.; n];
    for (b, x) in input.chunks_exact(n).enumerate() {
        for (o, &v) in out.iter_mut().zip(x) {
            *o = f32::from_bits(v);
            assert!(o.is_finite());
        }
        // This is already validated original APP intermediate PCM, not external
        // user input. Like the integrated chain, do not reapply external bounds.
        p.process_validated(&mut out);
        assert_eq!(
            out.iter().map(|v| v.to_bits()).collect::<Vec<_>>(),
            pcm[b * n..(b + 1) * n],
            "PCM block {b}"
        );
        let h = &p.history;
        let actual = [
            h.peak.to_bits(),
            h.long.to_bits(),
            h.short.to_bits(),
            h.gain.to_bits(),
            h.gain_db.to_bits(),
            h.loudness.to_bits(),
            p.position as u32,
        ];
        assert_eq!(actual, history[b * 7..(b + 1) * 7], "analysis block {b}");
    }
}

pub(crate) fn profile(layout: OutputLayout, high: bool) -> LoudnessProfile {
    let mut weights = vec![1.; layout.channels()];
    if weights.len() > 2 {
        weights[3] = 0.;
    }
    LoudnessProfile::new(
        layout,
        LoudnessControls {
            enabled: true,
            process_discard: false,
            high_latency: high,
            target_db: -24,
            ratio_q15: 32767,
            max_gain_db: 30,
            upper_db: 0,
            lower_db: 0,
            freeze_tenths: 0,
            quiet_db: -75,
            attack: 80,
            release: 500,
            compressor_threshold_db: 3,
            compressor_ratio_q15: 26214,
            limiter_ceiling_db: -2,
            limiter_enabled: true,
        },
        [[0., 0., 1., 0., 0.]; 2],
        &weights,
    )
    .unwrap()
}
fn signal(block: usize, c: usize) -> Vec<f32> {
    (0..FRAMES * c)
        .map(|i| ((i + block * 41) % 199) as f32 / 20. - 4.)
        .collect()
}

#[test]
fn explicit_rate_preserves_fixed_lookahead_and_three_second_peak_hold() {
    let base = profile(OutputLayout::Stereo, false);
    let rate44 = LoudnessProfile::with_sample_rate(
        base.layout,
        base.controls,
        base.filters,
        &base.weights[..2],
        44100,
    )
    .unwrap();
    assert_eq!(rate44.sample_rate(), 44100);
    let mut p = LoudnessProcessor::new(rate44);
    assert_eq!(p.latency_frames(), 256);
    p.history.peak = 0.;
    for _ in 0..2068 {
        p.analyze(-80., -80.);
    }
    assert_eq!(p.history.hold, 2068);
    p.analyze(-80., -80.);
    assert_eq!(p.history.hold, 2068);
    p.reset();
    assert_eq!(p.clone().sample_rate(), 44100);
    for rate in [0, 32000, 88200, 96000] {
        assert!(
            LoudnessProfile::with_sample_rate(
                base.layout,
                base.controls,
                base.filters,
                &base.weights[..2],
                rate
            )
            .is_err()
        );
    }
}

#[test]
fn disabled_keeps_exact_delay_while_discard_freezes_history() {
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround514,
    ] {
        for high in [false, true] {
            let c = layout.channels();
            let mut p = profile(layout, high);
            p.controls.enabled = false;
            let mut delayed = LoudnessProcessor::new(p.clone());
            let blocks = delayed.latency_frames() / FRAMES;
            p.controls.process_discard = true;
            let mut bypass = LoudnessProcessor::new(p);
            assert_eq!(bypass.latency_frames(), 0);
            for b in 0..80 {
                let x = signal(b, c);
                let mut y = vec![99.; x.len() + 1];
                bypass.process_into(&x, &mut y).unwrap();
                assert_eq!(&y[..x.len()], x);
                assert_eq!(y[x.len()], 99.);
                delayed.process_into(&x, &mut y).unwrap();
                let want = if b < blocks {
                    vec![0.; x.len()]
                } else {
                    signal(b - blocks, c)
                };
                assert_eq!(&y[..x.len()], want);
            }
            assert_eq!(bypass.history.gain, 0.);
            assert!(bypass.delay.iter().all(|x| *x == 0.));
            assert_eq!(bypass.history.peak, -80.);
            assert_ne!(delayed.history.peak, -80.);
            assert_ne!(delayed.history.gain, 0.);
        }
    }
}

#[test]
fn power_uses_f32_squares_f64_sum_and_ignores_lfe_only_in_analysis() {
    let mut p = LoudnessProcessor::new(profile(OutputLayout::Surround51, false));
    let mut x = signal(3, 6);
    let power = p.power(&x);
    for f in x.as_chunks_mut::<6>().0.iter_mut() {
        f[3] = 16.;
    }
    assert_eq!(p.power(&x), power);
    let total: f64 = [2, 0, 1, 4, 5]
        .iter()
        .map(|&c| {
            x.as_chunks::<6>()
                .0
                .iter()
                .map(|f| f64::from(f[c] * f[c]))
                .sum::<f64>()
        })
        .sum();
    assert_eq!(
        power,
        (libm::log10f((total / 64.) as f32) * 10. - 0.691).max(-80.)
    );
    let mut lfe = vec![0.; 384];
    for f in lfe.as_chunks_mut::<6>().0.iter_mut() {
        f[3] = 0.5;
    }
    let mut y = vec![0.; 384];
    for _ in 0..5 {
        p.process_into(&lfe, &mut y).unwrap();
    }
    assert!(y.as_chunks::<6>().0.iter().any(|f| f[3] != 0.));
    assert_eq!(p.power(&lfe), -80.);
}

#[test]
fn clone_reset_and_rejected_blocks_preserve_all_state() {
    let config = profile(OutputLayout::Surround514, true);
    let mut p = LoudnessProcessor::new(config.clone());
    let mut out = vec![0.; 640];
    for b in 0..63 {
        p.process_into(&signal(b, 10), &mut out).unwrap();
    }
    let mut restored = p.clone();
    let mut other = out.clone();
    let mut bad = signal(64, 10);
    bad[639] = f32::NAN;
    let before = out.clone();
    assert_eq!(p.process_into(&bad, &mut out), Err(Error::Samples));
    assert_eq!(out, before);
    assert_eq!(p.process_into(&bad[..638], &mut out), Err(Error::Buffer));
    for b in 64..190 {
        let x = signal(b, 10);
        p.process_into(&x, &mut out).unwrap();
        restored.process_into(&x, &mut other).unwrap();
        assert_eq!(out, other);
    }
    restored.reset();
    let mut fresh = LoudnessProcessor::new(config);
    for b in 0..80 {
        let x = signal(b, 10);
        restored.process_into(&x, &mut out).unwrap();
        fresh.process_into(&x, &mut other).unwrap();
        assert_eq!(out, other);
    }
}

#[test]
fn limiter_bounds_overload_and_quiet_signal_does_not_run_gain_away() {
    for high in [false, true] {
        let mut p = LoudnessProcessor::new(profile(OutputLayout::Stereo, high));
        let mut y = [0.; 128];
        for b in 0..4000 {
            let x = if b < 1000 {
                [16.; 128]
            } else if b < 2000 {
                [1e-10; 128]
            } else {
                [0.05; 128]
            };
            p.process_into(&x, &mut y).unwrap();
            assert!(
                y.iter()
                    .all(|v| v.is_finite() && v.abs() <= p.ceiling + f32::EPSILON)
            );
            assert!(p.history.loudness >= -54.);
        }
        assert!(y[127] > 0. && y[127] <= p.ceiling);
    }
}

#[test]
fn profile_rejects_unknown_branches_and_invalid_bounds() {
    let mut b = Vec::from(*b"BHPXLC01");
    let words: [u32; 33] = [
        48000,
        2,
        1,
        0,
        0,
        0,
        (-24_i32) as u32,
        32767,
        30,
        0,
        0,
        0,
        (-75_i32) as u32,
        80,
        500,
        3,
        26214,
        0,
        (-2_i32) as u32,
        1,
        0,
        0,
        0,
        1_f32.to_bits(),
        0,
        0,
        0,
        0,
        1_f32.to_bits(),
        0,
        0,
        1_f32.to_bits(),
        1_f32.to_bits(),
    ];
    for w in words {
        b.extend(w.to_le_bytes());
    }
    assert_eq!(b.len(), 140);
    assert!(LoudnessProfile::from_bytes(&b).is_ok());
    for offset in [8, 12, 16, 20, 24, 28, 76, 84, 88] {
        let mut invalid = b.clone();
        invalid[offset..offset + 4].copy_from_slice(&9_u32.to_le_bytes());
        assert!(
            LoudnessProfile::from_bytes(&invalid).is_err(),
            "offset {offset}"
        );
    }
    for n in 0..b.len() {
        assert!(LoudnessProfile::from_bytes(&b[..n]).is_err());
    }
    b.push(0);
    assert!(LoudnessProfile::from_bytes(&b).is_err());
    let mut p = profile(OutputLayout::Stereo, false);
    p.filters[0] = [0., 1., 1., 0., 0.];
    assert!(LoudnessProfile::new(p.layout, p.controls, p.filters, &[1., 1.]).is_err());
    assert!(
        LoudnessProfile::new(
            p.layout,
            p.controls,
            [[0., 0., 1., 0., 0.]; 2],
            &[f32::NAN, 1.]
        )
        .is_err()
    );
}

/// Opt-in local SDK differential test. No private fixtures are bundled.
#[test]
#[ignore = "requires BAKA_HPX_LOUDNESS_ORACLE with local licensed SDK observations"]
fn original_sdk_noise_and_shelf_history() {
    let path = std::path::PathBuf::from(
        std::env::var_os("BAKA_HPX_LOUDNESS_ORACLE").expect("local oracle directory"),
    );
    let read = |name| std::fs::read(path.join(name)).unwrap();
    let config = LoudnessProfile::from_bytes(&read("loudness.profile")).unwrap();
    let mut p = LoudnessProcessor::new(config);
    let words = |b: Vec<u8>| {
        b.as_chunks::<4>()
            .0
            .iter()
            .map(|x| u32::from_le_bytes(*x))
            .collect::<Vec<_>>()
    };
    let input: Vec<_> = words(read("sdk.f32.loudness-input"))
        .into_iter()
        .map(f32::from_bits)
        .collect();
    let expected = words(read("sdk.f32.noise-history"));
    let pcm = words(read("sdk.f32.loudness"));
    let n = p.input_layout().channels() * FRAMES;
    assert_eq!(expected.len(), input.len() / n * 274);
    assert_eq!(pcm.len(), input.len());
    let mut out = vec![0.; n];
    for (b, x) in input.chunks_exact(n).enumerate() {
        p.process_into(x, &mut out).unwrap();
        let history = &expected[b * 274..(b + 1) * 274];
        if let Some(noise) = &p.noise {
            for (i, (&actual, &want)) in noise.observation().iter().zip(history).enumerate() {
                assert_eq!(
                    actual,
                    want,
                    "noise block {b} word {i}: {} vs {}",
                    f32::from_bits(actual),
                    f32::from_bits(want)
                );
            }
        }
        let coefficients: Vec<_> = p
            .shelf
            .coefficients
            .iter()
            .flat_map(|f| f.iter().copied().chain([0.]))
            .map(f32::to_bits)
            .collect();
        assert_eq!(&coefficients, &history[262..], "shelf block {b}");
        assert_eq!(
            out.iter().map(|x| x.to_bits()).collect::<Vec<_>>(),
            pcm[b * n..(b + 1) * n],
            "PCM block {b}"
        );
    }
}

pub(crate) fn extended(layout: OutputLayout, high: bool) -> LoudnessProfile {
    profile(layout, high)
        .with_noise(NoiseProfile::new([60, 60, 70], [1.; WINDOW_FRAMES]).unwrap())
        .with_shaping(32767)
        .unwrap()
}

#[test]
fn noise_and_shelf_clone_reset_discard_and_error_isolation() {
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround514,
    ] {
        let config = extended(layout, true);
        let c = layout.channels();
        let mut output = vec![0.; c * FRAMES];
        let mut p = LoudnessProcessor::new(config.clone());
        for b in 0..79 {
            p.process_into(&signal(b, c), &mut output).unwrap();
        }
        let mut restored = p.clone();
        let mut other = output.clone();
        let mut bad = signal(79, c);
        bad[c * FRAMES - 1] = f32::NAN;
        let before = output.clone();
        assert_eq!(p.process_into(&bad, &mut output), Err(Error::Samples));
        assert_eq!(output, before);
        p.profile.controls.process_discard = true;
        for b in 0..50 {
            let x = signal(b, c);
            p.process_into(&x, &mut output).unwrap();
            assert_eq!(x, output);
        }
        p.profile.controls.process_discard = false;
        for b in 79..150 {
            let x = signal(b, c);
            p.process_into(&x, &mut output).unwrap();
            restored.process_into(&x, &mut other).unwrap();
            assert_eq!(output, other);
            assert_eq!(
                p.noise.as_ref().unwrap().observation(),
                restored.noise.as_ref().unwrap().observation()
            );
        }
        assert_ne!(p.shelf.db, 0.);
        restored.reset();
        let mut fresh = LoudnessProcessor::new(config);
        for b in 0..80 {
            let x = signal(b, c);
            restored.process_into(&x, &mut output).unwrap();
            fresh.process_into(&x, &mut other).unwrap();
            assert_eq!(output, other);
            assert_eq!(
                restored.noise.as_ref().unwrap().observation(),
                fresh.noise.as_ref().unwrap().observation()
            );
        }
    }
}

#[test]
fn noise_suppresses_quiet_gain_growth_but_allows_loud_attacks() {
    let mut normal = LoudnessProcessor::new(profile(OutputLayout::Stereo, false));
    let mut noise = LoudnessProcessor::new(extended(OutputLayout::Stereo, false));
    noise.noise.as_mut().unwrap().detected = true;
    for _ in 0..2000 {
        normal.analyze(-40., -40.);
        noise.analyze(-40., -40.);
    }
    assert!(normal.history.gain_db > 10.);
    assert!(noise.history.gain_db < 0.1);
    noise.analyze(-3., -3.);
    assert!(noise.history.loudness > -24.);
    // Disabled gain still advances classification, but shelf histories freeze.
    noise.profile.controls.enabled = false;
    let mut out = [0.; 128];
    noise.process_into(&[0.1; 128], &mut out).unwrap();
    assert_eq!(noise.noise.as_ref().unwrap().observation()[227], 1);
    assert_eq!(noise.shelf.db, 0.);
}

#[test]
fn extended_profiles_reject_truncation_nonfinite_windows_and_invalid_controls() {
    assert!(NoiseProfile::new([101, 60, 70], [1.; 1024]).is_err());
    assert!(NoiseProfile::new([60, 60, 70], [0.; 1024]).is_err());
    assert!(NoiseProfile::new([60, 60, 70], [f32::NAN; 1024]).is_err());
    assert!(
        profile(OutputLayout::Stereo, false)
            .with_shaping(32768)
            .is_err()
    );
    let mut bytes = Vec::from(*b"BHPXLC02");
    let controls = [
        48000,
        2,
        1,
        0,
        0,
        1,
        (-24_i32) as u32,
        32767,
        30,
        0,
        0,
        0,
        (-75_i32) as u32,
        80,
        500,
        3,
        26214,
        32767,
        (-2_i32) as u32,
        1,
        0,
    ];
    for w in controls {
        bytes.extend(w.to_le_bytes());
    }
    for x in [0_f32, 0., 1., 0., 0., 0., 0., 1., 0., 0., 1., 1.] {
        bytes.extend(x.to_le_bytes());
    }
    for w in [60_u32, 60, 70] {
        bytes.extend(w.to_le_bytes());
    }
    for _ in 0..1024 {
        bytes.extend(1_f32.to_le_bytes());
    }
    assert!(LoudnessProfile::from_bytes(&bytes).is_ok());
    for n in 0..bytes.len() {
        assert!(LoudnessProfile::from_bytes(&bytes[..n]).is_err());
    }
    for (offset, word) in [
        (28, 2),
        (76, 32768),
        (140, 101),
        (152, f32::INFINITY.to_bits()),
    ] {
        let mut b = bytes.clone();
        b[offset..offset + 4].copy_from_slice(&word.to_le_bytes());
        assert!(LoudnessProfile::from_bytes(&b).is_err());
    }
    bytes.push(0);
    assert!(LoudnessProfile::from_bytes(&bytes).is_err());
}
