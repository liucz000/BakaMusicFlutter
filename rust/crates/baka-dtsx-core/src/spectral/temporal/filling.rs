use super::*;
use crate::spectral::reconstruction::split_norms;

#[allow(clippy::too_many_arguments)]
pub(super) fn fill(
    prefix: &FullBandPrefix,
    allocation: &AllocationFrame,
    spectral: &SpectralFrame,
    input: &EnergyScaledSpectrum,
    blocks: &Blocks,
    levels: &[[f32; 8]; 2],
    (band, offset, n): (usize, usize, usize),
    output: &mut TemporalSpectrum,
) -> Result<(), FullBandError> {
    let first = prefix.first_effective_channel as usize;
    let end = first + prefix.effective_channels as usize;
    let mut modified = [false; 2];
    let mut probability = None;
    for (block, _) in levels[0].iter().enumerate() {
        let joint = end - first == 2
            && matches!(allocation.stereo[band], 1 | 3)
            && blocks.empty[first][band][block]
            && blocks.empty[end - 1][band][block];
        if joint {
            let [left, right] = [levels[0][block], levels[1][block]];
            if left <= 0. && right <= 0. {
                continue;
            }
            let limit = if let Some(p) = probability {
                p
            } else {
                let mid = split_norms(spectral.stereo_beta_q11[band])?[0];
                let p = (f64::from(mid * mid) * 4294967296.0) as u64;
                probability = Some(p);
                p
            };
            for bin in 0..n / 8 {
                output.noise_seed = sign_step(output.noise_seed);
                let sign = if output.noise_seed & 0x8000_0000 != 0 {
                    1.0
                } else {
                    -1.0
                };
                output.noise_seed = output
                    .noise_seed
                    .wrapping_mul(0x3557_ee19)
                    .wrapping_add(0x6d2b_d856);
                let correlation = if u64::from(output.noise_seed) >= limit {
                    -1.0
                } else {
                    1.0
                };
                let index = offset + block + bin * 8;
                output.vectors[0][index] = sign * left;
                output.vectors[1][index] = (sign * right) * correlation;
            }
            modified = [true; 2];
            output.filled_blocks += 2;
        } else {
            for channel in first..end {
                let level = levels[channel][block];
                if !blocks.empty[channel][band][block] || level <= 0. {
                    continue;
                }
                for bin in 0..n / 8 {
                    output.noise_seed = sign_step(output.noise_seed);
                    let sign = if output.noise_seed & 0x8000_0000 != 0 {
                        1.0
                    } else {
                        -1.0
                    };
                    output.vectors[channel][offset + block + bin * 8] = level * sign;
                }
                modified[channel] = true;
                output.filled_blocks += 1;
            }
        }
    }
    for (channel, &changed) in modified.iter().enumerate().take(end).skip(first) {
        if !changed {
            continue;
        }
        let vector = &mut output.vectors[channel][offset..offset + n];
        let mut lanes = [0.0_f32; 4];
        for group in vector.as_chunks::<4>().0.iter() {
            for lane in 0..4 {
                lanes[lane] += group[lane] * group[lane];
            }
        }
        let square = (lanes[2] + lanes[0]) + (lanes[3] + lanes[1]);
        let factor = input.gains[channel][band] / (square.sqrt() + EPSILON);
        if !square.is_finite() || !factor.is_finite() {
            return Err(FullBandError::Invalid("temporal renormalization overflow"));
        }
        for value in vector {
            *value *= factor;
            if !value.is_finite() {
                return Err(FullBandError::Invalid("temporal coefficient overflow"));
            }
        }
    }
    Ok(())
}

fn sign_step(seed: u32) -> u32 {
    seed.wrapping_mul(0xac56_4b05).wrapping_add(0x61c8_8639)
}
