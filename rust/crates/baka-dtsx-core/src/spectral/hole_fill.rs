//! Frame-local spectral source selection and zero-pulse energy injection.
use crate::FullBandError;
use crate::allocation_tables::{BAND_SIZES, MEAN_Q10};
use crate::noise_sequence::waveform_noise;

pub(super) const EPSILON: f32 = f32::from_bits(0x1f80_0000);

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct HoleFillCounts {
    pub copied_partitions: u32,
    pub noise_partitions: u32,
    pub disabled_partitions: u32,
}

pub(super) struct HoleFill {
    // L/R and M/S histories contain only earlier bands of the current frame.
    history: [[f32; 1024]; 4],
    pub sources: [[f32; 208]; 2],
    pub available: bool,
    boundary_band: usize,
    previous_dense: bool,
    masked: bool,
    empty_blocks: [bool; 8],
    previous_stereo: u8,
}

impl Default for HoleFill {
    fn default() -> Self {
        Self {
            history: [[0.0; 1024]; 4],
            sources: [[0.0; 208]; 2],
            available: false,
            boundary_band: 0,
            previous_dense: true,
            masked: false,
            empty_blocks: [false; 8],
            previous_stereo: 0,
        }
    }
}

#[derive(Clone, Copy)]
pub(super) struct Band {
    pub index: usize,
    pub offset: usize,
    pub length: usize,
    pub stereo: u8,
    pub base_blocks: usize,
    pub change: i8,
    pub reconditioning: u8,
    pub requested: u32,
    pub last: bool,
}

impl HoleFill {
    pub fn prepare(&mut self, band: Band, energy: &[[i32; 22]; 2]) -> Result<(), FullBandError> {
        if band.stereo == 1 && matches!(self.previous_stereo, 2 | 3) {
            let mut offset = 0;
            for (index, &n) in BAND_SIZES.iter().enumerate().take(band.index) {
                self.make_mid_side(
                    index,
                    offset,
                    n as usize,
                    Some([energy[0][index], energy[1][index]]),
                )?;
                offset += n as usize;
            }
        }
        self.previous_stereo = band.stereo;
        let channels = if band.stereo == 0 { 1 } else { 2 };
        let n = band.length;
        let blocks = band.base_blocks;
        if n <= band.offset && (self.previous_dense || self.boundary_band == 0) {
            self.masked = false;
            self.boundary_band = band.index;
        }
        if blocks != 1 && self.boundary_band < band.index {
            let start = band.offset.saturating_sub(n);
            let width = n / blocks;
            let mut occupied = n;
            let mut empty = [false; 8];
            for (block, is_empty) in empty.iter_mut().enumerate().take(blocks) {
                *is_empty = (0..width).all(|i| {
                    let index = start + block + i * blocks;
                    if band.stereo < 2 {
                        self.history[2][index] == 0.0
                    } else {
                        // This mask checks both long and short blocks.
                        self.history[0][index] == 0.0 && self.history[3][index] == 0.0
                    }
                });
                if *is_empty {
                    occupied -= width;
                }
            }
            if (occupied * channels) < band.requested as usize {
                self.boundary_band = band.index;
                self.empty_blocks = empty;
                self.masked = true;
            }
        }
        self.previous_dense = n * channels < band.requested as usize;
        self.available = self.boundary_band != 0
            && !(band.reconditioning == 3 && blocks == 1 && band.change <= 0);
        if !self.available {
            return Ok(());
        }
        let end: usize = BAND_SIZES[..self.boundary_band]
            .iter()
            .map(|&v| v as usize)
            .sum();
        let start = end.saturating_sub(n);
        let planes = match band.stereo {
            0 => [2, 2],
            2 => [0, 1],
            _ => [2, 3],
        };
        for (source, plane) in self.sources.iter_mut().zip(planes) {
            source[..n].copy_from_slice(&self.history[plane][start..start + n]);
        }
        if blocks != 1 && self.masked {
            for (block, &empty) in self.empty_blocks.iter().enumerate().take(blocks) {
                if empty {
                    for i in 0..n / blocks {
                        for source in &mut self.sources {
                            source[block + i * blocks] = 0.0;
                        }
                    }
                }
            }
        }
        Ok(())
    }

