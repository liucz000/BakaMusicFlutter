use super::*;

#[test]
fn paired_deemphasis_matches_scalar_bits_and_preserves_disabled_history() {
    let mut seed = 0x5016_1937_u32;
    for channels in 1..=2 {
        let mut actual_state = [-0., f32::MIN_POSITIVE];
        let mut expected_state = actual_state;
        for frame in 0..128 {
            let input: [[f32; 1024]; 2] = std::array::from_fn(|channel| {
                std::array::from_fn(|i| {
                    seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                    match (i + frame + channel) % 137 {
                        0 => -0.,
                        1 => f32::from_bits(1),
                        2 => -f32::MIN_POSITIVE,
                        _ => seed as i32 as f32 / 65536.,
                    }
                })
            });
            let enabled = frame % 5 < 3;
            let mut expected = [[12345.; 1024]; 2];
            let mut actual = expected;
            for channel in 0..channels {
                for (out, &lts) in expected[channel].iter_mut().zip(&input[channel]) {
                    let value = if enabled {
                        let value = expected_state[channel] + lts;
                        expected_state[channel] = 0.85_f32 * value;
                        value
                    } else {
                        lts
                    };
                    *out = value * (1. / 32768.);
                }
            }
            if channels == 2 {
                normalize_samples::<2>(&input, &mut actual, enabled, &mut actual_state);
            } else {
                normalize_samples::<1>(&input, &mut actual, enabled, &mut actual_state);
            }
            assert_eq!(
                actual.map(|p| p.map(f32::to_bits)),
                expected.map(|p| p.map(f32::to_bits))
            );
            assert_eq!(
                actual_state.map(f32::to_bits),
                expected_state.map(f32::to_bits)
            );
        }
    }
}

#[test]
fn stereo_deemphasis_overflow_does_not_commit_either_channel() {
    let mut state = TimeDomainSynthesis::new(2).unwrap();
    let mut input = signal();
    input[1].fill(f32::MAX);
    let before = state.clone();
    assert_eq!(
        state.process_parameters(LongTermParameters::default(), false, &input),
        Err(FullBandError::Invalid("time-domain arithmetic overflow"))
    );
    assert_eq!(state, before);
}

#[test]
fn grouped_prediction_matches_scalar_feedback_for_all_lags_and_codebooks() {
    let mut state = 0x1937_5016_u32;
    for lag in 3..=1022 {
        for &gain in &tables::CODEBOOK {
            let original: [f32; 2048] = std::array::from_fn(|i| {
                state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                if i % 97 == 0 {
                    -0.
                } else {
                    state as i32 as f32 / 65536.
                }
            });
            let mut expected = original;
            let mut actual = original;
            for i in 1126..2048 {
                expected[i] = prediction(&expected, i, lag, gain);
            }
            steady_filter(&mut actual, lag, gain);
            assert!(
                actual
                    .iter()
                    .zip(&expected)
                    .all(|(a, b)| a.to_bits() == b.to_bits()),
                "lag={lag} gain={gain:?}"
            );
            assert!(
                actual[..1126]
                    .iter()
                    .zip(&original)
                    .all(|(a, b)| a.to_bits() == b.to_bits())
            );
        }
    }
}

fn parameters(lag: u16, filter_index: u8) -> LongTermParameters {
    LongTermParameters { lag, filter_index }
}
fn signal() -> [[f32; 1024]; 2] {
    std::array::from_fn(|ch| std::array::from_fn(|i| ((i * 37 + ch * 71) % 127) as f32 - 63.))
}

#[test]
fn deemphasis_impulse_delay_and_disabled_history() {
    let mut state = TimeDomainSynthesis::new(1).unwrap();
    let mut input = [[0.; 1024]; 2];
    input[0][1023] = 32768.;
    let off = LongTermParameters::default();
    let a = state.process_parameters(off, false, &input).unwrap();
    assert_eq!(a.samples[0][1023], 1.);
    let saved = state.deemphasis_history;
    let b = state
        .process_parameters(off, true, &[[0.; 1024]; 2])
        .unwrap();
    assert_eq!(b.samples, [[0.; 1024]; 2]);
    assert_eq!(state.deemphasis_history, saved);
    let c = state
        .process_parameters(off, true, &[[0.; 1024]; 2])
        .unwrap();
    assert_eq!(c.samples[0][0], 0.85);
    assert_eq!(c.samples[0][1], 0.85_f32 * 0.85_f32);
    assert_eq!(c.samples[1], [0.; 1024]);
}

#[test]
fn lts_control_delay_and_recursive_steady_state() {
    let p = parameters(3, 28);
    let mut state = TimeDomainSynthesis::new(1).unwrap();
    let mut input = [[0.; 1024]; 2];
    input[0][1023] = 1.;
    state.process_parameters(p, false, &input).unwrap();
    assert_eq!(state.history, input); // New controls have not been applied yet.
    let zero = [[0.; 1024]; 2];
    state.process_parameters(p, false, &zero).unwrap();
    assert_ne!(state.history[0][0], 0.);
    for i in 102..1024 {
        let h = &state.history[0];
        let expected =
            0.615 * h[i - 3] + 0.045 * (h[i - 2] + h[i - 4]) + 0.0225 * (h[i - 1] + h[i - 5]);
        assert_eq!(h[i], expected);
    }
    assert_eq!(state.previous_parameters(), p);
    state
        .process_parameters(LongTermParameters::default(), false, &zero)
        .unwrap();
    state
        .process_parameters(LongTermParameters::default(), false, &zero)
        .unwrap();
    assert!(state.history[0][102..].iter().all(|&x| x == 0.));
}

