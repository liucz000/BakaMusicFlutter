//! FTOC full-channel-mix syntax.
//! Audio and metadata remain opaque; a parsed chunk is not decoded audio.

use crate::bits::Bits;
use std::fmt;

mod navigation;
pub use navigation::{
    AudioChunk, EncodedObjectMask, MetadataChunk, NavigationFrame, NavigationParameters,
    NavigationParser, Presentation, StreamVersion,
};

const SYNC: [u8; 4] = [0x40, 0x41, 0x1b, 0xf2];
const NON_SYNC: [u8; 4] = [0x71, 0xc4, 0x42, 0xe8];
const MAX_FRAME_BYTES: usize = 1024 * 1024;

/// Stream timing inherited by non-sync frames. These describe encoded audio,
/// not a downmixed/virtualized PCM output layout or an MP4 timescale.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct StreamParameters {
    pub clock_rate_hz: u32,
    pub frame_duration_ticks: u32,
    pub sample_rate_hz: u32,
    /// Encoded samples per channel, before output conversion or trimming.
    pub samples_per_frame: u32,
    /// Table 4-2: 1=ACE frame. This parser currently accepts only type 1,
    /// the full-channel-mix constraint in Annex F.2.2.
    pub audio_chunk_id: u8,
}

/// One complete frame. Slices borrow the caller's input; no audio is copied.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Frame<'a> {
    pub parameters: StreamParameters,
    /// A transport sync marker, not proof of sample-exact random access.
    pub is_sync: bool,
    /// Optional 36-bit time code on this sync frame, in clock periods.
    /// Non-sync frames return None; container PTS is supplied separately.
    pub timestamp: Option<u64>,
    pub ftoc: &'a [u8],
    pub metadata: &'a [u8],
    pub audio: &'a [u8],
    /// Bytes used by this frame; remaining bytes may contain another frame.
    pub consumed: usize,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Corruption {
    Marker,
    HeaderBounds,
    Crc,
    DurationIndex,
    ClockIndex,
    ChunkId,
    ChunkSize,
    FrameSize,
    PresentationCount,
    ChunkCount,
    ChunkIndex,
    DuplicateChunkIndex,
    UnknownChunkId,
    MetadataCrc,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Unsupported {
    LittleEndianUhd,
    DtsCore,
    DtsHd,
    NonFullChannelMix,
    AudioChunkType(u8),
    StreamVersion { major: u8, minor: u8 },
    PeakBitRateSmoothing,
}

/// Incomplete data preserves parser state. Corrupt/unsupported input invalidates
/// inherited parameters, requiring a new sync frame before non-sync input.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ParseError {
    NeedMoreData { minimum_bytes: usize },
    NeedRandomAccess,
    Corrupt(Corruption),
    Unsupported(Unsupported),
}

impl fmt::Display for ParseError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NeedMoreData { minimum_bytes } => {
                write!(f, "need at least {minimum_bytes} bytes")
            }
            Self::NeedRandomAccess => f.write_str("a valid UHD sync frame is required"),
            Self::Corrupt(reason) => write!(f, "corrupt UHD frame: {reason:?}"),
            Self::Unsupported(reason) => write!(f, "unsupported stream: {reason:?}"),
        }
    }
}

impl std::error::Error for ParseError {}

/// Stateful transport parser for big-endian UHD full-channel-mix streams.
/// No allocation, I/O, or payload decoding. Each session owns a parser.
#[derive(Debug, Clone, Default)]
pub struct FrameParser {
    parameters: Option<StreamParameters>,
}
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(FrameParser { parameters });

impl FrameParser {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn parameters(&self) -> Option<StreamParameters> {
        self.parameters
    }

    pub fn reset(&mut self) {
        self.parameters = None;
    }

    /// Parse the first complete frame. On NeedMoreData, append bytes and retry
    /// the same prefix. On success, advance by `Frame::consumed`. At EOS any
    /// unconsumed incomplete prefix is truncated input, not a successful drain.
    pub fn parse<'a>(&mut self, input: &'a [u8]) -> Result<Frame<'a>, ParseError> {
        let result = parse(input, self.parameters);
        match &result {
            Ok(frame) => self.parameters = Some(frame.parameters),
            Err(ParseError::NeedMoreData { .. }) => {}
            Err(_) => self.reset(),
        }
        result
    }
}

fn marker(input: &[u8]) -> Result<bool, ParseError> {
    let word = input
        .get(..4)
        .ok_or(ParseError::NeedMoreData { minimum_bytes: 4 })?;
    match word {
        x if x == SYNC => Ok(true),
        x if x == NON_SYNC => Ok(false),
        [0xf2, 0x1b, 0x41, 0x40] | [0xe8, 0x42, 0xc4, 0x71] => {
            Err(ParseError::Unsupported(Unsupported::LittleEndianUhd))
        }
        [0x7f, 0xfe, 0x80, 0x01]
        | [0xfe, 0x7f, 0x01, 0x80]
        | [0x1f, 0xff, 0xe8, 0x00]
        | [0xff, 0x1f, 0x00, 0xe8] => Err(ParseError::Unsupported(Unsupported::DtsCore)),
        [0x64, 0x58, 0x20, 0x25] | [0x58, 0x64, 0x25, 0x20] => {
            Err(ParseError::Unsupported(Unsupported::DtsHd))
        }
        _ => Err(ParseError::Corrupt(Corruption::Marker)),
    }
}

