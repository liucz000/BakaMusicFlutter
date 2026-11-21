//! Stereo application EQ following the HPX room/device stages.
use super::{
    Error, MAX_INPUT_FRAMES, bounded,
    reverb::{Biquad, BiquadCoefficients, valid_filter},
};

#[cfg(test)]
mod runtime_tests;
#[cfg(test)]
mod tests;

pub const MAX_AEQ_BYTES: usize = 64 + 24 * 20;

/// Per-ear enable and input/filter/output/bypass gains. No coefficients embedded.
#[derive(Clone, Debug)]
pub struct AeqProfile {
    sample_rate: u32,
    filters: [Vec<BiquadCoefficients>; 2],
    enabled: [bool; 2],
    gains: [[f32; 4]; 2],
    bypass: bool,
}
impl AeqProfile {
    pub fn new(
        filters: [Vec<BiquadCoefficients>; 2],
        enabled: [bool; 2],
        gains: [[f32; 4]; 2],
        bypass: bool,
    ) -> Result<Self, Error> {
        Self::with_sample_rate(filters, enabled, gains, bypass, 48000)
    }
    pub fn with_sample_rate(
        filters: [Vec<BiquadCoefficients>; 2],
        enabled: [bool; 2],
        gains: [[f32; 4]; 2],
        bypass: bool,
        sample_rate: u32,
    ) -> Result<Self, Error> {
        if !matches!(sample_rate, 44100 | 48000) {
            return Err(Error::Profile);
        }
        if filters[0].len() != filters[1].len()
            || filters
                .iter()
                .any(|f| f.len() > 12 || f.iter().any(|&c| !valid_filter(c, 16.)))
            || gains
                .iter()
                .flatten()
                .any(|&g| !g.is_finite() || !(0.0..=16.0).contains(&g))
        {
            return Err(Error::Profile);
        }
        Ok(Self {
            sample_rate,
            filters,
            enabled,
            gains,
            bypass,
        })
    }
    /// BHPXEQ01; u32 rate/stages/master/enabledL/enabledR/reserved,
    /// eight f32 gains (input/filter/output/bypass per ear), then L/R biquads.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        if bytes.len() < 64 || bytes.len() > MAX_AEQ_BYTES || &bytes[..8] != b"BHPXEQ01" {
            return Err(Error::Profile);
        }
        let word = |i| u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap());
        let n = word(12) as usize;
        if !matches!(word(8), 44100 | 48000)
            || n > 12
            || bytes.len() != 64 + 40 * n
            || word(16) > 1
            || word(20) > 1
            || word(24) > 1
            || word(28) != 0
        {
            return Err(Error::Profile);
        }
        let gains = std::array::from_fn(|e| {
            std::array::from_fn(|i| f32::from_bits(word(32 + e * 16 + i * 4)))
        });
        let filters = std::array::from_fn(|e| {
            (0..n)
                .map(|i| {
                    std::array::from_fn(|j| f32::from_bits(word(64 + (e * n + i) * 20 + j * 4)))
                })
                .collect()
        });
        Self::with_sample_rate(
            filters,
            [word(20) != 0, word(24) != 0],
            gains,
            word(16) != 0,
            word(8),
        )
    }
    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }
}

#[derive(Clone, Debug)]
pub struct AeqProcessor {
    profile: AeqProfile,
    filters: [[Biquad; 12]; 2],
}
impl AeqProcessor {
    pub fn sample_rate(&self) -> u32 {
        self.profile.sample_rate()
    }
    pub fn new(profile: AeqProfile) -> Self {
        Self {
            filters: std::array::from_fn(|_| std::array::from_fn(|_| Biquad::default())),
            profile,
        }
    }
    /// Replace same-rate coefficients and controls, preserving every filter
    /// history. Removed stages freeze until reused, including on bypass.
    /// Reset clears all slots and retains the currently selected profile.
    pub fn set_profile(&mut self, profile: AeqProfile) -> Result<(), Error> {
        if profile.sample_rate() != self.sample_rate() {
            return Err(Error::Profile);
        }
        self.profile = profile;
        Ok(())
    }
    pub fn reset(&mut self) {
        for f in &mut self.filters {
            f.fill(Biquad::default());
        }
    }
    pub fn process_in_place(&mut self, pcm: &mut [f32]) -> Result<usize, Error> {
        if pcm.is_empty() || !pcm.len().is_multiple_of(2) || pcm.len() > MAX_INPUT_FRAMES * 2 {
            return Err(Error::Buffer);
        }
        if !bounded(pcm) {
            return Err(Error::Samples);
        }
        self.process_validated(pcm);
        Ok(pcm.len() / 2)
    }
    pub(super) fn process_validated(&mut self, pcm: &mut [f32]) {
        if self.profile.bypass {
            return;
        }
        for frame in pcm.as_chunks_mut::<2>().0.iter_mut() {
            for (ear, x) in frame.iter_mut().enumerate() {
                let [input, filter, output, bypass] = self.profile.gains[ear];
                if self.profile.enabled[ear] {
                    *x *= input;
                    for (f, &c) in self.filters[ear].iter_mut().zip(&self.profile.filters[ear]) {
                        *x = f.sample(*x, c);
                    }
                    *x *= filter;
                    *x *= output;
                } else {
                    *x *= bypass;
                }
            }
        }
        let paired = self.profile.enabled.iter().all(|&v| v);
        for (ear, filters) in self.filters.iter_mut().enumerate() {
            if self.profile.enabled[ear] {
                for f in &mut filters[..self.profile.filters[ear].len()] {
                    f.flush(paired);
                }
            }
        }
    }
}
