//! Sequential ACE audio assembly, before metadata routing and output conversion.
use crate::{
    AceError, AceFrameInfo, AceFrameParser, AceNoiseSequence, AceStream, AceStreamKind,
    AllocationParser, FullBandError, FullBandPrefixParser, ImdctSynthesis, LfeDecoder, LfeError,
    LognormRefinement, NormalizedSpectrum, TemporalHoleFill, TimeDomainSynthesis,
};
use std::fmt;

pub const ACE_AUDIO_CHANNELS: usize = 10;
pub const ACE_AUDIO_SAMPLES: usize = 1024;
pub type AceAudioPlanes = [[f32; ACE_AUDIO_SAMPLES]; ACE_AUDIO_CHANNELS];

/// Bitstream identity only. This does not identify a loudspeaker or an object.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AceAudioChannel {
    pub stream_index: u8,
    pub channel_in_stream: u8,
    pub kind: AceStreamKind,
}
const EMPTY_CHANNEL: AceAudioChannel = AceAudioChannel {
    stream_index: 0,
    channel_in_stream: 0,
    kind: AceStreamKind::Mono,
};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AceAudioFrame {
    /// Zero-based successful decode call since reset; not a presentation timestamp.
    pub index: u64,
    /// Header of the consumed input, not a timestamp or delayed output metadata.
    pub info: AceFrameInfo,
    channels: [AceAudioChannel; ACE_AUDIO_CHANNELS],
    count: usize,
}
impl AceAudioFrame {
    /// LFE, mono, stereo substreams in encoded order; stereo planes remain paired.
    pub fn channels(&self) -> &[AceAudioChannel] {
        &self.channels[..self.count]
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AceAudioError {
    /// A previous error invalidated the whole decoder. Reset before reuse.
    NeedReset,
    Header(AceError),
    UnsupportedConfiguration,
    ConfigurationChanged,
    FrameIndexOverflow,
    Lfe {
        stream: u8,
        source: LfeError,
    },
    FullBand {
        stream: u8,
        source: FullBandError,
    },
}
impl fmt::Display for AceAudioError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "ACE audio {self:?}")
    }
}
impl std::error::Error for AceAudioError {}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Configuration {
    rate: u32,
    streams: [(AceStreamKind, Option<u8>); 6],
    count: usize,
}

#[derive(Debug, Clone)]
struct FullBandState {
    prefix: FullBandPrefixParser,
    allocation: AllocationParser,
    energy: [[i32; 22]; 2],
    temporal: TemporalHoleFill,
    imdct: ImdctSynthesis,
    time: TimeDomainSynthesis,
}
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(Configuration {
    rate,
    streams,
    count
});
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(FullBandState {
    prefix,
    allocation,
    energy,
    temporal,
    imdct,
    time
});
impl FullBandState {
    fn new(channels: u8) -> Result<Self, FullBandError> {
        Ok(Self {
            prefix: FullBandPrefixParser::new(),
            allocation: AllocationParser::new(),
            energy: [[0; 22]; 2],
            temporal: TemporalHoleFill::new(channels)?,
            imdct: ImdctSynthesis::new(channels)?,
            time: TimeDomainSynthesis::new(channels)?,
        })
    }

    fn decode(
        &mut self,
        stream: AceStream<'_>,
        info: AceFrameInfo,
        seed: u32,
        output: &mut [[f32; 1024]],
    ) -> Result<(), FullBandError> {
        let p = self.prefix.parse(stream, info)?;
        let primary = p.reconstruct_primary(&self.energy)?;
        let allocation = self.allocation.parse(&p, stream.payload, &primary)?;
        let widths = allocation.first_widths;
        let first = LognormRefinement::read(&p, stream.payload, allocation.end_bit, widths)?;
        let fine = first.apply(&p, &primary, &[0; 22])?;
        let (spectrum, normalized) =
            NormalizedSpectrum::read(&p, stream.payload, first.end_bit, &allocation, &fine, seed)?;
        let last = spectrum.read_late_refinement(&p, stream.payload, &widths)?;
        let energy = last.apply(&p, &fine, &widths)?;
        let scaled = normalized.apply_final_energy(&energy)?;
        let temporal = self.temporal.process(&p, &allocation, &spectrum, &scaled)?;
        let synthesized = self.imdct.process(&p, &temporal)?;
        let filtered = self.time.process(&p, info.deemphasis, &synthesized)?;
        output.copy_from_slice(&filtered.samples[..usize::from(p.channels)]);
        self.energy = energy;
        Ok(())
    }
}

