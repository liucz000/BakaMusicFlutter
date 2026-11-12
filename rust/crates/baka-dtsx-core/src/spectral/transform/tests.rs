use super::*;
use crate::allocation_tables::BAND_SIZES;

#[test]
fn block_interleave_and_signed_haar_pairs() {
    let mut vector = std::array::from_fn::<_, 16, _>(|i| i as f32);
    restore(&mut vector, 8, 0, 0);
    assert_eq!(
        vector,
        [
            0., 2., 4., 6., 8., 10., 12., 14., 1., 3., 5., 7., 9., 11., 13., 15.
        ]
    );
    prepare(&mut vector, 8, 0, 0);
    assert_eq!(vector, std::array::from_fn(|i| i as f32));
    let mut vector = [1., 2., 3., 4., 10., 20., 30., 40.];
    restore(&mut vector, 1, 8, 1);
    let scale = 1.0 / std::f32::consts::SQRT_2;
    assert_eq!(
        vector,
        [11., -9., -18., 22., 33., -27., -36., 44.].map(|v| v * scale)
    );
}

#[test]
fn all_band_resolutions_preserve_energy_and_round_trip() {
    for base in [1, 8] {
        let mut offset = 0;
        for (band, &size) in BAND_SIZES.iter().enumerate() {
            let n = size as usize;
            for change in -3_i8..=4 {
                let exponent = if base == 8 { 3 } else { 0 } + i32::from(change);
                let limit = if band < 8 { 3 } else { 4 };
                if !(0..=limit).contains(&exponent) {
                    continue;
                }
                let mut vector =
                    std::array::from_fn::<_, 208, _>(|i| ((i * 23 % 29) as f32 - 14.) / 17.);
                let original = vector;
                let energy = |v: &[f32]| v.iter().map(|&v| f64::from(v).powi(2)).sum::<f64>();
                restore(&mut vector[..n], base, offset, change);
                assert!((energy(&vector[..n]) / energy(&original[..n]) - 1.).abs() < 2e-6);
                prepare(&mut vector[..n], base, offset, change);
                assert!(
                    vector
                        .iter()
                        .zip(original)
                        .all(|(a, b)| (*a - b).abs() < 2e-6),
                    "band={band} base={base} change={change}"
                );
                assert_eq!(&vector[n..], &original[n..]);
            }
            offset += n;
        }
    }
}

#[test]
fn reshaping_matches_original_bits_for_every_band_resolution_and_slice_boundary() {
    for case in 0..32_u32 {
        let mut seed = 0x1937_5016_u32 ^ case;
        let original: [f32; 208] = std::array::from_fn(|_| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            match case {
                0 => 0.,
                1 => -0.,
                2 => f32::from_bits(seed & 0x807f_ffff),
                _ => f32::from_bits((seed & 0x807f_ffff) | (((seed >> 24) % 180 + 30) << 23)),
            }
        });
        for base in [1, 8] {
            let mut offset = 0;
            for (band, &length) in BAND_SIZES.iter().enumerate() {
                let n = length as usize;
                for change in -3_i8..=4 {
                    let exponent = if base == 8 { 3 } else { 0 } + i32::from(change);
                    if !(0..=if band < 8 { 3 } else { 4 }).contains(&exponent) {
                        continue;
                    }
                    for prepare_first in [false, true] {
                        let mut actual = original;
                        let mut expected = original;
                        if prepare_first {
                            prepare(&mut actual[..n], base, offset, change);
                            scalar::prepare(&mut expected[..n], base, offset, change);
                        } else {
                            restore(&mut actual[..n], base, offset, change);
                            scalar::restore(&mut expected[..n], base, offset, change);
                        }
                        for (i, (a, b)) in actual.iter().zip(expected).enumerate() {
                            assert_eq!(
                                a.to_bits(),
                                b.to_bits(),
                                "case={case} band={band} base={base} change={change} prepare={prepare_first} index={i}"
                            );
                        }
                    }
                }
                offset += n;
            }
        }
    }
}

mod scalar {
    // Original scalar/copy implementation retained as independent bit-exact check.

    /// Convert a decoded, block-major partition band into the frame's interleaved
    /// frequency order. Dimensions have been validated by the spectral reader.
    pub(super) fn restore(vector: &mut [f32], base_blocks: usize, offset: usize, change: i8) {
        let blocks = shifted_blocks(base_blocks, change);
        let width = vector.len() / blocks;
        let mut interleaved = [0.0; 208];
        for block in 0..blocks {
            for frequency in 0..width {
                interleaved[frequency * blocks + block] = vector[block * width + frequency];
            }
        }
        vector.copy_from_slice(&interleaved[..vector.len()]);
        if change != 0 {
            haar(vector, offset / blocks, width, blocks, change);
        }
    }

    /// Convert a source band in the frame's frequency order to the current band's
    /// partition order, using the inverse sequence of Haar stages.
    pub(super) fn prepare(vector: &mut [f32], base_blocks: usize, offset: usize, change: i8) {
        let width = vector.len() / base_blocks;
        let (width, blocks) = if change == 0 {
            (width, base_blocks)
        } else {
            haar(vector, offset / base_blocks, width, base_blocks, -change)
        };
        let mut partitioned = [0.0; 208];
        for block in 0..blocks {
            for frequency in 0..width {
                partitioned[block * width + frequency] = vector[frequency * blocks + block];
            }
        }
        vector.copy_from_slice(&partitioned[..vector.len()]);
    }

    fn shifted_blocks(base: usize, change: i8) -> usize {
        if change >= 0 {
            base << change
        } else {
            base >> -change
        }
    }

    fn haar(
        vector: &mut [f32],
        mut start: usize,
        mut width: usize,
        mut blocks: usize,
        change: i8,
    ) -> (usize, usize) {
        let mut scratch = [0.0; 208];
        let mut denominator = 1.0_f32;
        for _ in 0..change.unsigned_abs() {
            if change > 0 {
                if !blocks.is_multiple_of(2) {
                    break;
                }
                let half = blocks / 2;
                for frequency in 0..width {
                    for block in 0..half {
                        let a = vector[frequency * blocks + 2 * block];
                        let b = vector[frequency * blocks + 2 * block + 1];
                        let pair = if (start + frequency).is_multiple_of(2) {
                            [a + b, a - b]
                        } else {
                            [a - b, a + b]
                        };
                        scratch[2 * frequency * half + block] = pair[0];
                        scratch[(2 * frequency + 1) * half + block] = pair[1];
                    }
                }
                start *= 2;
                width *= 2;
                blocks = half;
            } else {
                if !(start | width).is_multiple_of(2) {
                    break;
                }
                let half = width / 2;
                for frequency in 0..half {
                    for block in 0..blocks {
                        let a = vector[2 * frequency * blocks + block];
                        let b = vector[(2 * frequency + 1) * blocks + block];
                        let difference = if (start / 2 + frequency).is_multiple_of(2) {
                            a - b
                        } else {
                            b - a
                        };
                        scratch[frequency * blocks * 2 + block * 2] = a + b;
                        scratch[frequency * blocks * 2 + block * 2 + 1] = difference;
                    }
                }
                start /= 2;
                width = half;
                blocks *= 2;
            }
            vector.copy_from_slice(&scratch[..vector.len()]);
            denominator *= std::f32::consts::SQRT_2;
        }
        let scale = 1.0 / denominator;
        for value in vector {
            *value *= scale;
        }
        (width, blocks)
    }
}
