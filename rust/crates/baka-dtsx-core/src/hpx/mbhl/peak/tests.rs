use super::*;

fn profile(mode: u32) -> PeakProfile {
    PeakProfile::new([0.25, 0.125, 0.5, 0.25], 0.5, 2., mode).unwrap()
}
#[test]
fn independent_power_reference_and_ear_isolation() {
    let mut p = PeakProcessor::new(PeakProfile::new([1.; 4], 0.5, 2., 5).unwrap());
    let mut x = [0.; 64];
    for frame in x.as_chunks_mut::<2>().0.iter_mut() {
        frame.copy_from_slice(&[2., -0.25]);
    }
    p.process_in_place(&mut x).unwrap();
    let power = 2.0_f64.ln() / (1.4_f32 as f64 * 2.).ln();
    let expected = 4.0_f64.powf(power) * 0.5;
    for frame in x.as_chunks::<2>().0.iter() {
        assert!((frame[0] as f64 - expected).abs() < 3e-7);
        assert_eq!(frame[1], -0.25);
    }
    let mut x = [-0.5; 64];
    p.process_in_place(&mut x).unwrap();
    assert_eq!(x, [-0.5; 64]);
}
#[test]
fn modes_freeze_history_errors_are_atomic_and_reset_retains_controls() {
    let mut p = PeakProcessor::new(profile(4));
    for _ in 0..20 {
        p.process_in_place(&mut [3.; 64]).unwrap();
    }
    let mut saved = p.clone();
    assert_eq!(p.set_mode(6), Err(Error::Profile));
    assert_eq!(p.process_in_place(&mut [0.; 63]), Err(Error::Buffer));
    let mut invalid = [1.; 64];
    invalid[63] = f32::NAN;
    assert_eq!(p.process_in_place(&mut invalid), Err(Error::Samples));
    assert_eq!(invalid[0], 1.);
    p.set_mode(0).unwrap();
    for _ in 0..40 {
        let mut x = [-4.; 64];
        p.process_in_place(&mut x).unwrap();
        assert_eq!(x, [-4.; 64]);
    }
    p.set_mode(4).unwrap();
    assert_eq!(p.envelope, saved.envelope);
    assert_eq!(p.exponent, saved.exponent);
    for mode in [1, 5, 0, 3, 3, 2, 4] {
        p.set_mode(mode).unwrap();
        saved.set_mode(mode).unwrap();
        let mut x = [1.5; 64];
        let mut y = x;
        p.process_in_place(&mut x).unwrap();
        saved.process_in_place(&mut y).unwrap();
        assert_eq!(x, y);
    }
    p.reset();
    let mut fresh = PeakProcessor::new(profile(4));
    for _ in 0..100 {
        let mut x = [2.; 64];
        let mut y = x;
        p.process_in_place(&mut x).unwrap();
        fresh.process_in_place(&mut y).unwrap();
        assert_eq!(x, y);
    }
}
#[test]
fn profile_extents_finite_ranges_and_roundtrip() {
    let mut bytes = b"BHPXPK01".to_vec();
    bytes.extend(48000_u32.to_le_bytes());
    bytes.extend(3_u32.to_le_bytes());
    for x in [0.25_f32, 0.5, 0.75, 1., 0.5, 2.] {
        bytes.extend(x.to_le_bytes());
    }
    assert_eq!(PeakProfile::from_bytes(&bytes).unwrap().mode, 3);
    for size in [0, 8, 12, 39, 41, 4096] {
        assert!(PeakProfile::from_bytes(&vec![0; size]).is_err());
    }
    for rate in [44100_u32, 48000, 96000] {
        let mut b = bytes.clone();
        b[8..12].copy_from_slice(&rate.to_le_bytes());
        assert_eq!(PeakProfile::from_bytes(&b).unwrap().sample_rate(), rate);
    }
    for (offset, words) in [(8, vec![0, 32000, 88200, 192000]), (12, vec![6, u32::MAX])] {
        for w in words {
            let mut b = bytes.clone();
            b[offset..offset + 4].copy_from_slice(&w.to_le_bytes());
            assert!(PeakProfile::from_bytes(&b).is_err());
        }
    }
    for i in 0..6 {
        for x in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY, -0.01, 17.] {
            let mut b = bytes.clone();
            b[16 + i * 4..20 + i * 4].copy_from_slice(&x.to_le_bytes());
            assert!(PeakProfile::from_bytes(&b).is_err());
        }
    }
    assert!(PeakProfile::new([0.; 4], 0., 2., 0).is_err());
    assert!(PeakProfile::new([0.; 4], 0.5, 1., 0).is_err());
}
#[test]
fn math_tracks_double_reference_over_bounded_peak_domain() {
    for i in 0..20000 {
        let x = 1. + (i * 7919 % 20000) as f32 * 80.;
        let y = (i * 1237 % 20000) as f32 / 20000.;
        let expected = (x as f64).powf(y as f64);
        assert!((math::power(x, y) as f64 - expected).abs() <= expected * 2e-7);
        let base = 1.00001 + (i * 973 % 20000) as f32 / 1000.;
        let expected = (base as f64).log10();
        assert!((math::logarithm(base) as f64 - expected).abs() <= expected * 2e-7);
    }
}

#[test]
#[ignore = "requires original SDK trace via BAKA_HPX_PEAK_TRACE"]
fn original_sdk_peak_history() {
    let base = std::env::var("BAKA_HPX_PEAK_TRACE").unwrap();
    let read = |suffix: &str| -> Vec<u32> {
        let b = std::fs::read(format!("{base}.peak-{suffix}")).unwrap();
        assert!(b.len().is_multiple_of(4));
        b.as_chunks::<4>()
            .0
            .iter()
            .map(|b| u32::from_le_bytes(*b))
            .collect()
    };
    let config = read("config");
    let before = read("before");
    let after = read("after");
    let input = read("input");
    let output = read("output");
    assert!(!config.is_empty() && config.len().is_multiple_of(9));
    let calls = config.len() / 9;
    assert_eq!(before.len(), calls * 4);
    assert_eq!(after.len(), calls * 4);
    assert_eq!(input.len(), calls * 64);
    assert_eq!(output.len(), input.len());
    let f = |i| f32::from_bits(config[i]);
    let mut p =
        PeakProcessor::new(PeakProfile::new(std::array::from_fn(f), f(5), f(8), 0).unwrap());
    let state = |p: &PeakProcessor| {
        [
            p.envelope[0].to_bits(),
            p.envelope[1].to_bits(),
            p.exponent[0].to_bits(),
            p.exponent[1].to_bits(),
        ]
    };
    for (i, c) in config.as_chunks::<9>().0.iter().enumerate() {
        let mode = [1.045_f32, 1.1, 1.2, 1.3, 1.4]
            .iter()
            .position(|v| v.to_bits() == c[4])
            .unwrap() as u32
            + 1;
        p.set_mode(mode).unwrap();
        assert_eq!(p.logbase.to_bits(), c[6], "logbase {i}");
        assert_eq!(p.minimum.to_bits(), c[7], "minimum {i}");
        assert_eq!(state(&p), before[i * 4..i * 4 + 4], "before {i}");
        let mut x: Vec<_> = input[i * 64..i * 64 + 64]
            .iter()
            .map(|&w| f32::from_bits(w))
            .collect();
        p.process_in_place(&mut x).unwrap();
        assert_eq!(state(&p), after[i * 4..i * 4 + 4], "after {i}");
        assert_eq!(
            x.iter().map(|v| v.to_bits()).collect::<Vec<_>>(),
            output[i * 64..i * 64 + 64],
            "PCM {i}"
        );
    }
}
