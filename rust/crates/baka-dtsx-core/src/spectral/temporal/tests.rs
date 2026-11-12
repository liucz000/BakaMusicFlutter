use super::*;
use crate::LongTermParameters;

fn fixture(
    channels: u8,
) -> (
    FullBandPrefix,
    AllocationFrame,
    SpectralFrame,
    EnergyScaledSpectrum,
) {
    let prefix = FullBandPrefix {
        is_sync: true,
        coding_mode: CodingMode::Full,
        channels,
        effective_bands: 21,
        first_effective_channel: 0,
        effective_channels: channels,
        long_term: LongTermParameters::default(),
        high_resolution: false,
        short_mdct: false,
        spectral_hole_fill: false,
        temporal_hole_fill: true,
        lognorm_boost: 0,
        coarse_residuals: [[0; 22]; 2],
        tf_changes: [0; 22],
        reconditioning: 0,
        prefix_bits: 0,
    };
    let allocation = AllocationFrame {
        model: None,
        model_parameter: 0,
        coded_bands: 0,
        ms_mono_bands: 0,
        stereo: [if channels == 1 { 0 } else { 2 }; 22],
        lr_regions: [0; 3],
        first_widths: [0; 22],
        spectral_bits: [0; 22],
        raw_allocation: [0; 22],
        unallocated_bits: 0,
        end_bit: 0,
    };
    let spectral = SpectralFrame {
        pulses: [[0; 1024]; 2],
        band_bits: [0; 22],
        band_allocations: [0; 22],
        late_reserved: [0; 22],
        stereo_beta_q11: [0; 22],
        end_bit: 0,
    };
    let mut input = EnergyScaledSpectrum {
        vectors: [[0.; 1024]; 2],
        gains: [[0.; 22]; 2],
        noise_seed: 47,
    };
    for channel in 0..channels as usize {
        let mut offset = 0;
        for (band, &n) in BAND_SIZES[..21].iter().enumerate() {
            input.gains[channel][band] = 1.;
            // Exactly one occupied short block per band.
            for bin in 0..n as usize / 8 {
                input.vectors[channel][offset + bin * 8] = 1.0 / ((n / 8) as f32).sqrt();
            }
            offset += n as usize;
        }
    }
    (prefix, allocation, spectral, input)
}

#[test]
fn history_advances_on_disabled_and_silent_frames_and_reset_is_explicit() {
    let (mut p, a, s, mut input) = fixture(1);
    let mut state = TemporalHoleFill::new(1).unwrap();
    let first = state.process(&p, &a, &s, &input).unwrap();
    assert_eq!(first.vectors, input.vectors);
    assert_eq!(state.history.recent[0][0], 1.);
    assert_eq!(state.history.older[0][0], 0.);
    state.process(&p, &a, &s, &input).unwrap();
    assert_eq!(state.history.older[0][0], 1.);
    p.short_mdct = true;
    p.temporal_hole_fill = false;
    input.gains[0][0] = 0.5;
    for _ in 0..3 {
        assert_eq!(state.process(&p, &a, &s, &input).unwrap().filled_blocks, 0);
    }
    assert_eq!(state.history.short_frames, 3);
    assert_eq!(state.history.recent[0][0], 0.5);
    assert_eq!(state.history.older[0][0], 1.);
    assert_eq!(state.history.minimum_square[0][0], 8.);
    p.coding_mode = CodingMode::Silent;
    input.gains = [[0.; 22]; 2];
    input.vectors = [[0.; 1024]; 2];
    state.process(&p, &a, &s, &input).unwrap();
    assert_eq!(state.history.short_frames, 0);
    assert_eq!(state.history.older[0][0], 0.5);
    assert_eq!(state.history.recent[0][0], 0.);
    state.reset();
    assert_eq!(state, TemporalHoleFill::new(1).unwrap());
}

#[test]
fn independent_and_correlated_holes_restore_band_norms_and_seed_order() {
    for stereo in [2, 3] {
        let (mut p, mut a, s, input) = fixture(2);
        a.stereo.fill(stereo);
        let mut state = TemporalHoleFill::new(2).unwrap();
        state.process(&p, &a, &s, &input).unwrap();
        state.process(&p, &a, &s, &input).unwrap();
        p.short_mdct = true; // Keep is_sync=true: a K flag must not discard norms.
        let output = state.process(&p, &a, &s, &input).unwrap();
        assert_eq!(output.filled_blocks, 21 * 7 * 2);
        let mut seed = input.noise_seed;
        for _ in 0..(848 / 8 * 7) {
            seed = seed.wrapping_mul(0xac56_4b05).wrapping_add(0x61c8_8639);
            seed = if stereo == 3 {
                seed.wrapping_mul(0x3557_ee19).wrapping_add(0x6d2b_d856)
            } else {
                seed.wrapping_mul(0xac56_4b05).wrapping_add(0x61c8_8639)
            };
        }
        assert_eq!(output.noise_seed, seed);
        let mut offset = 0;
        for &n in &BAND_SIZES[..21] {
            for channel in 0..2 {
                let values = &output.vectors[channel][offset..offset + n as usize];
                let square: f64 = values.iter().map(|&x| f64::from(x).powi(2)).sum();
                assert!((square - 1.).abs() < 1e-6);
                assert!(values.iter().all(|&x| x != 0.));
            }
            offset += n as usize;
        }
    }
}

