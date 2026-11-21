use super::*;

#[test]
fn peak_runs_after_recombination_before_output_gain_and_respects_eligibility() {
    let peak = PeakProfile::new([0.5; 4], 0.5, 2., 5).unwrap();
    let mut p = MbhlProcessor::new(profile(true, false, true))
        .with_peak(peak.clone())
        .unwrap();
    let mut stage = PeakProcessor::new(peak.clone());
    assert!(p.clone().with_peak(peak.clone()).is_err());
    for _ in 0..40 {
        let mut x = [0.75; 64];
        let mut expected = [2.25; 64];
        stage.process_in_place(&mut expected).unwrap();
        for v in &mut expected {
            *v *= 0.5;
        }
        p.process_in_place(&mut x).unwrap();
        assert_eq!(x, expected);
    }
    let mut frozen = p.clone();
    p.profile.controls.master_bypass = true;
    for _ in 0..40 {
        let mut x = [0.75; 64];
        p.process_in_place(&mut x).unwrap();
        assert_eq!(x, [0.75; 64]);
    }
    p.profile.controls.master_bypass = false;
    let mut x = [0.8; 64];
    let mut y = x;
    p.process_in_place(&mut x).unwrap();
    frozen.process_in_place(&mut y).unwrap();
    assert_eq!(x, y);
    for (enabled, master, bands) in [
        (false, false, true),
        (true, true, true),
        (true, false, false),
    ] {
        let c = profile(enabled, master, bands);
        let mut ordinary = MbhlProcessor::new(c.clone());
        let mut with = MbhlProcessor::new(c).with_peak(peak.clone()).unwrap();
        for _ in 0..40 {
            let mut x = [1.; 64];
            let mut y = x;
            with.process_in_place(&mut x).unwrap();
            ordinary.process_in_place(&mut y).unwrap();
            assert_eq!(x, y);
        }
    }
    let mut raw = [1_f32.to_bits(); 17];
    raw[0] = 0;
    raw[3] = 0.75_f32.to_bits();
    raw[5] = 1;
    raw[15] = 0;
    let mut c = profile(true, false, true);
    c.limiters[0] = LimiterProfile::new(raw, 37).unwrap();
    let mut ordinary = MbhlProcessor::new(c.clone());
    let mut with = MbhlProcessor::new(c).with_peak(peak).unwrap();
    for _ in 0..40 {
        let mut x = [1.; 64];
        let mut y = x;
        with.process_in_place(&mut x).unwrap();
        ordinary.process_in_place(&mut y).unwrap();
        assert_eq!(x, y);
    }
}

fn profile(enabled: bool, master_bypass: bool, three_band: bool) -> MbhlProfile {
    let mut raw = [1_f32.to_bits(); 17];
    raw[0] = 0;
    raw[5] = 1;
    raw[15] = 0;
    MbhlProfile::new(
        MbhlControls {
            master_bypass,
            enabled,
            three_band,
            output_gain: 0.5,
            bypass_gain: 0.25,
        },
        [[0., 0., 1., 0., 0.]; 4],
        std::array::from_fn(|_| LimiterProfile::new(raw, 37).unwrap()),
    )
    .unwrap()
}

#[test]
fn identity_branches_and_outer_controls_have_independent_expected_gains() {
    for (enabled, master, bands, gain) in [
        (true, false, true, 1.5),
        (true, false, false, 0.5),
        (false, false, true, 0.25),
        (true, true, true, 1.),
    ] {
        let mut p = MbhlProcessor::new(profile(enabled, master, bands));
        let mut x = [0.; 512];
        x[13] = 0.25;
        x[234] = -0.5;
        let expected = x.map(|v| v * gain);
        p.process_in_place(&mut x).unwrap();
        assert_eq!(x, expected);
        assert_eq!(p.latency_frames(), 0);
    }
}

#[test]
fn reset_clone_input_errors_and_long_tail_keep_state_isolated() {
    let mut config = profile(true, false, true);
    config.crossovers = [[-0.5, 0., 0.5, 0., 0.]; 4];
    let mut p = MbhlProcessor::new(config.clone());
    let mut x = [0.; 512];
    x[0] = 0.9;
    x[1] = -0.5;
    p.process_in_place(&mut x).unwrap();
    let mut saved = p.clone();
    assert_eq!(p.process_in_place(&mut [0.; 63]), Err(Error::Buffer));
    let mut invalid = [0.; 512];
    invalid[511] = f32::NAN;
    assert_eq!(p.process_in_place(&mut invalid), Err(Error::Samples));
    assert!(invalid[511].is_nan());
    for _ in 0..200 {
        let mut a = [0.; 512];
        let mut b = a;
        p.process_in_place(&mut a).unwrap();
        saved.process_in_place(&mut b).unwrap();
        assert_eq!(a, b);
    }
    p.reset();
    let mut fresh = MbhlProcessor::new(config);
    let mut a = [0.1; 512];
    let mut b = a;
    p.process_in_place(&mut a).unwrap();
    fresh.process_in_place(&mut b).unwrap();
    assert_eq!(a, b);
}

#[test]
fn malformed_extent_flags_gains_and_unstable_crossovers_are_rejected() {
    let p = profile(true, false, true);
    let mut c = p.controls;
    c.output_gain = f32::INFINITY;
    assert!(MbhlProfile::new(c, p.crossovers, p.limiters.clone()).is_err());
    let mut f = p.crossovers;
    f[1][0] = -2.;
    assert!(MbhlProfile::new(p.controls, f, p.limiters).is_err());
    for n in [
        0,
        8,
        112,
        PROFILE_BYTES - 1,
        PROFILE_BYTES,
        PROFILE_BYTES + 1,
    ] {
        assert!(MbhlProfile::from_bytes(&vec![0; n]).is_err());
    }
}

#[test]
fn balance_order_disabled_path_and_master_bypass_freeze() {
    let mut p = MbhlProcessor::new(profile(false, false, false));
    p.set_balance(10).unwrap();
    let mut x = [1.; 64];
    p.process_in_place(&mut x).unwrap();
    for frame in x.as_chunks::<2>().0.iter() {
        assert_eq!(*frame, [0., 0.25]);
    }
    p.set_balance(-10).unwrap();
    p.process_in_place(&mut [1.; 64]).unwrap();
    let mut control = p.clone();
    p.profile.controls.master_bypass = true;
    for _ in 0..20 {
        let mut x = [0.75; 64];
        p.process_in_place(&mut x).unwrap();
        assert_eq!(x, [0.75; 64]);
    }
    p.profile.controls.master_bypass = false;
    for _ in 0..20 {
        let mut x = [1.; 64];
        let mut y = x;
        p.process_in_place(&mut x).unwrap();
        control.process_in_place(&mut y).unwrap();
        assert_eq!(x, y);
    }
    // Control writes are coalesced until processing, just like the native API.
    p.set_balance(7).unwrap();
    p.set_balance(-10).unwrap();
    let mut x = [1.; 64];
    let mut y = x;
    p.process_in_place(&mut x).unwrap();
    control.process_in_place(&mut y).unwrap();
    assert_eq!(x, y);
    p.reset();
    assert_eq!(p.balance.value(), -10);
    p.process_in_place(&mut x).unwrap();
    assert_eq!(x[1], 0.);
}