#[test]
fn interleaved_instances_reset_and_all_filter_lag_boundaries() {
    let input = signal();
    let mut state = TimeDomainSynthesis::new(2).unwrap();
    let mut isolated = state.clone();
    let mut other = state.clone();
    for lag in [3, 14, 15, 16, 17, 18, 1022] {
        for index in 0..29 {
            let p = parameters(lag, index);
            let a = state.process_parameters(p, true, &input).unwrap();
            other
                .process_parameters(parameters(31, 28 - index), false, &input)
                .unwrap();
            assert_eq!(a, isolated.process_parameters(p, true, &input).unwrap());
            assert_eq!(state, isolated);
        }
    }
    state.reset();
    assert_eq!(state, TimeDomainSynthesis::new(2).unwrap());
}

#[test]
fn invalid_parameters_nonfinite_and_overflow_are_transactional() {
    assert!(TimeDomainSynthesis::new(0).is_err());
    assert!(TimeDomainSynthesis::new(3).is_err());
    let mut state = TimeDomainSynthesis::new(1).unwrap();
    let off = LongTermParameters::default();
    for p in [
        parameters(0, 1),
        parameters(1, 1),
        parameters(2, 1),
        parameters(1023, 1),
        parameters(3, 29),
    ] {
        let before = state.clone();
        assert!(
            state
                .process_parameters(p, false, &[[0.; 1024]; 2])
                .is_err()
        );
        assert_eq!(state, before);
    }
    for value in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY, f32::MAX] {
        let mut input = [[0.; 1024]; 2];
        input[0].fill(value);
        let before = state.clone();
        assert!(state.process_parameters(off, false, &input).is_err());
        assert_eq!(state, before);
    }
    let before = state.clone();
    let mut input = [[0.; 1024]; 2];
    input[1][0] = 1.;
    assert!(state.process_parameters(off, true, &input).is_err());
    assert_eq!(state, before);
}

#[test]
fn window_formulas_and_observed_high_window_rotation() {
    for (table, alpha) in [
        (&tables::LOW, 1.75),
        (&tables::MID, 2.),
        (&tables::HIGH, 2.5),
    ] {
        for (i, &bits) in table.iter().enumerate() {
            let n = if alpha == 2.5 { (i + 3) % 102 } else { i };
            let expected = (std::f64::consts::FRAC_PI_2 * (n as f64 + 0.5) / 102.)
                .sin()
                .powf(alpha);
            assert!((f64::from(f32::from_bits(bits)) - expected).abs() < 3e-8);
        }
    }
}

#[test]
fn sync_and_silent_frames_keep_delayed_audio_and_state() {
    let mut prefix = FullBandPrefix {
        is_sync: true,
        coding_mode: CodingMode::Full,
        channels: 2,
        effective_bands: 21,
        first_effective_channel: 0,
        effective_channels: 2,
        long_term: parameters(15, 28),
        high_resolution: false,
        short_mdct: true,
        spectral_hole_fill: false,
        temporal_hole_fill: false,
        lognorm_boost: 0,
        coarse_residuals: [[0; 22]; 2],
        tf_changes: [0; 22],
        reconditioning: 0,
        prefix_bits: 0,
    };
    let input = SynthesisFrame { samples: signal() };
    let mut state = TimeDomainSynthesis::new(2).unwrap();
    state.process(&prefix, true, &input).unwrap();
    let mut direct = state.clone();
    assert_eq!(
        state.process(&prefix, true, &input).unwrap(),
        direct
            .process_parameters(prefix.long_term, true, &input.samples)
            .unwrap()
    );
    prefix.coding_mode = CodingMode::Silent;
    let before = state.clone();
    assert!(state.process(&prefix, true, &input).is_err());
    assert_eq!(state, before);
    prefix.long_term = LongTermParameters::default();
    assert_eq!(
        state.process(&prefix, true, &input).unwrap(),
        direct
            .process_parameters(prefix.long_term, true, &input.samples)
            .unwrap()
    );
    assert_eq!(state, direct);
    prefix.channels = 1;
    prefix.effective_channels = 1;
    assert!(state.process(&prefix, true, &input).is_err());
    assert_eq!(state, direct);
}

#[test]
fn lts_overflow_without_deemphasis_does_not_commit() {
    let mut state = TimeDomainSynthesis::new(1).unwrap();
    state
        .process_parameters(LongTermParameters::default(), false, &[[0.; 1024]; 2])
        .unwrap();
    let mut input = [[0.; 1024]; 2];
    input[0].fill(f32::MAX);
    state
        .process_parameters(parameters(3, 28), false, &input)
        .unwrap();
    let before = state.clone();
    assert!(
        state
            .process_parameters(parameters(1022, 1), true, &input)
            .is_err()
    );
    assert_eq!(state, before);
}