/// Original ACE bytes to normalized, unmapped planar audio for one stable
/// 48 kHz streamset 0. No I/O, allocation during decoding, or shared state.
///
/// All errors (including incomplete input) invalidate the decoder until reset.
/// Feed complete ACE units, never network fragments. A reset isolates history;
/// it does NOT make a mid-song sync frame an accurate random-access point.
///
/// Both LFE and full-band paths already retain their synthesis delay. No extra
/// LFE delay or gain is applied. Mapping/mixing, timestamps, EOF/drain and seek
/// belong to a future presentation/session layer; these are not speaker PCM.
#[derive(Debug)]
pub struct AceAudioDecoder {
    parser: AceFrameParser,
    configuration: Option<Configuration>,
    noise: AceNoiseSequence,
    lfe: LfeDecoder,
    fullband: [Option<FullBandState>; 6],
    pending: AceAudioPlanes,
    index: u64,
    failed: bool,
}

/// Retains histories only; scratch/output planes are deliberately excluded.
#[derive(Debug, Clone)]
pub(crate) struct AceAudioCheckpoint {
    parser: AceFrameParser,
    configuration: Option<Configuration>,
    noise: AceNoiseSequence,
    lfe: LfeDecoder,
    fullband: [Option<Box<FullBandState>>; 6],
    index: u64,
}
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(AceAudioCheckpoint {
    parser,
    configuration,
    noise,
    lfe,
    fullband,
    index,
});
impl AceAudioCheckpoint {
    pub(crate) const fn maximum_heap_bytes() -> usize {
        6 * std::mem::size_of::<FullBandState>()
    }
    pub(crate) fn heap_bytes(&self) -> usize {
        self.fullband.iter().flatten().count() * std::mem::size_of::<FullBandState>()
    }
}
impl Default for AceAudioDecoder {
    fn default() -> Self {
        Self {
            parser: AceFrameParser::new(),
            configuration: None,
            noise: AceNoiseSequence::new(),
            lfe: LfeDecoder::new(),
            fullband: std::array::from_fn(|_| None),
            pending: [[0.; 1024]; ACE_AUDIO_CHANNELS],
            index: 0,
            failed: false,
        }
    }
}
impl AceAudioDecoder {
    #[cfg(feature = "seek-research")]
    pub(crate) fn research_position(&mut self, packet: u64, skipped_substreams: u64) {
        debug_assert!(self.configuration.is_none());
        self.noise.advance_streams(skipped_substreams);
        self.index = packet;
    }

    pub fn new() -> Self {
        Self::default()
    }
    pub fn reset(&mut self) {
        *self = Self::new();
    }
    pub fn needs_reset(&self) -> bool {
        self.failed
    }

    pub(crate) fn checkpoint(&self) -> AceAudioCheckpoint {
        AceAudioCheckpoint {
            parser: self.parser.clone(),
            configuration: self.configuration,
            noise: self.noise,
            lfe: self.lfe.clone(),
            fullband: std::array::from_fn(|i| {
                self.fullband[i].as_ref().map(|s| Box::new(s.clone()))
            }),
            index: self.index,
        }
    }

    pub(crate) fn restore(&mut self, checkpoint: &AceAudioCheckpoint) {
        self.parser = checkpoint.parser.clone();
        self.configuration = checkpoint.configuration;
        self.noise = checkpoint.noise;
        self.lfe = checkpoint.lfe.clone();
        self.fullband = std::array::from_fn(|i| checkpoint.fullband[i].as_deref().cloned());
        self.pending.fill([0.; 1024]);
        self.index = checkpoint.index;
        self.failed = false;
    }

