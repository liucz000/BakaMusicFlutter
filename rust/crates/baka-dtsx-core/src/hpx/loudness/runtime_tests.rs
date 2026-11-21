use super::tests::{extended, profile};
use super::*;

/// Opt-in differential replay of original SDK playback-time setters.
#[test]
#[ignore = "requires local licensed SDK runtime captures"]
fn original_sdk_runtime_controls_pcm_and_history() {
    let path = std::path::PathBuf::from(
        std::env::var_os("BAKA_HPX_LOUDNESS_ORACLE").expect("local oracle directory"),
    );
    let read = |name| std::fs::read(path.join(name)).unwrap();
    let words = |bytes: Vec<u8>| {
        assert!(bytes.len().is_multiple_of(4));
        bytes
            .as_chunks::<4>()
            .0
            .iter()
            .map(|v| u32::from_le_bytes(*v))
            .collect::<Vec<_>>()
    };
    let rate = words(read("input-rate"))[0];
    assert!(matches!(rate, 44100 | 48000 | 96000));
    let events = read("loudness.events");
    assert!(events.len().is_multiple_of(36));
    let events: Vec<_> = events
        .as_chunks::<36>()
        .0
        .iter()
        .map(|r| {
            let frame = u64::from_le_bytes(r[..8].try_into().unwrap());
            let update = LoudnessUpdate::from_words(std::array::from_fn(|i| {
                u32::from_le_bytes(r[8 + i * 4..12 + i * 4].try_into().unwrap())
            }))
            .unwrap();
            (frame, update)
        })
        .collect();
    let mut p =
        LoudnessProcessor::new(LoudnessProfile::from_bytes(&read("loudness.profile")).unwrap());
    let input = words(read("sdk.f32.loudness-input"));
    let pcm = words(read("sdk.f32.loudness"));
    let analysis = words(read("sdk.f32.loudness-history"));
    let noise = words(read("sdk.f32.noise-history"));
    let n = p.input_layout().channels() * FRAMES;
    assert_eq!(pcm.len(), input.len());
    assert!(input.len().is_multiple_of(n));
    assert_eq!(analysis.len(), input.len() / n * 7);
    assert_eq!(noise.len(), input.len() / n * 274);
    let mut ei = 0;
    let mut out = vec![0.; n];
    for (b, x) in input.chunks_exact(n).enumerate() {
        let frame = (b * FRAMES * if rate == 96000 { 2 } else { 1 }) as u64;
        while events.get(ei).is_some_and(|&(f, _)| f == frame) {
            p.update(events[ei].1).unwrap();
            ei += 1;
        }
        let x: Vec<_> = x.iter().copied().map(f32::from_bits).collect();
        p.process_into(&x, &mut out).unwrap();
        assert_eq!(
            out.iter().map(|v| v.to_bits()).collect::<Vec<_>>(),
            pcm[b * n..(b + 1) * n],
            "PCM block {b}"
        );
        let h = &p.history;
        let state = [
            h.peak.to_bits(),
            h.long.to_bits(),
            h.short.to_bits(),
            h.gain.to_bits(),
            h.gain_db.to_bits(),
            h.loudness.to_bits(),
            p.position as u32,
        ];
        assert_eq!(state, analysis[b * 7..(b + 1) * 7], "analysis block {b}");
        if let Some(manager) = &p.noise {
            assert_eq!(
                manager.observation().as_slice(),
                &noise[b * 274..b * 274 + 262],
                "noise block {b}"
            );
        }
        let coefficients: Vec<_> = p
            .shelf
            .coefficients
            .iter()
            .flat_map(|v| v.iter().copied().chain([0.]))
            .map(f32::to_bits)
            .collect();
        assert_eq!(
            coefficients,
            noise[b * 274 + 262..(b + 1) * 274],
            "shelf block {b}"
        );
    }
    assert_eq!(ei, events.len());
}