#[test]
fn startup_and_allocation_floor_do_not_inject_unpredicted_noise() {
    let (mut p, mut a, s, input) = fixture(1);
    p.short_mdct = true;
    let mut state = TemporalHoleFill::new(1).unwrap();
    assert_eq!(state.process(&p, &a, &s, &input).unwrap().filled_blocks, 0);
    p.short_mdct = false;
    state.process(&p, &a, &s, &input).unwrap();
    state.process(&p, &a, &s, &input).unwrap();
    p.short_mdct = true;
    a.spectral_bits.fill(u16::MAX);
    let output = state.process(&p, &a, &s, &input).unwrap();
    assert_eq!(output.filled_blocks, 0);
    assert_eq!(output.noise_seed, input.noise_seed);
    assert_eq!(output.vectors, input.vectors);
}

#[test]
fn errors_preserve_histories_and_independent_instances() {
    let (mut p, a, s, mut input) = fixture(2);
    let mut one = TemporalHoleFill::new(2).unwrap();
    let other = one.clone();
    one.process(&p, &a, &s, &input).unwrap();
    assert_ne!(one.history.recent, other.history.recent);
    let before = one.clone();
    p.short_mdct = true;
    for invalid in [f32::INFINITY, f32::NAN, f32::MAX] {
        input.vectors[1][840] = invalid;
        assert!(one.process(&p, &a, &s, &input).is_err());
        assert_eq!(one, before);
        assert_eq!(input.vectors[1][840].to_bits(), invalid.to_bits());
    }
    assert!(TemporalHoleFill::new(0).is_err());
    assert!(TemporalHoleFill::new(3).is_err());
}

#[test]
fn three_db_offset_and_twelve_decimal_attenuation_are_stable() {
    assert_eq!(thresholds::offset_index(2., 1.), 0.);
    assert_eq!(thresholds::offset_index(1., 1.), 0.);
    assert_eq!(thresholds::offset_index(0.5, 1.), 1.);
    assert!(thresholds::offset_index(0.8, 1.) > 0.5);
    assert_eq!(crate::spectral::temporal_tables::BIT_ATTENUATION[5], 0.5);
    assert_ne!(
        crate::spectral::temporal_tables::BIT_ATTENUATION[85],
        2_f32.powi(-17)
    );
    assert_eq!(
        crate::spectral::temporal_tables::INVERSE_ROOT[18],
        0.10206207
    );
    assert_ne!(
        crate::spectral::temporal_tables::INVERSE_ROOT[18],
        (1.0 / 96_f64.sqrt()) as f32
    );
}

#[test]
fn bit_threshold_uses_ceiling_and_third_short_frame_uses_confidence_history() {
    let (mut p, mut a, s, input) = fixture(1);
    let mut state = TemporalHoleFill::new(1).unwrap();
    state.process(&p, &a, &s, &input).unwrap();
    state.process(&p, &a, &s, &input).unwrap();
    p.short_mdct = true;
    a.spectral_bits[0] = 23; // 23 / 8 * 10 = 28.75, FCVTPU selects table[29].
    let blocks = state.analyze(&p, &input).unwrap();
    state.history.short_frames = 1;
    let levels = state.noise_levels(&p, &a, &input, &blocks, 0);
    let expected =
        crate::spectral::temporal_tables::BIT_ATTENUATION[29] * (1.0 / 8_f64.sqrt()) as f32;
    assert_eq!(levels[0][6], expected);
    state.history.minimum_square[0][0] = 1e-12;
    state.history.short_frames = 2;
    assert!(state.noise_levels(&p, &a, &input, &blocks, 0)[0][6] > 0.);
    state.history.short_frames = 3;
    assert_eq!(state.noise_levels(&p, &a, &input, &blocks, 0)[0][6], 0.);
}

#[test]
fn single_side_bandwidth_and_short_counter_wrap_keep_state_bounded() {
    for bands in [17, 19, 21, 22] {
        let (mut p, a, s, mut input) = fixture(2);
        p.effective_bands = bands;
        p.coding_mode = CodingMode::RightOnly;
        p.first_effective_channel = 1;
        p.effective_channels = 1;
        input.gains[0].fill(0.);
        input.vectors[0].fill(0.);
        let end: usize = BAND_SIZES[..bands as usize]
            .iter()
            .map(|&x| x as usize)
            .sum();
        input.gains[1][bands as usize..].fill(0.);
        input.vectors[1][end..].fill(0.);
        let mut state = TemporalHoleFill::new(2).unwrap();
        state.process(&p, &a, &s, &input).unwrap();
        state.process(&p, &a, &s, &input).unwrap();
        p.short_mdct = true;
        let output = state.process(&p, &a, &s, &input).unwrap();
        assert_eq!(output.vectors[0], [0.; 1024]);
        assert!(output.filled_blocks > 0);
        assert!(
            state.history.recent[1][bands as usize..]
                .iter()
                .all(|&v| v == 0.)
        );
        state.history.short_frames = u32::MAX;
        state.history.minimum_square[1][0] = 0.25;
        p.temporal_hole_fill = false;
        state.process(&p, &a, &s, &input).unwrap();
        assert_eq!(state.history.short_frames, 0);
        assert_eq!(state.history.minimum_square[1][0], 8.);
    }
}
