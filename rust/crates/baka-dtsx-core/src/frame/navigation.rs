//! Common UHD 2.x navigation, including non-full-mix chunk associations.
//! Payloads remain opaque; production PCM continues to use FrameParser's gate.

use super::{Corruption, MAX_FRAME_BYTES, ParseError, Unsupported, crc16, header, marker};
use crate::{MetadataError, MetadataObjectList};

mod audio;
mod presentations;
mod read;
use audio::AudioHistory;
use presentations::Presentations;
pub use presentations::{EncodedObjectMask, Presentation};

const MAX_CHUNKS: usize = 255;
const MAX_FTOC_BYTES: usize = 5408;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct StreamVersion {
    pub major: u8,
    pub minor: u8,
}

/// Encoded metadata-period timing, independent of audio chunk type. Types 3/4
/// may pack multiple audio frames; samples_per_frame covers the whole period.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct NavigationParameters {
    pub full_channel_mix: bool,
    pub version: StreamVersion,
    pub clock_rate_hz: u32,
    pub frame_duration_ticks: u32,
    pub sample_rate_hz: u32,
    pub samples_per_frame: u32,
    pub reserved_stream: bool,
    pub interactivity_limits_present: bool,
}

/// A metadata chunk in packing order. Its optional CRC has been checked by the
/// navigator. Neither the CRC nor successful navigation validates its body.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MetadataChunk<'a> {
    pub packing_index: u8,
    bytes: &'a [u8],
    crc_present: bool,
}

impl<'a> MetadataChunk<'a> {
    /// Complete chunk, including its optional two-byte CRC.
    pub fn bytes(self) -> &'a [u8] {
        self.bytes
    }

    /// ID byte and body, excluding the already checked CRC.
    pub fn payload(self) -> &'a [u8] {
        &self.bytes[..self.bytes.len() - if self.crc_present { 2 } else { 0 }]
    }

    pub fn crc_present(self) -> bool {
        self.crc_present
    }
}

/// Index is a stable metadata reference; packing_index is this frame's order.
/// ID is the encoded chunk type, with 0 denoting an empty chunk. No waveform
/// decoding, ACE streamset selection or object registration is performed.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AudioChunk<'a> {
    pub packing_index: u8,
    pub index: u8,
    pub id: u8,
    pub bytes: &'a [u8],
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
struct MetadataLocation {
    start: u32,
    size: u16,
    crc: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
struct AudioLocation {
    start: u32,
    size: u16,
    index: u8,
    id: u8,
}

/// One complete borrowed frame with bounded navigation descriptions. Returned
/// chunks can outlive the parser; their lifetime is tied only to the input.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NavigationFrame<'a> {
    pub parameters: NavigationParameters,
    pub is_sync: bool,
    pub timestamp: Option<u64>,
    pub ftoc: &'a [u8],
    pub consumed: usize,
    bytes: &'a [u8],
    presentations: Presentations,
    metadata: [MetadataLocation; MAX_CHUNKS],
    metadata_count: usize,
    audio: [AudioLocation; MAX_CHUNKS],
    audio_count: usize,
}

impl<'a> NavigationFrame<'a> {
    pub fn presentations(&self) -> &[Presentation] {
        &self.presentations.entries[..self.presentations.count]
    }

    pub fn metadata_chunks(&self) -> impl ExactSizeIterator<Item = MetadataChunk<'a>> + '_ {
        self.metadata[..self.metadata_count]
            .iter()
            .enumerate()
            .map(|(index, location)| MetadataChunk {
                packing_index: index as u8,
                bytes: self.chunk(location.start, location.size),
                crc_present: location.crc,
            })
    }

    pub fn audio_chunks(&self) -> impl ExactSizeIterator<Item = AudioChunk<'a>> + '_ {
        self.audio[..self.audio_count]
            .iter()
            .enumerate()
            .map(|(packing_index, location)| AudioChunk {
                packing_index: packing_index as u8,
                index: location.index,
                id: location.id,
                bytes: self.chunk(location.start, location.size),
            })
    }

    pub fn audio_chunk(&self, index: u8) -> Option<AudioChunk<'a>> {
        self.audio_chunks().find(|chunk| chunk.index == index)
    }

    /// Parse only a type-1 metadata prefix. Errors publish no partial list and
    /// do not alter this opaque transport frame or the navigator's history.
    pub fn metadata_object_ids(
        &self,
        packing_index: usize,
    ) -> Result<MetadataObjectList, MetadataError> {
        let chunk = self
            .metadata_chunks()
            .nth(packing_index)
            .ok_or(MetadataError::InvalidField("metadata chunk index"))?;
        MetadataObjectList::parse(
            chunk.payload(),
            self.parameters.full_channel_mix,
            self.presentations.count,
        )
    }

    fn chunk(&self, start: u32, size: u16) -> &'a [u8] {
        let start = start as usize;
        &self.bytes[start..start + usize::from(size)]
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct State {
    parameters: NavigationParameters,
    presentations: Presentations,
    audio: AudioHistory,
}

/// Allocation-free UHD 2.x navigator, including non-full-channel-mix frames
/// without XLL PBR smoothing. Each instance owns its dependency and chunk-ID
/// history. NeedMoreData retains history; every other failure clears it.
/// This parser is independent of PcmDecoder and does not enable compressed OBA.
#[derive(Debug, Clone, Default)]
pub struct NavigationParser {
    state: Option<State>,
}

impl NavigationParser {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn parameters(&self) -> Option<NavigationParameters> {
        self.state.as_ref().map(|state| state.parameters)
    }

    pub fn reset(&mut self) {
        self.state = None;
    }

    /// Parse one complete frame; append to the same prefix on NeedMoreData.
    /// At EOF an incomplete prefix is truncated input, not a successful drain.
    pub fn parse<'a>(&mut self, input: &'a [u8]) -> Result<NavigationFrame<'a>, ParseError> {
        let result = read::parse(input, self.state.as_ref());
        match result {
            Ok((frame, state)) => {
                self.state = Some(state);
                Ok(frame)
            }
            Err(error) => {
                if !matches!(error, ParseError::NeedMoreData { .. }) {
                    self.reset();
                }
                Err(error)
            }
        }
    }
}
