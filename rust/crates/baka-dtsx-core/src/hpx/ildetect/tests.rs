use super::*;

pub(crate) fn profile() -> IlDetectProfile {
    IlDetectProfile::new(
        super::super::upmix::tests::profile(true),
        IlDetectControls {
            enabled: true,
            master_bypass: false,
            threshold: 0.001,
            tolerance: 0.55,
            hold_groups: 120,
        },
    )
    .unwrap()
}
fn input(block: usize) -> [f32; FRAMES * 6] {
    std::array::from_fn(|i| ((i + block * 179) % 997) as f32 / 997. - 0.5)
}

#[test]
fn first_group_ramps_from_original_and_lfe_bits_survive() {
    let p = profile();
    let mut mf = UpmixProcessor::new(p.upmix.clone());
    let mut detector = IlDetectProcessor::new(p);
    let x = input(0);
    let mut mf_out = [0.; FRAMES * 6];
    let lr: [f32; FRAMES * 2] = std::array::from_fn(|i| x[i / 2 * 6 + i % 2]);
    mf.process_into(&lr, &mut mf_out).unwrap();
    let mut out = [19.; FRAMES * 6 + 2];
    detector.process_into(&x, &mut out).unwrap();
    // Fresh detection is still below the tolerance transition: the first
    // 16 samples ramp from 0 toward 0.02 (with the original f32 rounding).
    let first_mix = 1_f32 + -0.98;
    for i in 0..16 {
        let w = first_mix * 0.0625 * i as f32;
        for c in 0..2 {
            assert_eq!(
                out[i * 6 + c],
                (1. - w) * x[i * 6 + c] + w * mf_out[i * 6 + c]
            );
        }
    }
    for (i, frame) in out[..FRAMES * 6].as_chunks::<6>().0.iter().enumerate() {
        assert_eq!(frame[3].to_bits(), x[i * 6 + 3].to_bits());
    }
    assert_eq!(&out[FRAMES * 6..], &[19.; 2]);
}

#[test]
fn detector_samples_first_of_sixteen_and_threshold_is_inclusive() {
    let mut silent = IlDetectProcessor::new(profile());
    let mut between = silent.clone();
    let mut below = silent.clone();
    let mut equal = silent.clone();
    let mut out = [0.; FRAMES * 6];
    for _ in 0..100 {
        let a = [0.; FRAMES * 6];
        let mut b = a;
        let mut c = a;
        let mut d = a;
        for start in (0..FRAMES).step_by(16) {
            b[(start + 1) * 6 + 2] = 1.;
            b[(start + 5) * 6 + 4] = -1.;
            b[(start + 9) * 6 + 5] = 1.;
            c[start * 6 + 2] = f32::from_bits(profile().controls.threshold.to_bits() - 1);
            d[start * 6 + 5] = -profile().controls.threshold;
        }
        silent.process_into(&a, &mut out).unwrap();
        between.process_into(&b, &mut out).unwrap();
        below.process_into(&c, &mut out).unwrap();
        equal.process_into(&d, &mut out).unwrap();
    }
    assert_eq!(silent.detector.envelope, 0.);
    assert_eq!(between.detector.mix, silent.detector.mix);
    assert_eq!(below.detector.mix, silent.detector.mix);
    assert!(silent.detector.mix > 0.99);
    assert!(equal.detector.envelope > 0.99);
    assert!(equal.detector.mix < 0.02);
}

#[test]
fn hold_counter_delays_release_and_is_integer() {
    let controls = IlDetectControls {
        hold_groups: 3,
        ..profile().controls
    };
    let mut d = Detector {
        countdown: 3,
        ..Detector::default()
    };
    for _ in 0..200 {
        d.update(true, controls);
    }
    let envelope = d.envelope;
    assert!(envelope > 0.9);
    assert_eq!(d.countdown, 2);
    for _ in 0..5 {
        d.update(false, controls);
        assert_eq!(d.envelope, envelope);
    }
    d.update(false, controls);
    assert!(d.envelope < envelope);
}

#[test]
fn bypass_copies_bits_freezes_history_and_invalid_blocks_are_transactional() {
    for (enabled, bypass) in [(false, false), (true, true)] {
        let mut p = profile();
        p.controls.enabled = enabled;
        p.controls.master_bypass = bypass;
        let mut processor = IlDetectProcessor::new(p);
        let mut x = input(1);
        x[3] = -0.;
        let mut out = [19.; FRAMES * 6];
        for _ in 0..32 {
            processor.process_into(&x, &mut out).unwrap();
            assert_eq!(x.map(f32::to_bits), out.map(f32::to_bits));
        }
        processor.controls.enabled = true;
        processor.controls.master_bypass = false;
        let mut fresh = IlDetectProcessor::new(profile());
        for i in 0..20 {
            let mut expected = [0.; FRAMES * 6];
            processor.process_into(&input(i), &mut out).unwrap();
            fresh.process_into(&input(i), &mut expected).unwrap();
            assert_eq!(out, expected);
        }
    }
    let mut p = IlDetectProcessor::new(profile());
    let mut out = [19.; FRAMES * 6];
    for i in 0..31 {
        p.process_into(&input(i), &mut out).unwrap();
    }
    let mut clone = p.clone();
    out.fill(19.);
    let mut bad = input(31);
    bad[FRAMES * 6 - 1] = f32::NAN;
    assert_eq!(p.process_into(&bad, &mut out), Err(Error::Samples));
    assert_eq!(
        p.process_into(&input(31), &mut out[..1]),
        Err(Error::Buffer)
    );
    assert_eq!(p.process_into(&[], &mut out), Err(Error::Buffer));
    assert_eq!(out, [19.; FRAMES * 6]);
    for i in 31..100 {
        let mut expected = [0.; FRAMES * 6];
        p.process_into(&input(i), &mut out).unwrap();
        clone.process_into(&input(i), &mut expected).unwrap();
        assert_eq!(out.map(f32::to_bits), expected.map(f32::to_bits));
    }
    p.reset();
    let mut fresh = IlDetectProcessor::new(profile());
    for i in 0..32 {
        let mut expected = [0.; FRAMES * 6];
        p.process_into(&input(i), &mut out).unwrap();
        fresh.process_into(&input(i), &mut expected).unwrap();
        assert_eq!(out, expected);
    }
}

