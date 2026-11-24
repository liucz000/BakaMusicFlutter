//! HPX room, headphone correction, EQ and single-band dynamics in pure Rust.
//! Full QQ preset coverage and application playback remain separate milestones.
//!
//! Caller-supplied stereo impulse responses are in [`OutputLayout::speakers`]
//! order, including an explicit LFE response. No SDK/model data is embedded.
use crate::OutputLayout;
use convolution::Convolution;

pub mod aeq;
mod convolution;
pub mod device;
mod fft;
pub mod geq;
pub mod headphone;
pub mod ildetect;
pub mod limiter;
pub mod loudness;
pub mod mbhl;
pub mod package;
pub mod resample;
pub mod reverb;
pub mod room;
pub mod session;
#[cfg(test)]
mod tests;
pub mod upmix;

pub const BLOCK_FRAMES: usize = 256;
pub const MAX_IR_FRAMES: usize = 8192;
pub const MAX_INPUT_FRAMES: usize = 1024;
pub const MAX_PROFILE_BYTES: usize = 20 + 10 * 2 * MAX_IR_FRAMES * 4;
const FFT_SIZE: usize = BLOCK_FRAMES * 2;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    Profile,
    Samples,
    Buffer,
    Finished,
}
impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "HPX error: {self:?}")
    }
}
impl std::error::Error for Error {}

/// Finite 48 kHz filters, channel-major then ear-major then time.
#[derive(Debug, Clone)]
pub struct BrirProfile {
    layout: OutputLayout,
    taps: usize,
    coefficients: Vec<f32>,
}
impl BrirProfile {
    pub fn new(layout: OutputLayout, taps: usize, coefficients: &[f32]) -> Result<Self, Error> {
        if !(1..=MAX_IR_FRAMES).contains(&taps)
            || coefficients.len() != layout.channels() * 2 * taps
            || !bounded(coefficients)
        {
            return Err(Error::Profile);
        }
        Ok(Self {
            layout,
            taps,
            coefficients: coefficients.to_vec(),
        })
    }

    /// BHPXIR01, u32le channel count / tap count / sample rate, then f32le IRs.
    /// Exact file length is required. This format contains only the BRIR stage.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        if bytes.len() < 20 || bytes.len() > MAX_PROFILE_BYTES || &bytes[..8] != b"BHPXIR01" {
            return Err(Error::Profile);
        }
        let word = |offset| u32::from_le_bytes(bytes[offset..offset + 4].try_into().unwrap());
        let layout = match word(8) {
            2 => OutputLayout::Stereo,
            6 => OutputLayout::Surround51,
            8 => OutputLayout::Surround71,
            10 => OutputLayout::Surround514,
            _ => return Err(Error::Profile),
        };
        let taps = word(12) as usize;
        if !(1..=MAX_IR_FRAMES).contains(&taps)
            || word(16) != 48000
            || bytes.len() != 20 + layout.channels() * 2 * taps * 4
        {
            return Err(Error::Profile);
        }
        let coefficients: Vec<_> = bytes[20..]
            .as_chunks::<4>()
            .0
            .iter()
            .map(|b| f32::from_le_bytes(*b))
            .collect();
        // Shape and rate were checked above. Retain the parsed allocation rather
        // than copying it through the public borrowed-slice constructor.
        if !bounded(&coefficients) {
            return Err(Error::Profile);
        }
        Ok(Self {
            layout,
            taps,
            coefficients,
        })
    }
    pub fn input_layout(&self) -> OutputLayout {
        self.layout
    }
    pub fn impulse_frames(&self) -> usize {
        self.taps
    }
}

