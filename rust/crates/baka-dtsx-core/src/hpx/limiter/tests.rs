use super::*;
#[test]
#[ignore = "requires original SDK trace via BAKA_HPX_PEAK_TRACE"]
fn original_sdk_peak_hold_history() {
    let base = std::env::var("BAKA_HPX_PEAK_TRACE").unwrap();
    let read = |suffix: &str| -> Vec<u32> {
        let b = std::fs::read(format!("{base}.peak-limiter-{suffix}")).unwrap();
        assert!(b.len().is_multiple_of(4));
        b.as_chunks::<4>()
            .0
            .iter()
            .map(|b| u32::from_le_bytes(*b))
            .collect()
    };
    let config = read("config");
    let history = read("history");
    let input = read("input");
    let output = read("output");
    assert!(!config.is_empty() && config.len().is_multiple_of(18));
    let calls = config.len() / 18;
    assert_eq!(history.len(), calls * 612);
    assert_eq!(input.len(), calls * 64);
    assert_eq!(output.len(), input.len());
    let mut p = LimiterProcessor::new(
        LimiterProfile::new(config[..17].try_into().unwrap(), config[17] as usize).unwrap(),
    );
    for (i, c) in config.as_chunks::<18>().0.iter().enumerate() {
        p.profile = LimiterProfile::new(c[..17].try_into().unwrap(), c[17] as usize).unwrap();
        for e in &mut p.envelopes[..3] {
            e.hold = c[17] as usize;
        }
        let mut x: Vec<_> = input[i * 64..i * 64 + 64]
            .iter()
            .map(|&v| f32::from_bits(v))
            .collect();
        p.process_in_place(&mut x).unwrap();
        assert_eq!(
            x.iter().map(|v| v.to_bits()).collect::<Vec<_>>(),
            output[i * 64..i * 64 + 64],
            "PCM {i}"
        );
        for (ear, e) in p.envelopes.iter().enumerate() {
            let h = &history[i * 612 + ear * 153..i * 612 + (ear + 1) * 153];
            assert_eq!(
                [e.position as u32, e.hold as u32, e.adaptive as u32],
                h[..3],
                "envelope {i}/{ear}"
            );
            assert_eq!(e.ring.map(f32::to_bits), h[3..], "ring {i}/{ear}");
        }
    }
}

#[test]
fn shrinking_hold_keeps_old_position_write_and_current_peak() {
    let mut e = Envelope::new(37);
    for _ in 0..(37 * 3 + 36) {
        assert_eq!(e.process(1.), 1.);
    }
    e.hold = 4;
    assert_eq!(e.process(1.25), 1.25);
    assert_eq!(e.position, 0);
    assert_eq!(e.ring[36], 1.25);
    assert_eq!(e.process(0.5), 1.);
    assert_eq!(e.position, 1);
    e.hold = 37;
    assert_eq!(e.process(1.), 1.25);
}
fn profile(center: bool) -> LimiterProfile {
    let mut raw = [1.0_f32.to_bits(); 17];
    raw[0] = 1;
    raw[5] = 1;
    raw[15] = u32::from(center);
    LimiterProfile::new(raw, 37).unwrap()
}
#[test]
fn below_threshold_delay_and_center_roundtrip() {
    for center in [false, true] {
        let mut p = LimiterProcessor::new(profile(center));
        let mut pcm = vec![0.; 256];
        pcm[0] = 0.25;
        pcm[1] = -0.125;
        pcm[42] = 0.5;
        let original = pcm.clone();
        p.process_in_place(&mut pcm).unwrap();
        assert_eq!(&pcm[..64], &[0.; 64]);
        assert_eq!(&pcm[64..], &original[..192]);
        assert_eq!(p.latency_frames(), 32);
    }
}
#[test]
fn center_limiting_chunk_clone_reset_and_error_transaction() {
    for center in [false, true] {
        let mut c = profile(center);
        c.raw[1] = 24.0_f32.to_bits();
        let mut a = LimiterProcessor::new(c);
        let mut b = a.clone();
        let input: Vec<_> = (0..8192)
            .map(|i| {
                if i < 6000 {
                    ((i * 31 % 97) as f32 - 48.) / 8.
                } else {
                    0.
                }
            })
            .collect();
        let mut first = input.clone();
        let mut split = input.clone();
        for chunk in first.chunks_mut(2048) {
            a.process_in_place(chunk).unwrap();
        }
        for chunk in split.chunks_mut(64) {
            b.process_in_place(chunk).unwrap();
        }
        assert_eq!(first, split);
        assert!(first.iter().all(|x| x.is_finite() && x.abs() <= 1.));
        let mut restored = a.clone();
        let mut bad = vec![0.; 64];
        bad[63] = f32::NAN;
        assert!(a.process_in_place(&mut bad).is_err());
        assert!(bad[63].is_nan());
        let mut x = vec![0.2; 2048];
        let mut y = x.clone();
        a.process_in_place(&mut x).unwrap();
        restored.process_in_place(&mut y).unwrap();
        assert_eq!(x, y);
        a.reset();
        b.reset();
        let mut x = input[..2048].to_vec();
        let mut y = x.clone();
        a.process_in_place(&mut x).unwrap();
        b.process_in_place(&mut y).unwrap();
        assert_eq!(x, y);
    }
}
#[test]
fn malformed_profiles_and_partial_subframes_rejected() {
    let p = profile(true);
    for i in [1, 2, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 16] {
        let mut raw = p.raw;
        raw[i] = f32::NAN.to_bits();
        assert!(LimiterProfile::new(raw, 37).is_err());
    }
    for delay in [0, 17, u32::MAX] {
        let mut raw = p.raw;
        raw[5] = delay;
        assert!(LimiterProfile::new(raw, 37).is_err());
    }
    let mut a = LimiterProcessor::new(p);
    for n in [0, 1, 2, 62, 65, 2050] {
        assert!(a.process_in_place(&mut vec![0.; n]).is_err());
    }
}
