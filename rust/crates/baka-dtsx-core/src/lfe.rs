//! One ACE LFE channel, 1024 output samples per access unit.
//! This primitive is not a complete DTS:X decoder or final speaker mapping.
//! The caller supplies the per-frame noise seed and owns sync/session routing.

use crate::bits::Bits;
use crate::lfe_tables::{FIR_HALF, LAR_Q16};
use std::fmt;

pub const LFE_SAMPLES: usize = 1024;
const DECIMATED: usize = 16;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LfeError {
    NeedMoreData { minimum_bytes: usize },
    Invalid(&'static str),
}
impl From<usize> for LfeError {
    fn from(minimum_bytes: usize) -> Self {
        Self::NeedMoreData { minimum_bytes }
    }
}
impl fmt::Display for LfeError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NeedMoreData { minimum_bytes } => write!(f, "LFE needs {minimum_bytes} bytes"),
            Self::Invalid(field) => write!(f, "invalid LFE {field}"),
        }
    }
}
impl std::error::Error for LfeError {}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LfeMode {
    Absolute,
    Predictive,
    Reduced,
    Synthetic,
}

#[derive(Debug, Clone, PartialEq)]
pub struct LfeFrame {
    pub mode: LfeMode,
    /// Base resolution before savings/reduced-mode adjustment.
    pub resolution: u8,
    pub savings: u8,
    pub dbnorm: u8,
    pub predictor_indices: [i16; 2],
    pub quantized: [i32; DECIMATED],
    pub encoded_bits: usize,
    /// Internal 1/64-rate reconstruction, before interpolation/mapping/mixing.
    pub decimated: [f32; DECIMATED],
}

/// Reusable scalar LFE state. No allocation, I/O, or global PRNG state.
/// Decode errors leave state and output unchanged. The owning full decoder
/// must invalidate its session on corrupt input and reset before resuming.
#[derive(Debug, Clone, Default)]
pub struct LfeDecoder {
    history: [f32; 23],
}
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(LfeDecoder { history });
impl LfeDecoder {
    pub fn new() -> Self {
        Self::default()
    }
    pub fn reset(&mut self) {
        self.history.fill(0.0);
    }

    /// Decode exactly one mono LFE payload, from an already validated ACE frame.
    /// `noise_seed` is supplied by the full frame decoder, not a song constant.
    /// [`crate::AceNoiseSequence`] supplies stable streamset seeds, including LFE.
    pub fn decode_into(
        &mut self,
        payload: &[u8],
        noise_seed: u32,
        output: &mut [f32; LFE_SAMPLES],
    ) -> Result<LfeFrame, LfeError> {
        let mut frame = parse(payload)?;
        let effective = match frame.mode {
            LfeMode::Predictive => frame.resolution - frame.savings,
            LfeMode::Reduced => frame.resolution - 4,
            _ => frame.resolution,
        };
        let energy = dbnorm_linear(frame.dbnorm);
        let step = 4.48_f32 / (energy * ((1_u32 << (effective - 1)) as f32));
        let reflection = frame.predictor_indices.map(reflection_coefficient);
        // Lattice-to-direct conversion multiplies the two reflection terms.
        let first = reflection[0] * (1.0 + reflection[1]);
        let amplitude = if frame.dbnorm == 63 {
            0.0
        } else {
            1.73 / energy
        };
        let mut seed = noise_seed;
        let mut window = [0.0; 39];
        window[..23].copy_from_slice(&self.history);
        for i in 0..DECIMATED {
            let value = match frame.mode {
                LfeMode::Predictive => {
                    let predicted = -(first * window[22 + i]) - reflection[1] * window[21 + i];
                    predicted + step * frame.quantized[i] as f32
                }
                LfeMode::Absolute | LfeMode::Reduced => step * frame.quantized[i] as f32,
                LfeMode::Synthetic => amplitude * noise(&mut seed),
            };
            if !value.is_finite() {
                return Err(LfeError::Invalid("non-finite reconstruction"));
            }
            window[23 + i] = value;
            frame.decimated[i] = value;
        }
        let mut pcm = [0.0; LFE_SAMPLES];
        for sample in 0..DECIMATED {
            for phase in 0..64 {
                let mut value = 0.0;
                for tap in 0..16 {
                    let index = phase + 64 * tap;
                    let coefficient = interpolation_coefficient(index);
                    value += coefficient * window[sample + 15 - tap];
                }
                if !value.is_finite() {
                    return Err(LfeError::Invalid("non-finite interpolation"));
                }
                pcm[sample * 64 + phase] = value;
            }
        }
        self.history.copy_from_slice(&window[16..39]);
        *output = pcm;
        Ok(frame)
    }
}

