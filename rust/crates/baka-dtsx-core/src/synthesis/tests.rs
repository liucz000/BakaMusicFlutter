use super::*;
use std::f64::consts::{FRAC_PI_2, PI};

const WINDOWS: [SynthesisWindow; 4] = [
    SynthesisWindow::Samples128,
    SynthesisWindow::Samples256,
    SynthesisWindow::Samples512,
    SynthesisWindow::Samples1024,
];

fn input(seed: usize) -> [[f32; 1024]; 2] {
    let mut input = [[0.; 1024]; 2];
    for (i, value) in input[0].iter_mut().enumerate() {
        *value = (((i * 37 + seed * 11) % 179) as i32 - 89) as f32 / 1024.;
    }
    input
}

// Independent O(N^2) DCT-IV and direct sine/cosine window, not the production
// Walsh/three-shear algorithm. Double precision provides an independent analytical check.
fn analytical(window: usize, input: &[f32; 1024]) -> [f64; 1024] {
    let mut result = [0.; 1024];
    let blocks = 1024 / window;
    for block in 0..blocks {
        for k in 0..window {
            let sum = (0..window)
                .map(|j| {
                    (PI / window as f64 * (k as f64 + 0.5) * (j as f64 + 0.5)).cos()
                        * f64::from(input[block + j * blocks])
                })
                .sum::<f64>();
            result[block * window + window - 1 - k] = sum * (2. / window as f64).sqrt();
        }
    }
    result
}

fn analytical_overlap(previous: &mut [f64], current: &mut [f64], n: usize) {
    for i in 0..n / 2 {
        let phase = FRAC_PI_2 * (FRAC_PI_2 * (i as f64 + 0.5) / n as f64).sin().powi(2);
        let (a, b) = (previous[i], current[n / 2 - i - 1]);
        previous[i] = a * phase.cos() - b * phase.sin();
        current[n / 2 - i - 1] = a * phase.sin() + b * phase.cos();
    }
}

fn analytical_step(
    previous: &mut [f64; 1024],
    prior: usize,
    n: usize,
    input: &[f32; 1024],
) -> [f64; 1024] {
    let mut current = analytical(n, input);
    let overlap = prior.min(n);
    analytical_overlap(
        &mut previous[1024 - overlap / 2..],
        &mut current[..overlap / 2],
        overlap,
    );
    for start in (n..1024).step_by(n) {
        let (before, after) = current.split_at_mut(start);
        analytical_overlap(&mut before[start - n / 2..], &mut after[..n / 2], n);
    }
    std::mem::replace(previous, current)
}

fn close(actual: &[f32], expected: &[f64]) {
    let peak = expected.iter().map(|v| v.abs()).fold(1e-10_f64, f64::max);
    for (i, (&a, &b)) in actual.iter().zip(expected).enumerate() {
        assert!(
            (f64::from(a) - b).abs() <= peak * 2e-6,
            "sample {i}: {a} != {b}"
        );
    }
}

#[test]
fn all_window_transitions_match_direct_dct_and_sine_windows() {
    for prior in WINDOWS {
        for current in WINDOWS {
            let mut state = ImdctSynthesis::new(1).unwrap();
            let mut history = [0.; 1024];
            let first = input(1);
            let second = input(2);
            let out = state.process_windowed(prior, &first).unwrap();
            close(
                &out.samples[0],
                &analytical_step(&mut history, 1024, prior.samples(), &first[0]),
            );
            close(&state.history[0], &history);
            let out = state.process_windowed(current, &second).unwrap();
            close(
                &out.samples[0],
                &analytical_step(&mut history, prior.samples(), current.samples(), &second[0]),
            );
            close(&state.history[0], &history);
            assert!(out.samples[1].iter().all(|&x| x == 0.));
        }
    }
}

#[test]
fn delayed_history_survives_silence_then_clears() {
    let mut state = ImdctSynthesis::new(1).unwrap();
    let first = state.process_windowed(WINDOWS[3], &input(1)).unwrap();
    assert!(first.samples[0][..512].iter().all(|&x| x == 0.));
    assert!(state.history[0].iter().any(|&x| x != 0.));
    let silent = [[0.; 1024]; 2];
    let second = state.process_windowed(WINDOWS[3], &silent).unwrap();
    assert!(second.samples[0].iter().any(|&x| x != 0.));
    state.process_windowed(WINDOWS[3], &silent).unwrap();
    assert!(state.history.iter().flatten().all(|&x| x == 0.));
    let fourth = state.process_windowed(WINDOWS[3], &silent).unwrap();
    assert!(fourth.samples.iter().flatten().all(|&x| x == 0.));
}

#[test]
fn reset_and_interleaved_instances_keep_channels_isolated() {
    let mut left = ImdctSynthesis::new(1).unwrap();
    let mut right = ImdctSynthesis::new(1).unwrap();
    let mut stereo = ImdctSynthesis::new(2).unwrap();
    for (index, window) in WINDOWS.into_iter().cycle().take(12).enumerate() {
        let a = input(index);
        let b = input(index + 5);
        let out = stereo.process_windowed(window, &[a[0], b[0]]).unwrap();
        assert_eq!(
            out.samples[0],
            left.process_windowed(window, &a).unwrap().samples[0]
        );
        assert_eq!(
            out.samples[1],
            right.process_windowed(window, &b).unwrap().samples[0]
        );
    }
    left.reset();
    assert_eq!(left, ImdctSynthesis::new(1).unwrap());
    assert_ne!(right, left);
}

#[test]
fn invalid_inputs_and_late_overflow_never_advance_history() {
    assert!(ImdctSynthesis::new(0).is_err());
    assert!(ImdctSynthesis::new(3).is_err());
    let mut state = ImdctSynthesis::new(2).unwrap();
    state.process_windowed(WINDOWS[0], &input(1)).unwrap();
    let before = state.clone();
    for invalid in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY, f32::MAX] {
        let mut data = input(2);
        data[1].fill(invalid);
        assert!(state.process_windowed(WINDOWS[3], &data).is_err());
        assert_eq!(state, before);
    }
    let mut mono = ImdctSynthesis::new(1).unwrap();
    assert!(
        mono.process_windowed(WINDOWS[0], &[input(1)[0]; 2])
            .is_err()
    );
    assert_eq!(mono, ImdctSynthesis::new(1).unwrap());
}

#[test]
fn sync_preserves_overlap_and_silent_uses_long_window() {
    let mut prefix = FullBandPrefix {
        is_sync: true,
        coding_mode: CodingMode::Full,
        channels: 1,
        effective_bands: 21,
        first_effective_channel: 0,
        effective_channels: 1,
        long_term: crate::LongTermParameters::default(),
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
    let mut spectrum = TemporalSpectrum {
        vectors: input(1),
        noise_seed: 0,
        filled_blocks: 0,
    };
    let mut state = ImdctSynthesis::new(1).unwrap();
    state.process(&prefix, &spectrum).unwrap();
    let mut control = state.clone();
    assert_eq!(
        state.process(&prefix, &spectrum),
        control.process_windowed(WINDOWS[0], &spectrum.vectors)
    );
    prefix.coding_mode = CodingMode::Silent;
    assert!(state.process(&prefix, &spectrum).is_err());
    spectrum.vectors = [[0.; 1024]; 2];
    state.process(&prefix, &spectrum).unwrap();
    assert_eq!(state.previous_window(), WINDOWS[3]);
}
