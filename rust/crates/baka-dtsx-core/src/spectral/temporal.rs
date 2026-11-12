//! Stateful short-window energy injection between final band scaling and IMDCT.
use super::{EnergyScaledSpectrum, SpectralFrame};
use crate::allocation_tables::BAND_SIZES;
use crate::{AllocationFrame, CodingMode, FullBandError, FullBandPrefix};

mod filling;
mod thresholds;

const EPSILON: f32 = f32::from_bits(0x1f80_0000);
const UNBOUNDED: f32 = f32::from_bits(0x5f7f_ffd8);

/// Decoder-instance history. Long windows shift the two norms; short windows
/// retain their running minimum. Not reset by an ordinary sync/K packet.
#[derive(Debug, Clone, PartialEq)]
pub struct TemporalHistory {
    pub recent: [[f32; 22]; 2],
    pub older: [[f32; 22]; 2],
    pub minimum_square: [[f32; 22]; 2],
    pub short_frames: u32,
}

/// Frequency coefficients after temporal hole filling. IMDCT/LTS/deemphasis
/// and channel mapping/mixing remain necessary before this can become PCM.
#[derive(Debug, Clone, PartialEq)]
pub struct TemporalSpectrum {
    pub vectors: [[f32; 1024]; 2],
    pub noise_seed: u32,
    /// Channel/block pairs actually filled, summed across all bands.
    pub filled_blocks: u16,
}

#[derive(Debug, Clone, PartialEq)]
pub struct TemporalHoleFill {
    channels: u8,
    history: TemporalHistory,
}
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(TemporalHistory {
    recent,
    older,
    minimum_square,
    short_frames
});
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(TemporalHoleFill { channels, history });

struct Blocks {
    empty: [[[bool; 8]; 22]; 2],
    band_has_holes: [bool; 22],
    maximum_square: [[f32; 8]; 2],
}

impl TemporalHoleFill {
    pub fn new(channels: u8) -> Result<Self, FullBandError> {
        if !(1..=2).contains(&channels) {
            return Err(FullBandError::Unsupported("temporal channel count"));
        }
        Ok(Self {
            channels,
            history: TemporalHistory {
                recent: [[0.; 22]; 2],
                older: [[0.; 22]; 2],
                minimum_square: [[UNBOUNDED; 22]; 2],
                short_frames: 0,
            },
        })
    }

    /// Discard all retained norms when the owning decoder resets/seeks. This
    /// does not by itself restore all other decoder history needed for seek.
    pub fn reset(&mut self) {
        *self = Self::new(self.channels).expect("validated channel count");
    }

    pub fn history(&self) -> &TemporalHistory {
        &self.history
    }

    /// Process one full-band substream. Inputs are borrowed, working memory is
    /// fixed-size, and history commits only on full success. The owning decoder
    /// must additionally roll back this state if a later synthesis stage fails.
    pub fn process(
        &mut self,
        prefix: &FullBandPrefix,
        allocation: &AllocationFrame,
        spectral: &SpectralFrame,
        input: &EnergyScaledSpectrum,
    ) -> Result<TemporalSpectrum, FullBandError> {
        self.validate(prefix, allocation, spectral, input)?;
        let mut candidate = self.clone();
        let mut output = TemporalSpectrum {
            vectors: input.vectors,
            noise_seed: input.noise_seed,
            filled_blocks: 0,
        };
        // Silent frames use the long window regardless of a stale short flag.
        let short = prefix.short_mdct && prefix.coding_mode != CodingMode::Silent;
        candidate.history.short_frames = if short {
            candidate.history.short_frames.wrapping_add(1)
        } else {
            0
        };
        if candidate.history.short_frames == 0 {
            for row in &mut candidate.history.minimum_square[..self.channels as usize] {
                row.fill(UNBOUNDED);
            }
        }
        if short {
            let blocks = candidate.analyze(prefix, input)?;
            if prefix.temporal_hole_fill {
                let mut offset = 0;
                for (band, &n) in BAND_SIZES
                    .iter()
                    .enumerate()
                    .take(prefix.effective_bands.into())
                {
                    if blocks.band_has_holes[band] {
                        let levels =
                            candidate.noise_levels(prefix, allocation, input, &blocks, band);
                        filling::fill(
                            prefix,
                            allocation,
                            spectral,
                            input,
                            &blocks,
                            &levels,
                            (band, offset, n as usize),
                            &mut output,
                        )?;
                    }
                    offset += n as usize;
                }
            }
        }
        candidate.update_history(prefix, &input.gains, short);
        *self = candidate;
        Ok(output)
    }