/// Bounded uniform partition convolution with 256 frames of buffering latency.
///
/// `process_into` accepts arbitrary whole-frame chunks of 1..=1024 frames.
/// All inputs are checked before output/history changes. Processing, draining
/// and reset allocate nothing. Clone captures history and shares immutable IRs;
/// the caller must checkpoint it with the decoder and source position for seek.
/// No gain, limiter, room reverb, Focus or headphone correction is applied.
#[derive(Debug, Clone)]
pub struct BrirConvolver {
    layout: OutputLayout,
    taps: usize,
    convolution: Convolution,
    input: Vec<f32>,
    pending: [[f32; BLOCK_FRAMES]; 2],
    position: usize,
    has_input: bool,
    remaining: Option<usize>,
}

impl BrirConvolver {
    pub fn new(profile: BrirProfile) -> Self {
        Self {
            convolution: Convolution::new(
                profile.layout.channels(),
                profile.taps,
                &profile.coefficients,
            ),
            layout: profile.layout,
            taps: profile.taps,
            input: vec![0.; profile.layout.channels() * BLOCK_FRAMES],
            pending: [[0.; BLOCK_FRAMES]; 2],
            position: 0,
            has_input: false,
            remaining: None,
        }
    }
    pub fn input_layout(&self) -> OutputLayout {
        self.layout
    }
    pub fn latency_frames(&self) -> usize {
        BLOCK_FRAMES
    }
    pub fn impulse_frames(&self) -> usize {
        self.taps
    }

    pub fn reset(&mut self) {
        self.convolution.reset();
        self.input.fill(0.);
        self.pending.fill([0.; BLOCK_FRAMES]);
        self.position = 0;
        self.has_input = false;
        self.remaining = None;
    }

    /// Interleaved input in native DTS speaker order; interleaved L/R output.
    /// Returns sample frames, and leaves the unused output suffix untouched.
    pub fn process_into(&mut self, input: &[f32], output: &mut [f32]) -> Result<usize, Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        let channels = self.input_layout().channels();
        if input.is_empty()
            || !input.len().is_multiple_of(channels)
            || input.len() / channels > MAX_INPUT_FRAMES
        {
            return Err(Error::Buffer);
        }
        let frames = input.len() / channels;
        if output.len() < frames * 2 {
            return Err(Error::Buffer);
        }
        if !bounded(input) {
            return Err(Error::Samples);
        }
        for (frame, out) in input
            .chunks_exact(channels)
            .zip(output.as_chunks_mut::<2>().0.iter_mut())
        {
            self.advance(Some(frame), out);
        }
        self.has_input = true;
        Ok(frames)
    }

    /// Declare EOF. Repeated calls do not restart the tail; an empty stream has none.
    pub fn finish(&mut self) {
        if self.remaining.is_none() {
            self.remaining = Some(if self.has_input {
                BLOCK_FRAMES + self.taps - 1
            } else {
                0
            });
        }
    }
    /// Emit delayed audio and the complete FIR tail after finish. Returns zero at EOF.
    pub fn drain_into(&mut self, output: &mut [f32]) -> Result<usize, Error> {
        let remaining = self.remaining.ok_or(Error::Finished)?;
        if remaining == 0 {
            return Ok(0);
        }
        if output.len() < 2 || !output.len().is_multiple_of(2) {
            return Err(Error::Buffer);
        }
        let frames = remaining.min(output.len() / 2).min(MAX_INPUT_FRAMES);
        for out in output[..frames * 2].as_chunks_mut::<2>().0.iter_mut() {
            self.advance(None, out);
        }
        self.remaining = Some(remaining - frames);
        Ok(frames)
    }

    fn advance(&mut self, input: Option<&[f32]>, output: &mut [f32]) {
        for c in 0..self.input_layout().channels() {
            self.input[c * BLOCK_FRAMES + self.position] = input.map_or(0., |f| f[c]);
        }
        output[0] = self.pending[0][self.position];
        output[1] = self.pending[1][self.position];
        self.position += 1;
        if self.position == BLOCK_FRAMES {
            self.convolution.render(&self.input, &mut self.pending);
            self.position = 0;
        }
    }
}

fn bounded(values: &[f32]) -> bool {
    values.iter().all(|v| v.is_finite() && v.abs() <= 16.)
}
