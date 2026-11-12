//! ACE mono/stereo preparation through the reconditioning field.
//! This parses a prefix, not a complete spectral payload or PCM frame.

use crate::bits::Bits;
use crate::{AceFrameInfo, AceStream, AceStreamKind};
use std::fmt;

pub const ACE_BANDS: usize = 22;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FullBandError {
    NeedMoreData { minimum_bytes: usize },
    NeedRandomAccess,
    Invalid(&'static str),
    Unsupported(&'static str),
}
impl From<usize> for FullBandError {
    fn from(minimum_bytes: usize) -> Self {
        Self::NeedMoreData { minimum_bytes }
    }
}
impl fmt::Display for FullBandError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "ACE full-band {self:?}")
    }
}
impl std::error::Error for FullBandError {}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CodingMode {
    Full,
    Silent,
    LeftOnly,
    RightOnly,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct LongTermParameters {
    /// Zero disables LTS; enabled lags are 3..=1022.
    pub lag: u16,
    /// Index into the 29-entry synthesis filter codebook.
    pub filter_index: u8,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FullBandPrefix {
    pub is_sync: bool,
    pub coding_mode: CodingMode,
    pub channels: u8,
    pub effective_bands: u8,
    pub first_effective_channel: u8,
    pub effective_channels: u8,
    pub long_term: LongTermParameters,
    pub high_resolution: bool,
    pub short_mdct: bool,
    pub spectral_hole_fill: bool,
    pub temporal_hole_fill: bool,
    pub lognorm_boost: u8,
    pub coarse_residuals: [[i32; ACE_BANDS]; 2],
    /// Signed change from the base log2 block count (0 long / 3 short).
    pub tf_changes: [i8; ACE_BANDS],
    pub reconditioning: u8,
    /// The next field starts at this bit position; remaining payload is unparsed.
    pub prefix_bits: usize,
}

impl FullBandPrefix {
    pub(crate) fn validate(&self) -> Result<(), FullBandError> {
        let (expected_first, expected_count) = match (self.channels, self.coding_mode) {
            (2, CodingMode::LeftOnly) => (0, 1),
            (2, CodingMode::RightOnly) => (1, 1),
            _ => (0, self.channels),
        };
        if !(1..=2).contains(&self.channels)
            || self.first_effective_channel != expected_first
            || self.effective_channels != expected_count
            || self.effective_channels == 0
            || u16::from(self.first_effective_channel) + u16::from(self.effective_channels)
                > u16::from(self.channels)
            || self.effective_bands == 0
            || usize::from(self.effective_bands) > ACE_BANDS
            || self
                .coarse_residuals
                .iter()
                .flatten()
                .any(|&v| !(-31..=32).contains(&v))
        {
            return Err(FullBandError::Invalid("primary reconstruction parameters"));
        }
        Ok(())
    }

    /// Reconstruct primary band lognorms in Q10. `previous` must be the previous
    /// frame's FINAL refined lognorms, not the preceding call's primary result.
    /// Inactive and unrepresented channels are cleared.
    pub fn reconstruct_primary(
        &self,
        previous: &[[i32; ACE_BANDS]; 2],
    ) -> Result<[[i32; ACE_BANDS]; 2], FullBandError> {
        use crate::fullband_tables::{B_PREDICTOR_TABLE, F_PREDICTOR_TABLE};
        self.validate()?;
        let mut output = if self.is_sync {
            [[0; ACE_BANDS]; 2]
        } else {
            *previous
        };
        if self.channels == 1 {
            output[1].fill(0);
        }
        if matches!(
            self.coding_mode,
            CodingMode::LeftOnly | CodingMode::RightOnly
        ) && self.channels == 2
        {
            output[1 - self.first_effective_channel as usize].fill(-32768);
        }
        if self.coding_mode == CodingMode::Silent {
            return Ok(output);
        }
        let coefficients = usize::from(self.is_sync);
        for channel in
            self.first_effective_channel..self.first_effective_channel + self.effective_channels
        {
            let mut accumulated_band = 0_i32;
            let mut last_residual = 0_i32;
            for band in 0..self.effective_bands as usize {
                let old = output[channel as usize][band].max(-16384);
                // The Q10 recurrence narrows the previous residual and frame
                // value to signed 16 bits, confirmed in the ARM64 instructions.
                accumulated_band += (i32::from(B_PREDICTOR_TABLE[coefficients][band])
                    * i32::from(last_residual as i16))
                    >> 10;
                last_residual = self.coarse_residuals[channel as usize][band] * 1024;
                output[channel as usize][band] = accumulated_band
                    + last_residual
                    + ((i32::from(F_PREDICTOR_TABLE[coefficients][band]) * i32::from(old as i16))
                        >> 10);
            }
        }
        Ok(output)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Configuration {
    kind: AceStreamKind,
    rate: u32,
    bandwidth: u8,
    streamset: u32,
}

/// One prefix parser per substream. Only LTS parameters inherit here; complete
/// lognorm history must come from the future decoder's final refinement stage.
/// Prefix success does not validate the rest of a payload. The owning decoder
/// must reset/roll back this parser if any later stage rejects the frame.
#[derive(Debug, Clone, Default)]
pub struct FullBandPrefixParser {
    previous: Option<(Configuration, LongTermParameters)>,
}
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(Configuration {
    kind,
    rate,
    bandwidth,
    streamset
});
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(FullBandPrefixParser { previous });
impl FullBandPrefixParser {
    pub fn new() -> Self {
        Self::default()
    }
    pub fn reset(&mut self) {
        self.previous = None;
    }
    /// Parse a COMPLETE substream slice from [`crate::AceFrameParser`]. Its total
    /// byte length controls the presence of the high-resolution flag. Arbitrary
    /// network fragments must first be assembled by the outer frame parser.
    pub fn parse(
        &mut self,
        stream: AceStream<'_>,
        frame: AceFrameInfo,
    ) -> Result<FullBandPrefix, FullBandError> {
        let result = parse(stream, frame, self.previous);
        match result {
            Ok((prefix, config)) => {
                self.previous = Some((config, prefix.long_term));
                Ok(prefix)
            }
            Err(error) => {
                if !matches!(error, FullBandError::NeedMoreData { .. }) {
                    self.reset();
                }
                Err(error)
            }
        }
    }
}

fn parse(
    stream: AceStream<'_>,
    frame: AceFrameInfo,
    previous: Option<(Configuration, LongTermParameters)>,
) -> Result<(FullBandPrefix, Configuration), FullBandError> {
    if stream.kind == AceStreamKind::Lfe {
        return Err(FullBandError::Unsupported("LFE payload"));
    }
    if frame.samples_per_frame != 1024 || frame.sample_rate_hz != 48000 {
        return Err(FullBandError::Unsupported("frame duration or sample rate"));
    }
    if stream.payload.len() > 65535 {
        return Err(FullBandError::Invalid("payload size"));
    }
    let bandwidth = stream
        .bandwidth_mode
        .filter(|&v| v <= 3)
        .ok_or(FullBandError::Invalid("bandwidth mode"))?;
    let config = Configuration {
        kind: stream.kind,
        rate: frame.sample_rate_hz,
        bandwidth,
        streamset: frame.streamset_id,
    };
    if !frame.is_sync && !previous.is_some_and(|(p, _)| p == config) {
        return Err(FullBandError::NeedRandomAccess);
    }
    let prior = previous
        .filter(|(p, _)| *p == config && !frame.is_sync)
        .map(|(_, lts)| lts)
        .unwrap_or_default();
    let mut bits = Bits::new(stream.payload, 0);
    let coding = unary(&mut bits, 4)?;
    let channels = stream.channels();
    let first = if channels == 2 && coding == 3 { 1 } else { 0 };
    let effective_channels = if channels == 2 && coding >= 2 {
        1
    } else {
        channels
    };
    let bands = [17, 19, 21, 22][bandwidth as usize];
    let mut result = FullBandPrefix {
        is_sync: frame.is_sync,
        coding_mode: [
            CodingMode::Full,
            CodingMode::Silent,
            CodingMode::LeftOnly,
            CodingMode::RightOnly,
        ][coding as usize],
        channels,
        effective_bands: bands,
        first_effective_channel: first,
        effective_channels,
        long_term: LongTermParameters::default(),
        high_resolution: false,
        short_mdct: false,
        spectral_hole_fill: false,
        temporal_hole_fill: false,
        lognorm_boost: 0,
        coarse_residuals: [[0; ACE_BANDS]; 2],
        tf_changes: [0; ACE_BANDS],
        reconditioning: 0,
        prefix_bits: 0,
    };
    if coding == 1 {
        // Silence clears LTS history and bypasses all later fields.
        for channel in &mut result.coarse_residuals[..channels as usize] {
            channel[..bands as usize].fill(-1);
        }
    } else {
        if bits.read(1)? != 0 {
            let (lag, filter) = if prior.lag != 0 {
                let delta = negative_map(limited(&mut bits, 1020, 4, 127)?);
                let lag = (i32::from(prior.lag) - 3 + delta).rem_euclid(1020) + 3;
                // In the measured stream syntax, one reuses the filter index.
                let filter = if bits.read(1)? != 0 {
                    u32::from(prior.filter_index)
                } else {
                    uniform(&mut bits, 29)?
                };
                (lag as u32, filter)
            } else {
                (uniform(&mut bits, 1020)? + 3, uniform(&mut bits, 29)?)
            };
            result.long_term = LongTermParameters {
                lag: lag as u16,
                filter_index: filter as u8,
            };
        }
        if stream.payload.len() >= 170 * usize::from(effective_channels) {
            result.high_resolution = bits.read(1)? != 0;
        }
        result.short_mdct = bits.read(1)? != 0;
        result.spectral_hole_fill = bits.read(1)? != 0;
        if result.short_mdct {
            result.temporal_hole_fill = bits.read(1)? != 0;
        }
        result.lognorm_boost = unary(&mut bits, 7)? as u8;
        for band in 0..bands as usize {
            // All higher bands use {64,0,15}.
            let base_k = match (frame.is_sync, result.short_mdct, band) {
                (true, true, 0) => 3,
                (true, false, 0) => 2,
                (false, _, 0) | (true, false, 1) => 1,
                _ => 0,
            };
            let limit = if base_k == 0 { 15 } else { 31 };
            for channel in first..first + effective_channels {
                let value = limited(&mut bits, 64, base_k + result.lognorm_boost, limit)?;
                result.coarse_residuals[channel as usize][band] = positive_map(value);
            }
        }
        result.tf_changes = time_frequency(&mut bits, bands as usize, result.short_mdct)?;
        result.reconditioning = bits.read(2)? as u8;
    }
    result.prefix_bits = bits.position;
    Ok((result, config))
}

fn time_frequency(
    bits: &mut Bits<'_>,
    bands: usize,
    short: bool,
) -> Result<[i8; ACE_BANDS], FullBandError> {
    let mut changes = [0_i8; ACE_BANDS];
    if bits.read(1)? == 0 {
        return Ok(changes);
    }
    let pair = [2, 3, 0, 1][unary(bits, 4)? as usize];
    let differential = pair & 2 != 0;
    let length = uniform(bits, bands as u32)? as usize + 1;
    for (band, change) in changes[..length].iter_mut().enumerate() {
        let alphabet = if band < 8 { 4 } else { 5 };
        let value = if pair & 1 == 0 {
            unary(bits, alphabet)?
        } else {
            uniform(bits, alphabet)?
        };
        *change = if differential {
            positive_map(value) as i8
        } else if !short {
            value as i8
        } else if band < 8 {
            [0, -1, -2, -3][value as usize]
        } else {
            [0, 1, -1, -2, -3][value as usize]
        };
    }
    if differential {
        let low = if short { -3_i8 } else { 0 };
        let mut previous = 0;
        for (band, change) in changes[..bands].iter_mut().enumerate() {
            let alphabet = if band < 8 { 4 } else { 5 };
            *change = (previous + *change - low).rem_euclid(alphabet) + low;
            previous = *change;
        }
    }
    Ok(changes)
}

pub(crate) fn uniform(bits: &mut Bits<'_>, alphabet: u32) -> Result<u32, FullBandError> {
    if alphabet <= 1 {
        return Ok(0);
    }
    let width = (32 - (alphabet - 1).leading_zeros()) as u8;
    // Spectral pyramid alphabets can need all 32 bits.
    let gap = ((1_u64 << width) - u64::from(alphabet)) as u32;
    let prefix = bits.read(width - 1)?;
    Ok(if prefix < gap {
        prefix
    } else {
        (prefix << 1) + bits.read(1)? - gap
    })
}
pub(crate) fn unary(bits: &mut Bits<'_>, alphabet: u32) -> Result<u32, FullBandError> {
    let mut value = 0;
    while value + 1 < alphabet && bits.read(1)? == 0 {
        value += 1;
    }
    Ok(value)
}
pub(crate) fn golomb(bits: &mut Bits<'_>, alphabet: u32, k: u8) -> Result<u32, FullBandError> {
    if alphabet <= 1 {
        return Ok(0);
    }
    if u32::from(k) >= (alphabet - 1).ilog2() {
        return uniform(bits, alphabet);
    }
    let low = bits.read(k)?;
    let high = unary(bits, ((alphabet - 1) >> k) + 1)?;
    let value = (high << k) | low;
    if value >= alphabet {
        return Err(FullBandError::Invalid("Golomb symbol"));
    }
    Ok(value)
}
pub(crate) fn limited(
    bits: &mut Bits<'_>,
    alphabet: u32,
    k: u8,
    limit: u32,
) -> Result<u32, FullBandError> {
    let limit = limit.max(1 << k).min(alphabet - 1);
    let value = golomb(bits, limit + 1, k)?;
    Ok(if value == limit {
        value + uniform(bits, alphabet - limit)?
    } else {
        value
    })
}
fn positive_map(value: u32) -> i32 {
    if value & 1 != 0 {
        (value as i32 + 1) / 2
    } else {
        -(value as i32 / 2)
    }
}
pub(crate) fn negative_map(value: u32) -> i32 {
    -positive_map(value)
}

#[cfg(test)]
mod tests;