    fn analyze(
        &mut self,
        prefix: &FullBandPrefix,
        input: &EnergyScaledSpectrum,
    ) -> Result<Blocks, FullBandError> {
        let mut blocks = Blocks {
            empty: [[[false; 8]; 22]; 2],
            band_has_holes: [false; 22],
            maximum_square: [[0.; 8]; 2],
        };
        for channel in 0..self.channels as usize {
            let mut offset = 0;
            for (band, &n) in BAND_SIZES
                .iter()
                .enumerate()
                .take(prefix.effective_bands.into())
            {
                let mut minimum = UNBOUNDED;
                for block in 0..8 {
                    let mut square = 0.0_f32;
                    for bin in 0..n as usize / 8 {
                        let value = input.vectors[channel][offset + block + bin * 8];
                        square += value * value;
                    }
                    if !square.is_finite() {
                        return Err(FullBandError::Invalid("temporal block energy overflow"));
                    }
                    blocks.empty[channel][band][block] = square == 0.;
                    blocks.band_has_holes[band] |= square == 0.;
                    square *= 8.0;
                    if !square.is_finite() {
                        return Err(FullBandError::Invalid(
                            "temporal scaled block energy overflow",
                        ));
                    }
                    blocks.maximum_square[channel][block] =
                        blocks.maximum_square[channel][block].max(square);
                    if square > EPSILON {
                        minimum = minimum.min(square);
                    }
                }
                self.history.minimum_square[channel][band] =
                    self.history.minimum_square[channel][band].min(minimum);
                offset += n as usize;
            }
        }
        Ok(blocks)
    }

    fn update_history(&mut self, prefix: &FullBandPrefix, gains: &[[f32; 22]; 2], short: bool) {
        for (channel, row) in gains.iter().enumerate().take(self.channels.into()) {
            for (band, &gain) in row.iter().enumerate() {
                if short {
                    self.history.recent[channel][band] =
                        self.history.recent[channel][band].min(gain);
                } else {
                    self.history.older[channel][band] = self.history.recent[channel][band];
                    self.history.recent[channel][band] = gain;
                }
                if band >= prefix.effective_bands as usize {
                    self.history.recent[channel][band] = 0.;
                    self.history.older[channel][band] = 0.;
                }
            }
        }
    }

    fn validate(
        &self,
        prefix: &FullBandPrefix,
        allocation: &AllocationFrame,
        spectral: &SpectralFrame,
        input: &EnergyScaledSpectrum,
    ) -> Result<(), FullBandError> {
        prefix.validate()?;
        if prefix.channels != self.channels
            || !matches!(prefix.effective_bands, 17 | 19 | 21 | 22)
            || (prefix.channels == 1
                && matches!(
                    prefix.coding_mode,
                    CodingMode::LeftOnly | CodingMode::RightOnly
                ))
        {
            return Err(FullBandError::Invalid("temporal frame configuration"));
        }
        if !crate::all_finite(input.vectors.as_flattened())
            || input
                .gains
                .iter()
                .flatten()
                .any(|v| !v.is_finite() || *v < 0.)
        {
            return Err(FullBandError::Invalid(
                "temporal nonfinite input or negative norm",
            ));
        }
        for (channel, gains) in input.gains.iter().enumerate() {
            let inactive = channel >= self.channels as usize
                || prefix.coding_mode == CodingMode::Silent
                || (prefix.coding_mode == CodingMode::LeftOnly && channel == 1)
                || (prefix.coding_mode == CodingMode::RightOnly && channel == 0);
            let mut offset = 0;
            for (band, &length) in BAND_SIZES.iter().enumerate() {
                let end = offset + length as usize;
                if (inactive || band >= prefix.effective_bands as usize) && gains[band] != 0. {
                    return Err(FullBandError::Invalid("temporal inactive band norm"));
                }
                if gains[band] == 0. && input.vectors[channel][offset..end].iter().any(|&x| x != 0.)
                {
                    return Err(FullBandError::Invalid(
                        "temporal zero-norm band has coefficients",
                    ));
                }
                offset = end;
            }
        }
        for band in 0..prefix.effective_bands as usize {
            let stereo = allocation.stereo[band];
            if !(-32767..=32767).contains(&spectral.stereo_beta_q11[band])
                || (prefix.channels == 1 && stereo != 0)
                || (prefix.channels == 2 && stereo > 3)
            {
                return Err(FullBandError::Invalid("temporal band parameters"));
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests;