#[test]
fn latency_rewinds_even_when_equal_and_preserves_pcm_ring() {
    let mut p = LoudnessProcessor::new(profile(OutputLayout::Stereo, false));
    p.delay.fill(0.25);
    for (i, v) in p.levels.iter_mut().enumerate() {
        *v = i as f32;
    }
    let address = p.delay.as_ptr();
    p.update(LoudnessUpdate::HighLatency(true)).unwrap();
    assert_eq!(p.levels, [8.; 36]);
    assert_eq!(p.position, 0);
    assert_eq!(p.latency_frames(), 2304);
    p.position = 3;
    p.levels[2] = -31.;
    p.update(LoudnessUpdate::HighLatency(true)).unwrap();
    assert_eq!(p.levels, [-31.; 36]);
    assert_eq!(p.position, 0);
    assert_eq!(p.delay.as_ptr(), address);
    assert!(p.delay.iter().all(|&v| v == 0.25));
    p.update(LoudnessUpdate::HighLatency(false)).unwrap();
    assert_eq!(p.latency_frames(), 256);
    assert_eq!(p.delay.as_ptr(), address);
    p.process_validated(&mut [0.; 128]);
    assert_eq!(p.lookahead_blocks, [4, 36]);
    p.position = 0;
    for (i, value) in p.levels.iter_mut().enumerate() {
        *value = i as f32;
    }
    p.update(LoudnessUpdate::HighLatency(true)).unwrap();
    assert_eq!(p.levels, [35.; 36]);
    for (i, value) in p.levels.iter_mut().enumerate() {
        *value = i as f32;
    }
    p.update(LoudnessUpdate::HighLatency(false)).unwrap();
    assert_eq!(p.levels, [3.; 36]);
    p.reset();
    assert_eq!(p.lookahead_blocks, [1, 9]);
}

#[test]
fn limiter_reset_noise_freeze_and_rejected_update_atomicity() {
    let mut p = LoudnessProcessor::new(extended(OutputLayout::Stereo, false));
    let mut pcm = [0.01; 128];
    p.process_validated(&mut pcm);
    p.limiter[0] = 0.2;
    p.update(LoudnessUpdate::LimiterCeilingDb(
        p.controls().limiter_ceiling_db,
    ))
    .unwrap();
    assert_eq!(p.limiter[0], 0.2);
    p.update(LoudnessUpdate::LimiterCeilingDb(-3)).unwrap();
    assert_eq!(p.limiter, [1.; 10]);
    let before = p.clone();
    assert_eq!(p.update(LoudnessUpdate::TargetDb(-41)), Err(Error::Profile));
    assert_eq!(p.controls(), before.controls());
    assert_eq!(p.position, before.position);
    p.update(LoudnessUpdate::NoiseEnabled(false)).unwrap();
    let state = p.noise.as_ref().unwrap().observation();
    p.process_validated(&mut pcm);
    assert_eq!(p.noise.as_ref().unwrap().observation(), state);
    p.update(LoudnessUpdate::NoiseSensitivities([0, 100, 70]))
        .unwrap();
    p.update(LoudnessUpdate::NoiseEnabled(true)).unwrap();
    let mut clone = p.clone();
    let mut a = [0.1; 128];
    let mut b = a;
    p.process_validated(&mut a);
    clone.process_validated(&mut b);
    assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
    let mut missing = LoudnessProcessor::new(profile(OutputLayout::Stereo, false));
    assert_eq!(
        missing.update(LoudnessUpdate::NoiseEnabled(true)),
        Err(Error::Profile)
    );
}

#[test]
fn prepared_disabled_noise_v3_and_packed_updates_are_strict() {
    let mut bytes = b"BHPXLC03".to_vec();
    for v in [
        48000_u32,
        2,
        1,
        0,
        0,
        2,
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
        0,
        1,
        0,
    ] {
        bytes.extend(v.to_le_bytes());
    }
    for v in [0_f32, 0., 1., 0., 0., 0., 0., 1., 0., 0., 1., 1.] {
        bytes.extend(v.to_le_bytes());
    }
    for v in [60_u32, 60, 70] {
        bytes.extend(v.to_le_bytes());
    }
    for _ in 0..1024 {
        bytes.extend(1_f32.to_le_bytes());
    }
    let p = LoudnessProfile::from_bytes(&bytes).unwrap();
    assert!(!p.noise_enabled);
    assert!(p.noise.is_some());
    let mut p = LoudnessProcessor::new(p);
    p.update(LoudnessUpdate::NoiseEnabled(true)).unwrap();
    for flags in [1_u32, 4, 0] {
        let mut bad = bytes.clone();
        bad[28..32].copy_from_slice(&flags.to_le_bytes());
        assert!(LoudnessProfile::from_bytes(&bad).is_err());
    }
    for bad in [
        [99, 0, 0, 0, 0, 0, 0],
        [0, 2, 0, 0, 0, 0, 0],
        [0, 1, 1, 0, 0, 0, 0],
        [18, 0, 101, 0, 0, 0, 0],
        [19, 0, 0, 500, 0, 0, (-70_i32) as u32],
    ] {
        assert!(LoudnessUpdate::from_words(bad).is_err());
    }
    assert_eq!(
        LoudnessUpdate::from_words([3, (-24_i32) as u32, 0, 0, 0, 0, 0]),
        Ok(LoudnessUpdate::TargetDb(-24))
    );
}
