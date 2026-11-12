use super::*;
use crate::spectral::temporal_tables::{BIT_ATTENUATION, INVERSE_ROOT};

impl TemporalHoleFill {
    pub(super) fn noise_levels(
        &self,
        prefix: &FullBandPrefix,
        allocation: &AllocationFrame,
        input: &EnergyScaledSpectrum,
        blocks: &Blocks,
        band: usize,
    ) -> [[f32; 8]; 2] {
        let mut levels = [[0.; 8]; 2];
        let n = BAND_SIZES[band];
        // The table is selected by the substream's physical channel count,
        // including in one-sided coding, not by effective_channels.
        let reciprocal = 1.0 / (n * i32::from(self.channels)) as f32;
        // Round the attenuation index toward +infinity (e.g. 28.75 -> 29).
        let index = (reciprocal * allocation.spectral_bits[band] as f32 * 10.0).ceil() as usize;
        let attenuation = BIT_ATTENUATION[index.min(99)];
        let inverse_root = INVERSE_ROOT[band];
        let first = prefix.first_effective_channel as usize;
        let end = first + prefix.effective_channels as usize;
        for (channel, row) in levels.iter_mut().enumerate().take(end).skip(first) {
            let gain = input.gains[channel][band];
            let retained =
                self.history.recent[channel][band].min(self.history.older[channel][band]);
            let predicted = retained.min(gain);
            let low_confidence = if self.history.short_frames < 3 {
                UNBOUNDED
            } else {
                self.history.minimum_square[channel][band].sqrt()
            };
            let ceiling = predicted.min(attenuation * gain).min(low_confidence);
            let floor = gain * 0.0001;
            if ceiling < floor {
                continue;
            }
            let offset = offset_index(gain, retained);
            for (block, level) in row.iter_mut().enumerate() {
                // Only empty blocks consume these levels. Their offset norm is
                // sqrt(max energy at this time position across all bands).
                let limit = blocks.maximum_square[channel][block].sqrt().min(ceiling);
                let norm = ceiling * (1.0 - offset) + offset * limit;
                if norm >= floor {
                    *level = norm * inverse_root;
                }
            }
        }
        levels
    }
}

pub(super) fn offset_index(gain: f32, retained: f32) -> f32 {
    // Three-decibel transition. The reciprocal is derived after rounding the
    // threshold to f32, preserving the multiply/add order.
    const THRESHOLD: f32 = 0.70794576;
    const SLOPE: f32 = 3.4240215;
    let denominator = retained + EPSILON;
    if gain > denominator {
        return 0.;
    }
    1.0 - ((gain / denominator - THRESHOLD) * SLOPE).clamp(0.0, 1.0)
}
