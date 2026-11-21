use super::*;

pub(crate) fn profile(delay: bool) -> UpmixProfile {
    UpmixProfile::new(
        [[-0.8, 0.1, 0.1], [-0.5, -0.75, 0.75], [-0.9, 0.1, 0.]],
        UpmixControls {
            front_gain: 0.25,
            surround_gain: 0.7,
            front_retention: 0.25,
            steering_limit: 0.1,
            surround_delay: delay,
        },
    )
    .unwrap()
}
fn input(block: usize) -> [f32; FRAMES * 2] {
    std::array::from_fn(|i| (((i + block * 128) * 719 % 1999) as f32 - 999.) / 1500.)
}
#[test]
fn startup_and_explicit_lfe_zero() {
    let mut p = UpmixProcessor::new(profile(false));
    let mut output = [99.; FRAMES * 6 + 3];
    let mut x = [0.; FRAMES * 2];
    x[0] = 1.;
    x[1] = -0.5;
    p.process_into(&x, &mut output).unwrap();
    assert_eq!(output[0], 0.63 * 0.9981479 + 0.63 * 0.25);
    assert_eq!(output[1], -0.315 * 0.25 + -0.315 * 0.9981479);
    assert_eq!(output[2], 0.);
    assert_eq!(&output[FRAMES * 6..], &[99.; 3]);
    for b in 1..32 {
        p.process_into(&input(b), &mut output).unwrap();
        assert!(output[..FRAMES * 6].iter().all(|s| s.is_finite()));
        assert!(
            output[..FRAMES * 6]
                .as_chunks::<6>()
                .0
                .iter()
                .all(|s| s[3].to_bits() == 0)
        );
    }
    assert!(
        output
            .as_chunks::<6>()
            .0
            .iter()
            .any(|s| s[2] != 0. && s[4] != 0.)
    );
}
#[test]
fn surround_delay_preserves_front_and_delays_only_surrounds_by_650() {
    let mut dry = UpmixProcessor::new(profile(false));
    let mut delayed = UpmixProcessor::new(profile(true));
    let mut a = Vec::new();
    let mut b = Vec::new();
    for block in 0..20 {
        let mut out = [0.; FRAMES * 6];
        dry.process_into(&input(block), &mut out).unwrap();
        a.extend(out);
        delayed.process_into(&input(block), &mut out).unwrap();
        b.extend(out);
    }
    for i in 0..FRAMES * 20 {
        for c in 0..4 {
            assert_eq!(a[i * 6 + c].to_bits(), b[i * 6 + c].to_bits());
        }
        for c in 4..6 {
            if i >= 650 {
                assert_eq!(a[(i - 650) * 6 + c].to_bits(), b[i * 6 + c].to_bits());
            } else {
                assert_eq!(b[i * 6 + c], 0.);
            }
        }
    }
}
#[test]
fn clone_reset_and_errors_preserve_phase_and_full_history() {
    let mut p = UpmixProcessor::new(profile(true));
    let mut a = [0.; FRAMES * 6];
    for b in 0..9 {
        p.process_into(&input(b), &mut a).unwrap();
    }
    let mut saved = p.clone();
    a.fill(23.);
    let mut bad = input(9);
    bad[127] = f32::NAN;
    assert_eq!(p.process_into(&bad, &mut a), Err(Error::Samples));
    assert_eq!(p.process_into(&[], &mut a), Err(Error::Buffer));
    assert_eq!(p.process_into(&input(9), &mut a[..1]), Err(Error::Buffer));
    assert_eq!(a, [23.; FRAMES * 6]);
    for block in 9..24 {
        let mut b = [0.; FRAMES * 6];
        p.process_into(&input(block), &mut a).unwrap();
        saved.process_into(&input(block), &mut b).unwrap();
        assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
    }
    p.reset();
    let mut fresh = UpmixProcessor::new(profile(true));
    for block in 0..16 {
        let mut b = [0.; FRAMES * 6];
        p.process_into(&input(block), &mut a).unwrap();
        fresh.process_into(&input(block), &mut b).unwrap();
        assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
    }
}
#[test]
fn malformed_profiles_unstable_filters_and_nonfinite_controls_rejected() {
    for size in [0, 7, 8, 67, 69, 1024] {
        assert!(UpmixProfile::from_bytes(&vec![0; size]).is_err());
    }
    let p = profile(false);
    for value in [f32::NAN, f32::INFINITY, -1., 1., 1.01] {
        let mut coefficients = p.coefficients;
        coefficients[0][0] = value;
        assert!(UpmixProfile::new(coefficients, p.controls).is_err());
    }
    let mut coefficients = p.coefficients;
    coefficients[0] = [-0.999, 1., 1.];
    assert!(UpmixProfile::new(coefficients, p.controls).is_err());
    let mut controls = p.controls;
    controls.front_gain = f32::NAN;
    assert!(UpmixProfile::new(p.coefficients, controls).is_err());
    let mut bytes = b"BHPXUP01".to_vec();
    for w in [
        48000,
        0,
        0.25_f32.to_bits(),
        0.7_f32.to_bits(),
        0.25_f32.to_bits(),
        0.1_f32.to_bits(),
    ] {
        bytes.extend(w.to_le_bytes());
    }
    for f in p.coefficients.into_iter().flatten() {
        bytes.extend(f.to_le_bytes());
    }
    assert_eq!(bytes.len(), PROFILE_BYTES);
    assert!(UpmixProfile::from_bytes(&bytes).is_ok());
    bytes[8..12].copy_from_slice(&96000_u32.to_le_bytes());
    assert!(UpmixProfile::from_bytes(&bytes).is_err());
}

#[test]
fn rate_identity_preserves_fixed_delay_clone_reset_and_chain_guard() {
    let p = profile(true);
    let mut bytes = Vec::from(*b"BHPXUP01");
    for w in [
        44100,
        1,
        p.controls.front_gain.to_bits(),
        p.controls.surround_gain.to_bits(),
        p.controls.front_retention.to_bits(),
        p.controls.steering_limit.to_bits(),
    ] {
        bytes.extend(w.to_le_bytes());
    }
    for f in p.coefficients.into_iter().flatten() {
        bytes.extend(f.to_le_bytes());
    }
    let rate44 = UpmixProfile::from_bytes(&bytes).unwrap();
    assert_eq!(rate44.sample_rate(), 44100);
    let mut a = UpmixProcessor::new(rate44.clone());
    let mut b = UpmixProcessor::new(p.clone());
    // Actual native initialization keeps the same filter/650-frame topology.
    for block in 0..24 {
        let mut x = [0.; FRAMES * 6];
        let mut y = x;
        a.process_into(&input(block), &mut x).unwrap();
        b.process_into(&input(block), &mut y).unwrap();
        assert_eq!(x.map(f32::to_bits), y.map(f32::to_bits));
    }
    let mut cloned = a.clone();
    a.reset();
    assert_eq!(a.sample_rate(), 44100);
    cloned.reset();
    assert_eq!(cloned.sample_rate(), 44100);
    for rate in [0, 32000, 88200, 96000] {
        assert!(UpmixProfile::with_sample_rate(p.coefficients, p.controls, rate).is_err());
        bytes[8..12].copy_from_slice(&rate.to_le_bytes());
        assert!(UpmixProfile::from_bytes(&bytes).is_err());
    }
}