#[test]
fn untrusted_profile_parameters_and_lengths_are_bounded() {
    for size in [0, 7, 8, 32, 99, 101, 4096] {
        assert!(IlDetectProfile::from_bytes(&vec![0; size]).is_err());
    }
    let p = profile();
    for bad in [f32::NAN, f32::INFINITY, -0.1, 1.1] {
        for c in [
            IlDetectControls {
                threshold: bad,
                ..p.controls
            },
            IlDetectControls {
                tolerance: bad,
                ..p.controls
            },
        ] {
            assert!(IlDetectProfile::new(p.upmix.clone(), c).is_err());
        }
    }
    for hold_groups in [0, 201, u32::MAX] {
        assert!(
            IlDetectProfile::new(
                p.upmix.clone(),
                IlDetectControls {
                    hold_groups,
                    ..p.controls
                }
            )
            .is_err()
        );
    }
    let mut bytes = b"BHPXIL01".to_vec();
    for w in [48000, 1, 0, 0.001_f32.to_bits(), 0.55_f32.to_bits(), 120] {
        bytes.extend(w.to_le_bytes());
    }
    bytes.extend(b"BHPXUP01");
    for w in [
        48000,
        1,
        0.25_f32.to_bits(),
        0.7_f32.to_bits(),
        0.25_f32.to_bits(),
        0.1_f32.to_bits(),
    ] {
        bytes.extend(w.to_le_bytes());
    }
    for f in [-0.8_f32, 0.1, 0.1, -0.5, -0.75, 0.75, -0.9, 0.1, 0.] {
        bytes.extend(f.to_le_bytes());
    }
    assert_eq!(bytes.len(), PROFILE_BYTES);
    assert!(IlDetectProfile::from_bytes(&bytes).is_ok());
    let mut rate44 = bytes.clone();
    rate44[8..12].copy_from_slice(&44100_u32.to_le_bytes());
    assert!(IlDetectProfile::from_bytes(&rate44).is_err());
    rate44[40..44].copy_from_slice(&44100_u32.to_le_bytes());
    let p44 = IlDetectProfile::from_bytes(&rate44).unwrap();
    assert_eq!(p44.sample_rate(), 44100);
    let mut processor = IlDetectProcessor::new(p44);
    processor.reset();
    assert_eq!(processor.clone().sample_rate(), 44100);
    for (offset, value) in [(8, 96000_u32), (12, 2), (16, 2), (28, 0), (40, 44100)] {
        let mut bad = bytes.clone();
        bad[offset..offset + 4].copy_from_slice(&value.to_le_bytes());
        assert!(IlDetectProfile::from_bytes(&bad).is_err());
    }
}

#[test]
#[ignore = "requires local licensed SDK PCM/state capture"]
fn private_sdk_rate_ildetect_history() {
    let prefix = std::env::var("BAKA_HPX_ILDETECT_TRACE").unwrap();
    let load = |suffix: &str| std::fs::read(format!("{prefix}{suffix}")).unwrap();
    let profile = IlDetectProfile::from_bytes(&load(".ildetect-profile")).unwrap();
    let input = load(".upmix-input");
    let output = load(".upmix");
    let history = load(".ildetect-history");
    assert!(!input.is_empty());
    assert_eq!(input.len() % (FRAMES * 6 * 4), 0);
    assert_eq!(input.len(), output.len());
    assert_eq!(history.len(), input.len() / (FRAMES * 6 * 4) * 24);
    let mut p = IlDetectProcessor::new(profile);
    for (block, bytes) in input.as_chunks::<{ FRAMES * 6 * 4 }>().0.iter().enumerate() {
        let samples = std::array::from_fn::<_, { FRAMES * 6 }, _>(|i| {
            f32::from_le_bytes(bytes[4 * i..4 * i + 4].try_into().unwrap())
        });
        let mut pcm = [0.; FRAMES * 6];
        p.process_into(&samples, &mut pcm).unwrap();
        let expected = &output[block * FRAMES * 24..(block + 1) * FRAMES * 24];
        for (i, value) in pcm.iter().enumerate() {
            assert_eq!(
                value.to_bits(),
                u32::from_le_bytes(expected[4 * i..4 * i + 4].try_into().unwrap()),
                "PCM block {block} sample {i}"
            );
        }
        let d = &p.detector;
        let state = [
            d.envelope.to_bits(),
            d.countdown,
            d.target.to_bits(),
            d.maximum.to_bits(),
            d.mix.to_bits(),
            d.previous.to_bits(),
        ];
        for (i, word) in state.into_iter().enumerate() {
            assert_eq!(
                word,
                u32::from_le_bytes(
                    history[block * 24 + i * 4..block * 24 + i * 4 + 4]
                        .try_into()
                        .unwrap()
                ),
                "state block {block} word {i}"
            );
        }
    }
}
