//! Ten-band warped graphic EQ. Model coefficients remain caller-owned.
use super::{Error, bounded};

#[cfg(test)]
pub(crate) mod tests;

pub const BANDS: usize = 10;
pub const FRAMES: usize = 64;
pub const CONTROL_WORDS: usize = 25;
pub const PROFILE_BYTES: usize = 192;
const Q28: f32 = 1. / 268_435_456.;
pub const MIN_BAND_Q28: i32 = 0x02d0_e560;
pub const MAX_BAND_Q28: i32 = 0x5a18_9374;

/// Linear Q28 gains, not dB. Disable and master bypass freeze filter history.
/// Changes are immediate at the next processing boundary, without a ramp.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct GeqControls {
    words: [u32; CONTROL_WORDS],
}
impl GeqControls {
    /// discard, then per ear: enable, input gain, ten band gains.
    pub fn from_words(words: [u32; CONTROL_WORDS]) -> Result<Self, Error> {
        if words[0] > 1
            || (0..2).any(|e| {
                let base = 1 + e * 12;
                words[base] > 1
                    || words[base + 1] > 0x1000_0000
                    || words[base + 2..base + 12]
                        .iter()
                        .any(|&g| !(MIN_BAND_Q28 as u32..=MAX_BAND_Q28 as u32).contains(&g))
            })
        {
            return Err(Error::Profile);
        }
        Ok(Self { words })
    }
    pub fn words(&self) -> &[u32; CONTROL_WORDS] {
        &self.words
    }
}
impl Default for GeqControls {
    fn default() -> Self {
        let mut words = [0x1000_0000; CONTROL_WORDS];
        words[0] = 0;
        words[1] = 0;
        words[13] = 0;
        Self { words }
    }
}

/// Caller-supplied 44.1/48 kHz warp coefficients and bounded gain modifiers.
#[derive(Clone, Debug)]
pub struct GeqProfile {
    sample_rate: u32,
    warp: [f32; BANDS],
    modifiers: [f32; BANDS],
    controls: GeqControls,
}
impl GeqProfile {
    pub fn new(
        warp: [f32; BANDS],
        modifiers: [f32; BANDS],
        controls: GeqControls,
    ) -> Result<Self, Error> {
        Self::with_sample_rate(warp, modifiers, controls, 48000)
    }
    pub fn with_sample_rate(
        warp: [f32; BANDS],
        modifiers: [f32; BANDS],
        controls: GeqControls,
        sample_rate: u32,
    ) -> Result<Self, Error> {
        if !matches!(sample_rate, 44100 | 48000)
            || warp.iter().any(|v| !v.is_finite() || v.abs() >= 1.)
            || modifiers.iter().any(|v| !v.is_finite() || v.abs() > 16.0)
        {
            return Err(Error::Profile);
        }
        Ok(Self {
            sample_rate,
            warp,
            modifiers,
            controls,
        })
    }
    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }
    /// BHPXGE01, u32le rate (44100/48000), ten warps, ten modifiers,
    /// then the 25 little-endian control words. Exact length is required.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        if bytes.len() != PROFILE_BYTES || &bytes[..8] != b"BHPXGE01" {
            return Err(Error::Profile);
        }
        let word = |i| u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap());
        if !matches!(word(8), 44100 | 48000) {
            return Err(Error::Profile);
        }
        Self::with_sample_rate(
            std::array::from_fn(|i| f32::from_bits(word(12 + i * 4))),
            std::array::from_fn(|i| f32::from_bits(word(52 + i * 4))),
            GeqControls::from_words(std::array::from_fn(|i| word(92 + i * 4)))?,
            word(8),
        )
    }
}

/// Exactly 64 interleaved stereo frames. No allocation or buffering latency.
/// Clone captures all 120 history words; reset keeps the selected controls.
#[derive(Clone, Debug)]
pub struct GeqProcessor {
    profile: GeqProfile,
    gains: [[f32; BANDS]; 2],
    history: [[[f32; 6]; BANDS]; 2],
}
impl GeqProcessor {
    pub fn sample_rate(&self) -> u32 {
        self.profile.sample_rate()
    }
    pub fn new(profile: GeqProfile) -> Self {
        let controls = profile.controls;
        let mut p = Self {
            profile,
            gains: [[0.; BANDS]; 2],
            history: [[[0.; 6]; BANDS]; 2],
        };
        p.set_controls(controls);
        p
    }
    pub fn controls(&self) -> GeqControls {
        self.profile.controls
    }
    pub fn set_controls(&mut self, controls: GeqControls) {
        self.profile.controls = controls;
        for (ear, gains) in self.gains.iter_mut().enumerate() {
            for (band, gain) in gains.iter_mut().enumerate() {
                *gain = (controls.words[ear * 12 + band + 3] as i32 as f32 * Q28)
                    * self.profile.modifiers[band];
            }
        }
    }
    pub fn reset(&mut self) {
        self.history = [[[0.; 6]; BANDS]; 2];
    }
    pub fn process_in_place(&mut self, pcm: &mut [f32]) -> Result<usize, Error> {
        if pcm.len() != FRAMES * 2 {
            return Err(Error::Buffer);
        }
        if !bounded(pcm) {
            return Err(Error::Samples);
        }
        self.process_validated(pcm);
        Ok(FRAMES)
    }
    pub(super) fn process_validated(&mut self, pcm: &mut [f32]) {
        debug_assert_eq!(pcm.len(), FRAMES * 2);
        let controls = self.profile.controls.words;
        if controls[0] != 0 {
            return;
        }
        for ear in 0..2 {
            if controls[1 + ear * 12] == 0 {
                continue;
            }
            let input_gain = controls[2 + ear * 12] as f32 * Q28;
            let mut scratch = [0.; FRAMES];
            for frame in pcm.as_chunks_mut::<2>().0.iter_mut() {
                if input_gain != 1. {
                    frame[ear] *= input_gain;
                }
            }
            for band in 0..BANDS {
                let a = self.profile.warp[band];
                let g = self.gains[ear][band];
                let h = &mut self.history[ear][band];
                for (frame, scratch) in pcm.as_chunks_mut::<2>().0.iter_mut().zip(&mut scratch) {
                    let x = frame[ear] * 0.5;
                    let y = h[0] + a * (x - h[1]);
                    let z = h[1] + a * (y - h[2]);
                    // Separate fmul/fadd, including the half before the gain.
                    let t = g * ((z - x) * 0.5);
                    let half = *scratch * 0.5;
                    let u = if band == 0 { t } else { half + t };
                    let v = h[3] + a * (u - h[4]);
                    let w = h[4] + a * (v - h[5]);
                    let result = if band == 0 { w - u } else { (half - t) + w };
                    frame[ear] = if band == BANDS - 1 { result } else { x + z };
                    *scratch = result;
                    *h = [x, y, z, u, v, w];
                }
                // The original compares promoted f32 state with f64 limits.
                for i in [1, 2, 4, 5] {
                    if (h[i] as f64) > -1e-15 && (h[i] as f64) < 1e-15 {
                        h[i] = 0.;
                    }
                }
            }
        }
    }
}
