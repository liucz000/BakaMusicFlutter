//! The independent half-rate converter used by QQ HPX's 96 kHz multichannel path.
//!
//! Coefficients belong to the caller. This is a component, not the stereo
//! multirate split/reconstruction path or a complete 96 kHz headphone renderer.
//! Channel order is preserved. Feed silence explicitly for the desired IIR tail;
//! there is no extra block buffering. Clone/reset include every filter history.
use super::{Error, bounded};

pub mod multirate;

#[cfg(test)]
mod tests;

pub const PROFILE_BYTES: usize = 40;
pub const MAX_CHANNELS: usize = 12;
pub const MAX_HIGH_RATE_FRAMES: usize = 512;

/// Two third-order all-pass branches, each represented by three stable poles.
#[derive(Clone, Debug)]
pub struct ResampleProfile {
    coefficients: [[f32; 3]; 2],
}
impl ResampleProfile {
    pub fn new(coefficients: [[f32; 3]; 2]) -> Result<Self, Error> {
        if coefficients
            .iter()
            .flatten()
            .any(|v| !v.is_finite() || v.abs() > 0.9999)
        {
            return Err(Error::Profile);
        }
        Ok(Self { coefficients })
    }

    /// BHPXRS01, u32le high/low rates (96000/48000), six branch-major f32le poles.
    /// This bounded profile describes both directions, with no private defaults.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        if bytes.len() != PROFILE_BYTES || &bytes[..8] != b"BHPXRS01" {
            return Err(Error::Profile);
        }
        let word = |i| u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap());
        if word(8) != 96000 || word(12) != 48000 {
            return Err(Error::Profile);
        }
        Self::new(std::array::from_fn(|branch| {
            std::array::from_fn(|pole| f32::from_bits(word(16 + (branch * 3 + pole) * 4)))
        }))
    }
}

#[derive(Clone, Debug, Default)]
struct Allpass {
    history: [f32; 4],
}
impl Allpass {
    fn step(&mut self, x: f32, k: [f32; 3]) -> f32 {
        // Preserve the original SIMD multiply/add/subtract order. No FMA.
        let [a, b, c, d] = self.history;
        let p = k[0] * (x - b);
        let q = a + p;
        let t = k[1] * q;
        let r = c + t;
        let u = k[2] * r;
        let y = d + u;
        self.history = [(x - t) - b, p, q - u, r];
        y
    }
}

fn filters(channels: usize) -> Result<Vec<[Allpass; 2]>, Error> {
    if !(2..=MAX_CHANNELS).contains(&channels) {
        return Err(Error::Profile);
    }
    Ok(vec![Default::default(); channels])
}

fn validate(input: &[f32], channels: usize, max: usize, even: bool) -> Result<usize, Error> {
    if input.is_empty() || !input.len().is_multiple_of(channels) || !bounded(input) {
        return Err(Error::Samples);
    }
    let frames = input.len() / channels;
    if frames > max || (even && !frames.is_multiple_of(2)) {
        return Err(Error::Samples);
    }
    Ok(frames)
}

/// 96 → 48 kHz. Accepts 2..=512 even interleaved frames and writes half as many.
/// Input/output/history are checked before mutation; processing allocates nothing.
#[derive(Clone, Debug)]
pub struct Downsampler {
    profile: ResampleProfile,
    filters: Vec<[Allpass; 2]>,
    odd: Vec<f32>,
}
impl Downsampler {
    pub fn new(profile: ResampleProfile, channels: usize) -> Result<Self, Error> {
        Ok(Self {
            profile,
            filters: filters(channels)?,
            odd: vec![0.; channels],
        })
    }
    pub fn channels(&self) -> usize {
        self.filters.len()
    }
    pub fn reset(&mut self) {
        self.filters.fill(Default::default());
        self.odd.fill(0.);
    }
    pub fn process_into(&mut self, input: &[f32], output: &mut [f32]) -> Result<usize, Error> {
        let channels = self.channels();
        let frames = validate(input, channels, MAX_HIGH_RATE_FRAMES, true)?;
        if output.len() < frames / 2 * channels {
            return Err(Error::Buffer);
        }
        self.process_validated(input, output);
        Ok(frames / 2)
    }
    pub(in crate::hpx) fn process_validated(&mut self, input: &[f32], output: &mut [f32]) {
        let channels = self.channels();
        let frames = input.len() / channels;
        for i in 0..frames / 2 {
            for c in 0..channels {
                let even = input[(i * 2) * channels + c] * 0.25;
                let odd = self.odd[c];
                self.odd[c] = input[(i * 2 + 1) * channels + c] * 0.25;
                let a = self.filters[c][0].step(even, self.profile.coefficients[0]);
                let b = self.filters[c][1].step(odd, self.profile.coefficients[1]);
                output[i * channels + c] = a + b;
            }
        }
    }
}

/// 48 → 96 kHz. Accepts 1..=256 interleaved frames and writes twice as many.
/// Preserves the original 0.5 pre-gain, 4.0 post-gain and ±1 output clamp.
#[derive(Clone, Debug)]
pub struct Upsampler {
    profile: ResampleProfile,
    filters: Vec<[Allpass; 2]>,
}
impl Upsampler {
    pub fn new(profile: ResampleProfile, channels: usize) -> Result<Self, Error> {
        Ok(Self {
            profile,
            filters: filters(channels)?,
        })
    }
    pub fn channels(&self) -> usize {
        self.filters.len()
    }
    pub fn reset(&mut self) {
        self.filters.fill(Default::default());
    }
    pub fn process_into(&mut self, input: &[f32], output: &mut [f32]) -> Result<usize, Error> {
        let channels = self.channels();
        let frames = validate(input, channels, MAX_HIGH_RATE_FRAMES / 2, false)?;
        if output.len() < frames * 2 * channels {
            return Err(Error::Buffer);
        }
        self.process_validated(input, output);
        Ok(frames * 2)
    }
    pub(in crate::hpx) fn process_validated(&mut self, input: &[f32], output: &mut [f32]) {
        let channels = self.channels();
        let frames = input.len() / channels;
        for i in 0..frames {
            for c in 0..channels {
                let x = input[i * channels + c] * 0.5;
                let a = self.filters[c][0].step(x, self.profile.coefficients[0]);
                let b = self.filters[c][1].step(x, self.profile.coefficients[1]);
                output[(i * 2) * channels + c] = (a * 4.).clamp(-1., 1.);
                output[(i * 2 + 1) * channels + c] = (b * 4.).clamp(-1., 1.);
            }
        }
    }
}
