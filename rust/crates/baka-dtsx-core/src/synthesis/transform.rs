use super::tables::{HIGH, LOW, WINDOWS};

/// Orthogonal DCT-IV implemented as bit reversal, signed Walsh butterflies,
/// and three-shear rotations. Keep separate f32 multiply/add rounding.
#[cfg(test)]
pub(super) fn inverse(vector: &mut [f32]) {
    let n = vector.len();
    let order = n.ilog2();
    for i in 0..n {
        let reversed = i.reverse_bits() >> (usize::BITS - order);
        if i < reversed {
            vector.swap(i, reversed);
        }
    }
    inverse_bit_reversed(vector);
}

/// Gather and scale directly in bit-reversed order. Multiplications are
/// independent; this removes the separate in-place swap pass without changing
/// any value presented to the butterfly/rotation stages.
pub(super) fn inverse_interleaved(
    spectrum: &[f32; 1024],
    block: usize,
    blocks: usize,
    vector: &mut [f32],
    scale: f32,
) {
    debug_assert_eq!(vector.len() * blocks, 1024);
    debug_assert!(block < blocks);
    let shift = usize::BITS - (vector.len() / 4).ilog2();
    // The low two index bits select spectrum quarters after bit reversal.
    // Gather four values per rbit and expose their independent scaling to SLP.
    for (group, values) in vector.as_chunks_mut::<4>().0.iter_mut().enumerate() {
        let base = block + (group.reverse_bits() >> shift) * blocks;
        *values = [
            spectrum[base] * scale,
            spectrum[base + 512] * scale,
            spectrum[base + 256] * scale,
            spectrum[base + 768] * scale,
        ];
    }
    inverse_bit_reversed(vector);
}

fn inverse_bit_reversed(vector: &mut [f32]) {
    let n = vector.len();
    let order = n.ilog2();
    let mut half = n / 2;
    while half >= 8 {
        for (group, pair) in vector.chunks_exact_mut(half * 2).enumerate() {
            // Disjoint equal-length halves let the compiler vectorize pairs
            // without alias checks or per-element dynamic index bounds.
            let (left, right) = pair.split_at_mut(half);
            if group % 2 == 0 {
                for (a, b) in left.iter_mut().zip(right) {
                    (*a, *b) = (*a + *b, *a - *b);
                }
            } else {
                for (a, b) in left.iter_mut().zip(right) {
                    (*a, *b) = (*a - *b, *a + *b);
                }
            }
        }
        half /= 2;
    }
    finish_sixteen(vector);
    for level in 5..order {
        let size = 1 << level;
        let half = size / 2;
        let offset = half - 1;
        let low = &LOW[offset..offset + half];
        let high = &HIGH[offset..offset + half];
        for block in vector.chunks_exact_mut(size) {
            let (left, right) = block.split_at_mut(half);
            rotate::<4, false>(left, right, low, high);
        }
    }
    // The final rotation pairs are also the pairs exchanged by the final
    // reversal. Swap their writeback destinations without another traversal.
    let half = n / 2;
    let offset = half - 1;
    let (left, right) = vector.split_at_mut(half);
    rotate::<4, true>(
        left,
        right,
        &LOW[offset..offset + half],
        &HIGH[offset..offset + half],
    );
}

// One more butterfly and rotation level stays within each sixteen-value tile.
fn finish_sixteen(vector: &mut [f32]) {
    for values in vector.as_chunks_mut::<16>().0 {
        for (group, pair) in values.as_chunks_mut::<8>().0.iter_mut().enumerate() {
            let (left, right) = pair.split_at_mut(4);
            for (a, b) in left.iter_mut().zip(right) {
                (*a, *b) = if group == 0 {
                    (*a + *b, *a - *b)
                } else {
                    (*a - *b, *a + *b)
                };
            }
        }
        finish_eight(values);
        let (left, right) = values.split_at_mut(8);
        rotate::<4, false>(left, right, &LOW[7..15], &HIGH[7..15]);
    }
}

/// The final two butterfly stages and first three rotation levels never cross
/// an eight-value tile. Fuse their traversals, preserving every f32 operation
/// and the dependency order within a tile, before processing larger rotations.
fn finish_eight(vector: &mut [f32]) {
    debug_assert!(vector.len().is_multiple_of(8));
    for values in vector.as_chunks_mut::<8>().0 {
        let [a, b, c, d, e, f, g, h] = *values;
        let ac = a + c;
        let bd = b + d;
        let amc = a - c;
        let bmd = b - d;
        let emg = e - g;
        let fmh = f - h;
        let epg = e + g;
        let fph = f + h;
        *values = [
            ac + bd,
            ac - bd,
            amc - bmd,
            amc + bmd,
            emg + fmh,
            emg - fmh,
            epg - fph,
            epg + fph,
        ];
        for pair in values.as_chunks_mut::<2>().0.iter_mut() {
            let (left, right) = pair.split_at_mut(1);
            rotate::<1, false>(left, right, &LOW[..1], &HIGH[..1]);
        }
        for quad in values.as_chunks_mut::<4>().0.iter_mut() {
            let (left, right) = quad.split_at_mut(2);
            rotate::<2, false>(left, right, &LOW[1..3], &HIGH[1..3]);
        }
        let (left, right) = values.split_at_mut(4);
        rotate::<4, false>(left, right, &LOW[3..7], &HIGH[3..7]);
    }
}

// Four independent pairs expose fixed-size arithmetic to the compiler's SLP
// vectorizer without intrinsics or unsafe. The first two stages use 1/2 pairs.
// All stage half-lengths are powers of two, so these chunks have no remainder.
#[inline]
fn rotate<const PAIRS: usize, const REVERSE: bool>(
    left: &mut [f32],
    right: &mut [f32],
    low: &[u32],
    high: &[u32],
) {
    debug_assert!(left.len().is_multiple_of(PAIRS));
    debug_assert_eq!(left.len(), right.len());
    debug_assert_eq!(left.len(), low.len());
    debug_assert_eq!(left.len(), high.len());
    for (((a, b), low), high) in left
        .as_chunks_mut::<PAIRS>()
        .0
        .iter_mut()
        .zip(right.as_chunks_mut::<PAIRS>().0.iter_mut().rev())
        .zip(low.as_chunks::<PAIRS>().0)
        .zip(high.as_chunks::<PAIRS>().0)
    {
        for i in 0..PAIRS {
            let low = f32::from_bits(low[i]);
            let high = f32::from_bits(high[i]);
            let residual = b[PAIRS - 1 - i] - a[i] * low;
            let first = a[i] + high * residual;
            let second = residual - low * first;
            (a[i], b[PAIRS - 1 - i]) = if REVERSE {
                (second, first)
            } else {
                (first, second)
            };
        }
    }
}

pub(super) fn overlap(previous: &mut [f32], current: &mut [f32], size: usize) {
    let offset = size - 128; // concatenated 128, 256, 512, 1024 windows
    let half = size / 2;
    let factors = WINDOWS[offset..offset + half]
        .iter()
        .zip(WINDOWS[offset + half..offset + size].iter().rev());
    for ((a, b), (&low, &high)) in previous[..half]
        .iter_mut()
        .zip(current[..half].iter_mut().rev())
        .zip(factors)
    {
        let low = f32::from_bits(low);
        let high = f32::from_bits(high);
        let residual = *b - *a * low;
        *a += residual * high;
        *b = residual - low * *a;
    }
}

#[cfg(test)]
mod tests;