    pub(crate) fn frame_index(&self) -> u64 {
        self.index
    }

    /// Output is unchanged on any failure. On success the first channels().len()
    /// planes are valid and all unused planes are zero. Sync frames preserve
    /// filter and seed histories; a composition/rate/bandwidth change is rejected.
    pub fn decode_into(
        &mut self,
        input: &[u8],
        output: &mut AceAudioPlanes,
    ) -> Result<AceAudioFrame, AceAudioError> {
        let (frame, planes) = self.decode_borrowed(input)?;
        *output = *planes;
        Ok(frame)
    }

    /// Borrow the completed planes for internal PCM mixing. No partial frame is
    /// exposed on failure; the borrow ends before another decode/reset/restore.
    /// Public callers keep the copying API and its unchanged-output guarantee.
    pub(crate) fn decode_borrowed(
        &mut self,
        input: &[u8],
    ) -> Result<(AceAudioFrame, &AceAudioPlanes), AceAudioError> {
        if self.failed {
            return Err(AceAudioError::NeedReset);
        }
        match self.decode(input) {
            Ok(frame) => Ok((frame, &self.pending)),
            Err(error) => {
                self.failed = true;
                Err(error)
            }
        }
    }

    fn decode(&mut self, input: &[u8]) -> Result<AceAudioFrame, AceAudioError> {
        let next = self
            .index
            .checked_add(1)
            .ok_or(AceAudioError::FrameIndexOverflow)?;
        let frame = self.parser.parse(input).map_err(AceAudioError::Header)?;
        if frame.info.streamset_id != 0
            || frame.info.sample_rate_hz != 48000
            || frame.info.samples_per_frame != 1024
            || usize::from(frame.channels()) > ACE_AUDIO_CHANNELS
        {
            return Err(AceAudioError::UnsupportedConfiguration);
        }
        let mut config = Configuration {
            rate: frame.info.sample_rate_hz,
            streams: [(AceStreamKind::Mono, None); 6],
            count: frame.streams().len(),
        };
        for (target, stream) in config.streams.iter_mut().zip(frame.streams()) {
            *target = (stream.kind, stream.bandwidth_mode);
        }
        if self.configuration.is_some_and(|old| old != config) {
            return Err(AceAudioError::ConfigurationChanged);
        }
        let mut result = AceAudioFrame {
            index: self.index,
            info: frame.info,
            channels: [EMPTY_CHANNEL; ACE_AUDIO_CHANNELS],
            count: 0,
        };
        for (index, stream) in frame.streams().iter().enumerate() {
            let seed = self.noise.next_seed();
            let start = result.count;
            let end = start + usize::from(stream.channels());
            let stream_index = index as u8;
            if stream.kind == AceStreamKind::Lfe {
                self.lfe
                    .decode_into(stream.payload, seed, &mut self.pending[start])
                    .map_err(|source| AceAudioError::Lfe {
                        stream: stream_index,
                        source,
                    })?;
            } else {
                let map_error = |source| AceAudioError::FullBand {
                    stream: stream_index,
                    source,
                };
                if self.fullband[index].is_none() {
                    self.fullband[index] =
                        Some(FullBandState::new(stream.channels()).map_err(map_error)?);
                }
                self.fullband[index]
                    .as_mut()
                    .unwrap()
                    .decode(*stream, frame.info, seed, &mut self.pending[start..end])
                    .map_err(map_error)?;
            }
            for (channel, target) in result.channels[start..end].iter_mut().enumerate() {
                *target = AceAudioChannel {
                    stream_index,
                    channel_in_stream: channel as u8,
                    kind: stream.kind,
                };
            }
            result.count = end;
        }
        self.pending[result.count..].fill([0.; 1024]);
        self.configuration = Some(config);
        self.index = next;
        Ok(result)
    }
}

#[cfg(test)]
mod tests;