    pub fn store(
        &mut self,
        band: Band,
        vectors: &[[f32; 1024]; 2],
        energy: &[[i32; 22]; 2],
    ) -> Result<(), FullBandError> {
        if band.last {
            return Ok(());
        }
        let gain = (band.length as f32).sqrt();
        let range = band.offset..band.offset + band.length;
        if band.stereo == 0 {
            for (out, &value) in self.history[2][range.clone()]
                .iter_mut()
                .zip(&vectors[0][range])
            {
                *out = gain * value;
            }
            return Ok(());
        }
        for (source, destination) in vectors.iter().zip(&mut self.history[..2]) {
            for (out, &value) in destination[range.clone()]
                .iter_mut()
                .zip(&source[range.clone()])
            {
                *out = gain * value;
            }
        }
        let weights = (band.stereo == 1).then_some([energy[0][band.index], energy[1][band.index]]);
        self.make_mid_side(band.index, band.offset, band.length, weights)
    }

    fn make_mid_side(
        &mut self,
        index: usize,
        offset: usize,
        n: usize,
        lognorms: Option<[i32; 2]>,
    ) -> Result<(), FullBandError> {
        let mut weights = [1.0; 2];
        if let Some(lognorms) = lognorms {
            for (weight, q) in weights.iter_mut().zip(lognorms) {
                // Fine energy is mean-subtracted. Restoring the common band
                // scale before f32 arithmetic matters to the M/S energy tie
                // decision, even though normalization later removes it.
                let adjusted = if q == -32768 {
                    q
                } else {
                    q.checked_add(MEAN_Q10[index])
                        .ok_or(FullBandError::Invalid("spectral energy mean overflow"))?
                };
                *weight = (adjusted as f32 * (1.0 / 1024.0)).exp2();
            }
        }
        for i in offset..offset + n {
            let left = weights[0] * self.history[0][i];
            let right = weights[1] * self.history[1][i];
            self.history[2][i] = left + right;
            self.history[3][i] = left - right;
        }
        let range = offset..offset + n;
        let energies = [
            energy(&self.history[2][range.clone()]),
            energy(&self.history[3][range.clone()]),
        ];
        let gain = (n as f32).sqrt();
        for plane in &mut self.history[2..] {
            normalize(&mut plane[range.clone()], gain)?;
        }
        if lognorms.is_some() {
            let from = if energies[1] > energies[0] { 3 } else { 2 };
            for i in range {
                self.history[5 - from][i] = self.history[from][i];
            }
        }
        Ok(())
    }
}

pub(super) fn fill(
    vector: &mut [f32],
    source: Option<&[f32]>,
    gain: f32,
    allowed: bool,
    seed: &mut u32,
    counts: &mut HoleFillCounts,
) -> Result<(), FullBandError> {
    if !allowed {
        vector.fill(0.0);
        counts.disabled_partitions += 1;
        return Ok(());
    }
    if let Some(source) = source.filter(|s| s.iter().any(|&v| v != 0.0)) {
        vector.copy_from_slice(source);
        counts.copied_partitions += 1;
    } else {
        for value in vector.iter_mut() {
            *value = waveform_noise(seed);
        }
        counts.noise_partitions += 1;
    }
    normalize(vector, gain)
}

pub(super) fn energy(vector: &[f32]) -> f32 {
    vector.iter().fold(0.0, |sum, &v| sum + v * v)
}

pub(super) fn normalize(vector: &mut [f32], gain: f32) -> Result<(), FullBandError> {
    let square = energy(vector);
    if !square.is_finite() {
        return Err(FullBandError::Invalid("nonfinite spectral normalization"));
    }
    let scale = (1.0 / (square.sqrt() + EPSILON)) * gain;
    for value in vector {
        *value *= scale;
    }
    Ok(())
}

#[cfg(test)]
mod tests;
