use super::*;

// Freeze the pre-optimization indexed traversal as a rounding check. The
// separate analytical DCT/window tests establish the mathematical transform;
// these require exact f32 bits, including signed zero and subnormal results.
fn scalar_inverse(vector: &mut [f32]) {
    let n = vector.len();
    let order = n.ilog2();
    for i in 0..n {
        let reversed = i.reverse_bits() >> (usize::BITS - order);
        if i < reversed {
            vector.swap(i, reversed);
        }
    }
    let mut half = n / 2;
    while half != 0 {
        for (group, pair) in vector.chunks_exact_mut(half * 2).enumerate() {
            for i in 0..half {
                let (a, b) = (pair[i], pair[i + half]);
                let (sum, difference) = (a + b, a - b);
                (pair[i], pair[i + half]) = if group % 2 == 0 {
                    (sum, difference)
                } else {
                    (difference, sum)
                };
            }
        }
        half /= 2;
    }
    for level in 1..=order {
        let size = 1 << level;
        let offset = size / 2 - 1;
        for block in vector.chunks_exact_mut(size) {
            for i in 0..size / 2 {
                let low = f32::from_bits(LOW[offset + i]);
                let high = f32::from_bits(HIGH[offset + i]);
                let residual = block[size - 1 - i] - block[i] * low;
                let first = block[i] + high * residual;
                block[i] = first;
                block[size - 1 - i] = residual - low * first;
            }
        }
    }
    vector.reverse();
}

fn scalar_overlap(previous: &mut [f32], current: &mut [f32], size: usize) {
    let offset = size - 128;
    for i in 0..size / 2 {
        let low = f32::from_bits(WINDOWS[offset + i]);
        let high = f32::from_bits(WINDOWS[offset + size - 1 - i]);
        let residual = current[size / 2 - 1 - i] - previous[i] * low;
        previous[i] += residual * high;
        current[size / 2 - 1 - i] = residual - low * previous[i];
    }
}

fn input(case: u32) -> [f32; 1032] {
    let mut random = case + 1;
    std::array::from_fn(|i| {
        random = random.wrapping_mul(1664525).wrapping_add(1013904223);
        let sign = random & 0x80000000;
        match case {
            0 => f32::from_bits(sign),
            1 => f32::from_bits(sign | (random & 0x7fffff)),
            2 => (i % 7) as f32 - 3.,
            3 => {
                if i.is_power_of_two() {
                    1.
                } else {
                    0.
                }
            }
            // Wide finite exponents without overflow after a 1024-point DCT.
            _ => f32::from_bits(sign | ((16 + (random >> 24) % 205) << 23) | (random & 0x7fffff)),
        }
    })
}

fn exact(actual: &[f32], expected: &[f32]) {
    assert_eq!(actual.len(), expected.len());
    for (i, (&a, &e)) in actual.iter().zip(expected).enumerate() {
        assert!(a.is_finite() && e.is_finite(), "nonfinite value {i}");
        assert_eq!(a.to_bits(), e.to_bits(), "sample {i}: {a} != {e}");
    }
}

#[test]
fn fused_interleaved_gather_matches_natural_scalar_transform_for_every_block() {
    for n in [128, 256, 512, 1024] {
        let blocks = 1024 / n;
        let scale = 1. / (n as f32).sqrt();
        for case in 0..32 {
            let source: [f32; 1024] = input(case)[..1024].try_into().unwrap();
            for block in 0..blocks {
                let mut actual = input(case + 1);
                let mut expected = actual;
                for bin in 0..n {
                    expected[bin] = source[block + bin * blocks] * scale;
                }
                scalar_inverse(&mut expected[..n]);
                inverse_interleaved(&source, block, blocks, &mut actual[..n], scale);
                exact(&actual, &expected);
            }
        }
    }
}

#[test]
fn all_transform_sizes_preserve_scalar_bits_and_slice_boundaries() {
    for n in [128, 256, 512, 1024] {
        for case in 0..32 {
            let mut actual = input(case);
            let mut expected = actual;
            inverse(&mut actual[..n]);
            scalar_inverse(&mut expected[..n]);
            exact(&actual, &expected);
        }
    }
}

#[test]
fn all_overlap_sizes_preserve_scalar_bits_and_slice_boundaries() {
    for n in [128, 256, 512, 1024] {
        for case in 0..32 {
            let mut a = input(case);
            let mut b = input(case ^ 1);
            let (mut expected_a, mut expected_b) = (a, b);
            overlap(&mut a, &mut b, n);
            scalar_overlap(&mut expected_a, &mut expected_b, n);
            exact(&a, &expected_a);
            exact(&b, &expected_b);
        }
    }
}
