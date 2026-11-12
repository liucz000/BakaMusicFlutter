use super::*;

fn compare(actual: &mut Limiter, reference: &mut Limiter, peaks: [f32; 32], seed: &mut u32) {
    let tail = std::array::from_fn(|_| {
        std::array::from_fn(|_| {
            *seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            *seed as i32 as f32 / i32::MAX as f32
        })
    });
    actual.advance_peaks(&peaks, &tail);
    // The pre-optimization recurrence is retained as the out-of-range fallback.
    reference.advance_unscaled(&peaks, &tail);
    assert!(actual.same_state(reference), "peaks: {peaks:?}");
}

#[test]
fn scaled_replay_preserves_all_history_bits_across_thresholds_and_subnormals() {
    let q: f32 = 1.0 / 8_388_608.0;
    let mut seed = 0x1937_5016_u32;
    let values = [
        0.0,
        f32::from_bits(1),
        f32::MIN_POSITIVE.next_down(),
        f32::MIN_POSITIVE,
        q.next_down(),
        q,
        q.next_up(),
        0.01,
        0.1,
        0.425,
        0.85_f32.next_down(),
        0.85,
        0.85_f32.next_up(),
        1.0,
        1.414,
        2.0,
        4.0,
        127.999,
        128.0,
    ];
    for initial in values {
        let history = (initial * 8_388_608.0) as i32 as f32 * q;
        let mut actual = Limiter {
            envelope: [history; 32],
            sum: history * 32.0,
            last_peak: initial,
            ..Limiter::default()
        };
        let mut reference = actual.clone();
        // Sustained silence/hot input, alternating peaks and all three branches.
        for peak in values {
            compare(&mut actual, &mut reference, [peak; 32], &mut seed);
            compare(&mut actual, &mut reference, [0.; 32], &mut seed);
        }
        for frame in 0..128 {
            let previous = actual.envelope[31];
            let threshold = match frame % 3 {
                0 => previous + previous,
                1 => previous.max(0.85),
                _ => previous * 1.414,
            };
            let peaks = std::array::from_fn(|i| {
                seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                match i % 4 {
                    0 => threshold.next_down().clamp(0.0, 128.0),
                    1 => threshold.min(128.0),
                    2 => threshold.next_up().min(128.0),
                    _ => f32::from_bits(seed % (128.0_f32.to_bits() + 1)),
                }
            });
            compare(&mut actual, &mut reference, peaks, &mut seed);
        }
        // A later ordinary PCM block must see exactly the same complete state.
        let mut left = [[0.; 256]; 2];
        let mut right = left;
        let input = [[0.3; 256], [-0.7; 256]];
        actual.process(&input, &mut left);
        reference.process(&input, &mut right);
        assert!(actual.same_state(&reference));
        assert!(
            left.iter()
                .flatten()
                .zip(right.iter().flatten())
                .all(|(a, b)| a.to_bits() == b.to_bits())
        );
    }
}

#[test]
fn replay_falls_back_for_out_of_range_history_and_peaks_without_changing_semantics() {
    let mut seed = 71;
    for exceptional in [
        -0.0,
        -1.0,
        -256.0,
        128.0_f32.next_up(),
        256.0,
        f32::MAX,
        f32::INFINITY,
        f32::NEG_INFINITY,
        f32::from_bits(0x7fc0_1937),
    ] {
        for location in 0..3 {
            let mut actual = Limiter::default();
            let mut peaks = [0.1; 32];
            match location {
                0 => peaks[17] = exceptional,
                1 => actual.last_peak = exceptional,
                _ => actual.envelope[31] = exceptional,
            }
            let mut reference = actual.clone();
            compare(&mut actual, &mut reference, peaks, &mut seed);
            // Exercise recovery back into the bounded path from real Q23 history.
            for _ in 0..8 {
                compare(&mut actual, &mut reference, [0.1; 32], &mut seed);
            }
        }
    }
}