fn header<T>(value: Result<T, usize>) -> Result<T, ParseError> {
    value.map_err(|_| ParseError::Corrupt(Corruption::HeaderBounds))
}

fn parse(input: &[u8], previous: Option<StreamParameters>) -> Result<Frame<'_>, ParseError> {
    let is_sync = marker(input)?;
    let mut prefix = Bits::new(input, 32);
    let ftoc_bytes = prefix
        .variable([5, 8, 10, 12])
        .map_err(|minimum_bytes| ParseError::NeedMoreData { minimum_bytes })?
        as usize
        + 1;
    let header_bytes = ftoc_bytes
        .checked_sub(if is_sync { 2 } else { 0 })
        .filter(|&n| n >= prefix.position.div_ceil(8))
        .ok_or(ParseError::Corrupt(Corruption::HeaderBounds))?;
    let ftoc = input.get(..ftoc_bytes).ok_or(ParseError::NeedMoreData {
        minimum_bytes: ftoc_bytes,
    })?;
    let mut bits = Bits::new(&ftoc[..header_bytes], prefix.position);
    let (parameters, timestamp, metadata_bytes) = if is_sync {
        if crc16(&ftoc[..header_bytes])
            != u16::from_be_bytes([ftoc[header_bytes], ftoc[header_bytes + 1]])
        {
            return Err(ParseError::Corrupt(Corruption::Crc));
        }
        if header(bits.read(1))? == 0 {
            return Err(ParseError::Unsupported(Unsupported::NonFullChannelMix));
        }
        let duration_index = header(bits.read(2))? as usize;
        let duration = [512, 480, 384]
            .get(duration_index)
            .ok_or(ParseError::Corrupt(Corruption::DurationIndex))?;
        let frame_duration_ticks = duration * (header(bits.read(3))? + 1);
        let clock_index = header(bits.read(2))? as usize;
        let clock_rate_hz = *[32_000, 44_100, 48_000]
            .get(clock_index)
            .ok_or(ParseError::Corrupt(Corruption::ClockIndex))?;
        let timestamp = if header(bits.read(1))? != 0 {
            Some((u64::from(header(bits.read(32))?) << 4) | u64::from(header(bits.read(4))?))
        } else {
            None
        };
        let multiplier = 1 << header(bits.read(2))?;
        let sample_rate_hz = clock_rate_hz * multiplier;
        let samples_per_frame = frame_duration_ticks * multiplier;
        let metadata_bytes = header(bits.variable([6, 9, 12, 15]))? as usize;
        let audio_chunk_id = u8::try_from(header(bits.variable([2, 4, 6, 8]))?)
            .map_err(|_| ParseError::Corrupt(Corruption::ChunkId))?;
        (
            StreamParameters {
                clock_rate_hz,
                frame_duration_ticks,
                sample_rate_hz,
                samples_per_frame,
                audio_chunk_id,
            },
            timestamp,
            metadata_bytes,
        )
    } else {
        (previous.ok_or(ParseError::NeedRandomAccess)?, None, 0)
    };
    if parameters.audio_chunk_id != 1 {
        return Err(ParseError::Unsupported(Unsupported::AudioChunkType(
            parameters.audio_chunk_id,
        )));
    }
    let audio_bytes = header(bits.variable([9, 11, 13, 16]))? as usize;
    // The full-channel ACE FTOC ends here (some sync headers have no
    // spare bit). Do not read generic XLL PBR fields from CRC or payload bytes.
    if metadata_bytes > 32767 || audio_bytes > 65535 {
        return Err(ParseError::Corrupt(Corruption::ChunkSize));
    }
    let audio_start = ftoc_bytes
        .checked_add(metadata_bytes)
        .ok_or(ParseError::Corrupt(Corruption::FrameSize))?;
    let consumed = audio_start
        .checked_add(audio_bytes)
        .filter(|&n| n <= MAX_FRAME_BYTES)
        .ok_or(ParseError::Corrupt(Corruption::FrameSize))?;
    let frame = input.get(..consumed).ok_or(ParseError::NeedMoreData {
        minimum_bytes: consumed,
    })?;
    Ok(Frame {
        parameters,
        is_sync,
        timestamp,
        ftoc,
        metadata: &frame[ftoc_bytes..audio_start],
        audio: &frame[audio_start..],
        consumed,
    })
}

// CCITT-FALSE, MSB first, poly 0x1021, init 0xffff, no final xor.
// Stored CRC is big-endian.
fn crc16(bytes: &[u8]) -> u16 {
    let mut crc = 0xffff;
    for &byte in bytes {
        crc ^= u16::from(byte) << 8;
        for _ in 0..8 {
            crc = (crc << 1) ^ if crc & 0x8000 != 0 { 0x1021 } else { 0 };
        }
    }
    crc
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn crc_reference_vector() {
        assert_eq!(crc16(b"123456789"), 0x29b1);
        // Eleven-byte transport header only; no copyrighted audio fixture.
        assert_eq!(
            crc16(&[0x40, 0x41, 0x1b, 0xf2, 0x2a, 0x18, 0x03, 0x2f, 0xd0]),
            0xc48b
        );
    }
}