/// The six published decimal coefficients with different binary rounding in
/// the QQ reference. Keep the generated ETSI table unchanged and apply the
/// observed 1/2-ULP corrections symmetrically at the interpolation boundary.
/// This matters before Q23 quantization and downstream headphone EQ.
fn interpolation_coefficient(index: usize) -> f32 {
    let half = if index < 512 { index } else { 1023 - index };
    let bits = FIR_HALF[half].to_bits();
    f32::from_bits(match half {
        2 | 396 => bits + 1,
        3 | 6 | 400 => bits - 1,
        205 => bits - 2,
        _ => bits,
    })
}

fn parse(payload: &[u8]) -> Result<LfeFrame, LfeError> {
    if payload.len() > 65535 {
        return Err(LfeError::Invalid("payload size"));
    }
    let mut bits = Bits::new(payload, 0);
    let resolution = [8, 10, 12][uniform(&mut bits, 3)? as usize];
    let code = bits.read(2)? as u8;
    let savings = if code == 0 { 0 } else { code + 1 };
    let dbnorm = bits.read(6)? as u8;
    let mode = match (savings, dbnorm) {
        (1.., _) => LfeMode::Predictive,
        (0, 0..=45) => LfeMode::Absolute,
        (0, 46..=60) => LfeMode::Reduced,
        _ => LfeMode::Synthetic,
    };
    let mut predictor_indices = [0; 2];
    let effective = match mode {
        LfeMode::Predictive => {
            for index in &mut predictor_indices {
                *index = signed(uniform(&mut bits, 255)?) as i16;
            }
            resolution - savings
        }
        LfeMode::Reduced => resolution - 4,
        _ => resolution,
    };
    let mut quantized = [0; DECIMATED];
    if mode != LfeMode::Synthetic {
        let k = uniform(&mut bits, u32::from(effective))? as u8;
        for value in &mut quantized {
            *value = signed(golomb(&mut bits, effective, k)?);
        }
    }
    if bits.position.div_ceil(8) != payload.len() {
        return Err(LfeError::Invalid("trailing payload bytes"));
    }
    Ok(LfeFrame {
        mode,
        resolution,
        savings,
        dbnorm,
        predictor_indices,
        quantized,
        encoded_bits: bits.position,
        decimated: [0.0; DECIMATED],
    })
}

// Truncated binary, with the short interval first.
fn uniform(bits: &mut Bits<'_>, alphabet: u32) -> Result<u32, LfeError> {
    if alphabet <= 1 {
        return Ok(0);
    }
    let width = (32 - (alphabet - 1).leading_zeros()) as u8;
    let gap = (1_u32 << width) - alphabet;
    let prefix = bits.read(width - 1)?;
    Ok(if prefix < gap {
        prefix
    } else {
        (prefix << 1) + bits.read(1)? - gap
    })
}

// Low binary bits precede a zero-count unary quotient.
// LFE uses a power-of-two alphabet; the maximum quotient has no terminator.
fn golomb(bits: &mut Bits<'_>, resolution: u8, k: u8) -> Result<u32, LfeError> {
    if k >= resolution - 1 {
        return Ok(bits.read(resolution)?);
    }
    let low = bits.read(k)?;
    let maximum = ((1_u32 << resolution) - 1) >> k;
    let mut high = 0;
    while high < maximum && bits.read(1)? == 0 {
        high += 1;
    }
    Ok((high << k) | low)
}

fn signed(value: u32) -> i32 {
    if value & 1 == 0 {
        (value / 2) as i32
    } else {
        -((value + 1) as i32 / 2)
    }
}

fn reflection_coefficient(index: i16) -> f32 {
    let value = f32::from(LAR_Q16[index.unsigned_abs() as usize]) / 65536.0;
    if index < 0 { -value } else { value }
}

fn dbnorm_linear(dbnorm: u8) -> f32 {
    const THIRD: [f32; 3] = [1.0, 1.259_921_1, 1.587_401];
    THIRD[(dbnorm % 3) as usize] * (1_u32 << (dbnorm / 3)) as f32
}

use crate::noise_sequence::waveform_noise as noise;

#[cfg(test)]
#[path = "lfe_tests.rs"]
mod tests;
