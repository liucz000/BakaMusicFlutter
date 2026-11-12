//! Floating pulse reconstruction before spectral hole filling and TF/MS transforms.
use super::{Partition, SpectralEvent, SpectralFrame, SplitRatio};
use crate::{AllocationFrame, FullBandError, FullBandPrefix};

/// Bounded observations of the actual floating reconstruction. An observer may
/// see partial events on failure; commit histories only after the frame succeeds.
#[derive(Debug)]
pub enum PulseReconstructionEvent<'a> {
    Ratio {
        ratio: SplitRatio,
        norms: [f32; 2],
    },
    Partition {
        channel: u8,
        offset: u16,
        blocks: u8,
        k: u16,
        gain: f32,
        reconditioning: u8,
        values: &'a [f32],
    },
}

/// Normalized and reconditioned nonzero pulse partitions, still in partition
/// order and LR/MS coding components. K=0 partitions remain zero. These are not
/// final MDCT coefficients: hole filling, TF/MS transforms, final energy scaling
/// and temporal reconstruction must follow before synthesis.
#[derive(Debug, Clone, PartialEq)]
pub struct PulseReconstruction {
    pub vectors: [[f32; 1024]; 2],
    /// MS gains for the later MS-to-LR transform; zero for other bands.
    pub stereo_norms: [[f32; 2]; 22],
}

impl PulseReconstruction {
    pub fn read(
        prefix: &FullBandPrefix,
        payload: &[u8],
        start_bit: usize,
        allocation: &AllocationFrame,
        fine_lognorms: &[[i32; 22]; 2],
    ) -> Result<(SpectralFrame, Self), FullBandError> {
        Self::read_with_observers(
            prefix,
            payload,
            start_bit,
            allocation,
            fine_lognorms,
            |_| {},
            |_| {},
        )
    }

    /// Decode original spectral bits once, observing integer and floating
    /// results independently. No reference vectors or gains are accepted.
    pub fn read_with_observers(
        prefix: &FullBandPrefix,
        payload: &[u8],
        start_bit: usize,
        allocation: &AllocationFrame,
        fine_lognorms: &[[i32; 22]; 2],
        observe: impl FnMut(SpectralEvent<'_>),
        mut reconstructed: impl FnMut(PulseReconstructionEvent<'_>),
    ) -> Result<(SpectralFrame, Self), FullBandError> {
        let mut result = Self {
            vectors: [[0.0; 1024]; 2],
            stereo_norms: [[0.0; 2]; 22],
        };
        let mut rebuilder = Reconstructor {
            output: &mut result,
            observe: &mut reconstructed,
            normalized: None,
        };
        let integers = SpectralFrame::read_inner(
            prefix,
            payload,
            start_bit,
            allocation,
            fine_lognorms,
            observe,
            Some(&mut rebuilder),
        )?;
        Ok((integers, result))
    }
}

pub(super) struct Reconstructor<'a> {
    pub output: &'a mut PulseReconstruction,
    pub observe: &'a mut dyn FnMut(PulseReconstructionEvent<'_>),
    pub normalized: Option<super::normalized::Context>,
}

impl Reconstructor<'_> {
    pub fn partition(&mut self, p: Partition, k: u16, level: u8, pulses: &[i16]) {
        let vector = &mut self.output.vectors[p.channel][p.offset..p.offset + p.length];
        reconstruct(pulses, p.gain, p.blocks, k, level, vector);
        (self.observe)(PulseReconstructionEvent::Partition {
            channel: p.channel as u8,
            offset: p.offset as u16,
            blocks: p.blocks,
            k,
            gain: p.gain,
            reconditioning: level,
            values: vector,
        });
    }
}

pub(super) fn split_norms(beta: i32) -> Result<[f32; 2], FullBandError> {
    match beta {
        -32767 => return Ok([0.0, 1.0]),
        32767 => return Ok([1.0, 0.0]),
        -32766..=32766 => {}
        _ => return Err(FullBandError::Invalid("spectral beta bounds")),
    }
    let magnitude = beta.unsigned_abs();
    // Round the fractional Q11 power to f32 before binary scaling.
    let fraction = (f64::from(magnitude & 2047) / 2048.0).exp2() as f32;
    let ratio = fraction * (1_u32 << (magnitude >> 11)) as f32;
    let ratio = if beta < 0 { 1.0 / ratio } else { ratio };
    let denominator = (ratio * ratio + 1.0).sqrt();
    Ok([ratio / denominator, 1.0 / denominator])
}

fn reconstruct(pulses: &[i16], gain: f32, blocks: u8, k: u16, level: u8, vector: &mut [f32]) {
    // Sum of squares is an exact integer here (K <= 256). Preserve the
    // reciprocal-then-gain order to retain f32 rounding.
    let square: i32 = pulses.iter().map(|&v| i32::from(v).pow(2)).sum();
    let scale = (1.0 / (square as f32).sqrt()) * gain;
    for (out, &pulse) in vector.iter_mut().zip(pulses) {
        *out = f32::from(pulse) * scale;
    }
    recondition(vector, blocks, k, level);
}

fn recondition(vector: &mut [f32], blocks: u8, k: u16, level: u8) {
    if k == 0 || usize::from(k) * 2 >= vector.len() || level == 0 {
        return;
    }
    let block_size = vector.len() / usize::from(blocks);
    let segments = block_size / 4;
    if segments == 0 {
        return;
    }
    // Host libm implementations can differ by one ULP here. That is small in
    // isolation but can reverse a later SHF M/S energy comparison. Use the
    // fixed portable Rust implementation for consistent rounding.
    let sigma = libm::expf(
        (libm::powf(f32::from(k) / vector.len() as f32, 0.73) * -3.0)
            / [0.36, 0.47, 0.75][usize::from(level - 1)],
    );
    let angle = sigma * std::f32::consts::FRAC_PI_4;
    let a = libm::cosf(angle);
    let b = libm::sinf(angle);
    let c = libm::sinf(-angle);
    let d = libm::sinf((sigma + sigma) * std::f32::consts::FRAC_PI_4);
    let scale = 1.0 / (a * a + b * b + c * c + d * d).sqrt();
    let matrix = [[a, -b, -c, -d], [b, a, d, -c], [c, -d, a, b], [d, c, -b, a]]
        .map(|row| row.map(|v| v * scale));
    let mut scratch = [0.0_f32; 208];
    for block in vector
        .chunks_exact_mut(block_size)
        .take(usize::from(blocks))
    {
        apply_matrix(&matrix, &mut block[..segments * 4]);
        if !block_size.is_multiple_of(4) {
            block.reverse();
            apply_matrix(&matrix, &mut block[..segments * 4]);
        }
        // Interleave only complete groups. A remainder stays at its current
        // position after the reversal and second matrix pass.
        for segment in 0..segments {
            for column in 0..4 {
                scratch[column * segments + segment] = block[segment * 4 + column];
            }
        }
        block[..segments * 4].copy_from_slice(&scratch[..segments * 4]);
    }
}

fn apply_matrix(matrix: &[[f32; 4]; 4], vector: &mut [f32]) {
    for chunk in vector.chunks_exact_mut(4) {
        let input: [f32; 4] = chunk.try_into().expect("four-coefficient matrix block");
        for (out, row) in chunk.iter_mut().zip(matrix) {
            *out = row.iter().zip(input).fold(0.0, |sum, (&a, b)| sum + a * b);
        }
    }
}

#[cfg(test)]
mod tests;
