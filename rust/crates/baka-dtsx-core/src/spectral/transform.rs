//! Bounded sequential Haar reshaping between partition and MDCT band order.

/// Convert a decoded, block-major partition band into the frame's interleaved
/// frequency order. Dimensions have been validated by the spectral reader.
pub(super) fn restore(vector: &mut [f32], base_blocks: usize, offset: usize, change: i8) {
    let blocks = shifted_blocks(base_blocks, change);
    let width = vector.len() / blocks;
    if blocks != 1 && width != 1 {
        let mut interleaved = [0.0; 208];
        for block in 0..blocks {
            for frequency in 0..width {
                interleaved[frequency * blocks + block] = vector[block * width + frequency];
            }
        }
        vector.copy_from_slice(&interleaved[..vector.len()]);
    }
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
    if blocks != 1 && width != 1 {
        let mut partitioned = [0.0; 208];
        for block in 0..blocks {
            for frequency in 0..width {
                partitioned[block * width + frequency] = vector[frequency * blocks + block];
            }
        }
        vector.copy_from_slice(&partitioned[..vector.len()]);
    }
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
    let mut destination = &mut scratch[..vector.len()];
    let mut source = vector;
    let mut in_scratch = false;
    let mut denominator = 1.0_f32;
    for _ in 0..change.unsigned_abs() {
        if change > 0 {
            if !blocks.is_multiple_of(2) {
                break;
            }
            let half = blocks / 2;
            for (frequency, (input, output)) in source
                .chunks_exact(blocks)
                .zip(destination.chunks_exact_mut(blocks))
                .enumerate()
            {
                let (first, second) = output.split_at_mut(half);
                let (sums, differences) = if (start + frequency).is_multiple_of(2) {
                    (first, second)
                } else {
                    (second, first)
                };
                for ((pair, sum), difference) in
                    input.as_chunks::<2>().0.iter().zip(sums).zip(differences)
                {
                    *sum = pair[0] + pair[1];
                    *difference = pair[0] - pair[1];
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
            for (frequency, (input, output)) in source
                .chunks_exact(blocks * 2)
                .zip(destination.chunks_exact_mut(blocks * 2))
                .enumerate()
            {
                let (first, second) = input.split_at(blocks);
                for ((&a, &b), pair) in first
                    .iter()
                    .zip(second)
                    .zip(output.as_chunks_mut::<2>().0.iter_mut())
                {
                    pair[0] = a + b;
                    pair[1] = if (start / 2 + frequency).is_multiple_of(2) {
                        a - b
                    } else {
                        b - a
                    };
                }
            }
            start /= 2;
            width = half;
            blocks *= 2;
        }
        // Every stage writes the entire active slice. Swap roles rather than
        // copying the stage back; the final scale also performs any copy-out.
        std::mem::swap(&mut source, &mut destination);
        in_scratch = !in_scratch;
        denominator *= std::f32::consts::SQRT_2;
    }
    let scale = 1.0 / denominator;
    if in_scratch {
        for (out, &value) in destination.iter_mut().zip(source.iter()) {
            *out = value * scale;
        }
    } else {
        for value in source {
            *value *= scale;
        }
    }
    (width, blocks)
}

#[cfg(test)]
mod tests;
