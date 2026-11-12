//! Final Q10 band energy restoration, before temporal hole filling.
use super::NormalizedSpectrum;
use crate::allocation_tables::{BAND_SIZES, MEAN_Q10};
use crate::{CodingMode, FullBandError};

/// LR frequency coefficients with final band energies applied. Temporal hole
/// filling, IMDCT, LTS and deemphasis remain pending; this is not PCM.
#[derive(Debug, Clone, PartialEq)]
pub struct EnergyScaledSpectrum {
    pub vectors: [[f32; 1024]; 2],
    /// Linear band norms retained for temporal hole filling. Unrepresented
    /// bands/channels and silent energy slots are zero.
    pub gains: [[f32; 22]; 2],
    pub noise_seed: u32,
}

impl NormalizedSpectrum {
    /// Apply FINAL refined, mean-subtracted Q10 lognorms from this frame.
    /// The -32768 sentinel is preserved before mean restoration. Restored
    /// lognorms <= -32 produce exact zero, including inactive bandwidth.
    /// Inputs and caller history remain unchanged, also on failure. No heap
    /// allocation or platform-specific mathematical functions are required.
    pub fn apply_final_energy(
        &self,
        final_lognorms: &[[i32; 22]; 2],
    ) -> Result<EnergyScaledSpectrum, FullBandError> {
        let mut output = EnergyScaledSpectrum {
            vectors: [[0.0; 1024]; 2],
            gains: [[0.0; 22]; 2],
            noise_seed: self.noise_seed,
        };
        if self.coding == CodingMode::Silent {
            return Ok(output);
        }
        for (channel, energy) in final_lognorms.iter().enumerate().take(self.channels.into()) {
            if (self.coding == CodingMode::LeftOnly && channel == 1)
                || (self.coding == CodingMode::RightOnly && channel == 0)
            {
                continue;
            }
            let mut offset = 0;
            for (band, &length) in BAND_SIZES.iter().enumerate().take(self.bands.into()) {
                let end = offset + length as usize;
                let q = energy[band];
                let restored = if q == -32768 {
                    q
                } else {
                    q.checked_add(MEAN_Q10[band])
                        .ok_or(FullBandError::Invalid("final energy mean overflow"))?
                };
                if restored > -32768 {
                    let gain = libm::exp2f(restored as f32 * (1.0 / 1024.0));
                    if !gain.is_finite() {
                        return Err(FullBandError::Invalid("nonfinite final band gain"));
                    }
                    output.gains[channel][band] = gain;
                    for (out, &value) in output.vectors[channel][offset..end]
                        .iter_mut()
                        .zip(&self.vectors[channel][offset..end])
                    {
                        *out = value * gain;
                        if !out.is_finite() {
                            return Err(FullBandError::Invalid("nonfinite scaled coefficient"));
                        }
                    }
                }
                offset = end;
            }
        }
        Ok(output)
    }
}

#[cfg(test)]
mod tests;
