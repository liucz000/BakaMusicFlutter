//! Bounded byte feeding, explicit end-of-input and source-bound state recovery.
use crate::{FrameParser, OutputLayout, ParseError, PcmCheckpoint, PcmDecoder, PcmError};
use std::{fmt, sync::Arc};

pub const SESSION_MAX_PACKET_BYTES: usize = 1024 * 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SessionState {
    Accepting,
    Draining,
    Ended,
    Failed,
    Cancelled,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SessionError {
    Packet(ParseError),
    Decode(PcmError),
    PacketLimit { required: usize, limit: usize },
    Allocation,
    InvalidPacketLimit,
    CounterOverflow,
    TruncatedInput { buffered_bytes: usize },
    SeekBeyondEnd { requested: u64, end: u64 },
    NeedReset,
    InputClosed,
    Cancelled,
    OutputBuffer,
    Busy,
    ForeignCheckpoint,
    TargetBeforeCheckpoint,
}
impl fmt::Display for SessionError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "decoder session {self:?}")
    }
}
impl std::error::Error for SessionError {}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FeedState {
    /// More compressed input is required; an empty slice is not EOF.
    NeedInput,
    /// One complete unit was decoded but discarded before a seek target.
    Progress,
    /// Read queued PCM before feeding another compressed unit.
    OutputReady,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FeedResult {
    /// Exact prefix accepted from this call, including partial header/payload.
    pub consumed: usize,
    pub state: FeedState,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PcmChunk {
    /// Absolute sample frame within this session's original packet sequence.
    /// Container edits and PTS are applied separately by the source adapter.
    pub first_sample: u64,
    pub frames: usize,
    pub sample_rate_hz: u32,
    pub channels: u8,
    pub output_layout: OutputLayout,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ReadResult {
    Samples(PcmChunk),
    NeedInput,
    End,
}

/// One complete decoder state before a compressed unit. A checkpoint can only
/// be restored in its originating session generation. It retains no media
/// packets or queued PCM and is not serializable across process/codec versions.
#[derive(Debug, Clone)]
pub struct SessionCheckpoint {
    identity: Arc<()>,
    decoder: PcmCheckpoint,
    packetizer: FrameParser,
    input_position: u64,
    sample_position: u64,
}
impl SessionCheckpoint {
    /// Logical upper bound including all possible active histories; permits
    /// callers to budget captures without first allocating a snapshot.
    pub const fn maximum_storage_bytes() -> usize {
        std::mem::size_of::<Self>() - std::mem::size_of::<PcmCheckpoint>()
            + PcmCheckpoint::maximum_storage_bytes()
    }
    pub fn input_position(&self) -> u64 {
        self.input_position
    }
    pub fn sample_position(&self) -> u64 {
        self.sample_position
    }
    pub fn packet_index(&self) -> u64 {
        self.decoder.frame_index()
    }
    /// Retained logical bytes including active decoder histories, excluding
    /// allocator bookkeeping and the shared generation marker.
    pub fn storage_bytes(&self) -> usize {
        std::mem::size_of::<Self>() - std::mem::size_of::<PcmCheckpoint>()
            + self.decoder.storage_bytes()
    }
}

/// Sequential UHD byte stream with one-packet input and one-frame PCM storage.
/// No I/O, worker, automatic checkpoint cache or global media state.
///
/// push accepts at most one complete unit. Output backpressure returns zero
/// consumed with OutputReady; pull the PCM, then resubmit the unconsumed suffix.
/// finish/drain publish already-decoded samples and end at the original input
/// duration. They do not synthesize extra packets or extrapolate filter tails.
/// Each complete access unit produces 1024 sample frames.
///
/// Decoder/parser/truncation errors are terminal until reset or a valid restore;
/// argument/lifecycle errors leave state intact. A source entity change requires
/// reset, which invalidates all old checkpoints. The caller owns actual I/O and
/// must resume at checkpoint.input_position (or its packet-index mapping).
#[derive(Debug)]
pub struct DecoderSession {
    identity: Arc<()>,
    decoder: PcmDecoder,
    packetizer: FrameParser,
    input: Box<[u8]>,
    buffered: usize,
    input_position: u64,
    next_sample: u64,
    discard_until: u64,
    pcm: Box<[[f32; 1024]]>,
    output_offset: usize,
    output_start: u64,
    state: SessionState,
}
impl DecoderSession {
    pub fn new(max_packet_bytes: usize) -> Result<Self, SessionError> {
        Self::with_output_layout(max_packet_bytes, OutputLayout::Stereo)
    }
    pub fn with_output_layout(
        max_packet_bytes: usize,
        output_layout: OutputLayout,
    ) -> Result<Self, SessionError> {
        if !(4..=SESSION_MAX_PACKET_BYTES).contains(&max_packet_bytes) {
            return Err(SessionError::InvalidPacketLimit);
        }
        let mut input = Vec::new();
        input
            .try_reserve_exact(max_packet_bytes)
            .map_err(|_| SessionError::Allocation)?;
        input.resize(max_packet_bytes, 0);
        let mut pcm = Vec::new();
        pcm.try_reserve_exact(output_layout.channels())
            .map_err(|_| SessionError::Allocation)?;
        pcm.resize(output_layout.channels(), [0.; 1024]);
        Ok(Self {
            identity: Arc::new(()),
            decoder: PcmDecoder::with_output_layout(output_layout),
            packetizer: FrameParser::new(),
            input: input.into_boxed_slice(),
            buffered: 0,
            input_position: 0,
            next_sample: 0,
            discard_until: 0,
            pcm: pcm.into_boxed_slice(),
            output_offset: 1024,
            output_start: 0,
            state: SessionState::Accepting,
        })
    }
    pub fn state(&self) -> SessionState {
        self.state
    }
    pub fn output_layout(&self) -> OutputLayout {
        self.decoder.output_layout()
    }
    pub fn input_position(&self) -> u64 {
        self.input_position
    }
    pub fn decoded_sample_position(&self) -> u64 {
        self.next_sample
    }
    pub fn pending_sample_frames(&self) -> usize {
        1024 - self.output_offset
    }
    pub fn buffered_input_bytes(&self) -> usize {
        self.buffered
    }
    pub fn input_capacity(&self) -> usize {
        self.input.len()
    }

    pub fn reset(&mut self) {
        self.identity = Arc::new(());
        self.decoder.reset();
        self.packetizer.reset();
        self.buffered = 0;
        self.input_position = 0;
        self.next_sample = 0;
        self.discard_until = 0;
        self.output_offset = 1024;
        self.output_start = 0;
        self.pcm.fill([0.; 1024]);
        self.state = SessionState::Accepting;
    }
    /// Terminal cancellation invalidates old checkpoints and drops queued PCM.
    /// There is no background work in the core; each push is bounded to one unit.
    pub fn cancel(&mut self) {
        self.reset();
        self.state = SessionState::Cancelled;
    }
    fn available(&self) -> Result<(), SessionError> {
        match self.state {
            SessionState::Failed => Err(SessionError::NeedReset),
            SessionState::Cancelled => Err(SessionError::Cancelled),
            _ => Ok(()),
        }
    }
    fn fail<T>(&mut self, error: SessionError) -> Result<T, SessionError> {
        self.state = SessionState::Failed;
        self.output_offset = 1024;
        Err(error)
    }

    pub fn push(&mut self, bytes: &[u8]) -> Result<FeedResult, SessionError> {
        self.available()?;
        if self.state != SessionState::Accepting {
            return Err(SessionError::InputClosed);
        }
        if self.pending_sample_frames() != 0 {
            return Ok(FeedResult {
                consumed: 0,
                state: FeedState::OutputReady,
            });
        }
        match self.feed(bytes) {
            Ok(result) => Ok(result),
            Err(error) => self.fail(error),
        }
    }
    fn feed(&mut self, bytes: &[u8]) -> Result<FeedResult, SessionError> {
        let mut consumed = 0;
        loop {
            match self.packetizer.parse(&self.input[..self.buffered]) {
                Ok(frame) => {
                    if frame.consumed != self.buffered {
                        return Err(SessionError::CounterOverflow);
                    }
                    let next = self
                        .next_sample
                        .checked_add(1024)
                        .ok_or(SessionError::CounterOverflow)?;
                    let result = self
                        .decoder
                        .decode_to(&self.input[..self.buffered], &mut self.pcm)
                        .map_err(SessionError::Decode)?;
                    if result.index != self.next_sample / 1024 {
                        return Err(SessionError::CounterOverflow);
                    }
                    self.buffered = 0;
                    self.output_start = self.next_sample;
                    self.output_offset = self
                        .discard_until
                        .saturating_sub(self.next_sample)
                        .min(1024) as usize;
                    self.next_sample = next;
                    return Ok(FeedResult {
                        consumed,
                        state: if self.pending_sample_frames() == 0 {
                            FeedState::Progress
                        } else {
                            FeedState::OutputReady
                        },
                    });
                }
                Err(ParseError::NeedMoreData { minimum_bytes }) => {
                    if minimum_bytes > self.input.len() {
                        return Err(SessionError::PacketLimit {
                            required: minimum_bytes,
                            limit: self.input.len(),
                        });
                    }
                    let additional = minimum_bytes
                        .checked_sub(self.buffered)
                        .filter(|&n| n != 0)
                        .ok_or(SessionError::CounterOverflow)?;
                    let copy = additional.min(bytes.len() - consumed);
                    if copy == 0 {
                        return Ok(FeedResult {
                            consumed,
                            state: FeedState::NeedInput,
                        });
                    }
                    self.input_position = self
                        .input_position
                        .checked_add(copy as u64)
                        .ok_or(SessionError::CounterOverflow)?;
                    self.input[self.buffered..self.buffered + copy]
                        .copy_from_slice(&bytes[consumed..consumed + copy]);
                    self.buffered += copy;
                    consumed += copy;
                }
                Err(error) => return Err(SessionError::Packet(error)),
            }
        }
    }

    /// Copy at most one queued frame into interleaved f32 in output_layout order.
    /// Only frames*channels values are modified; output must hold whole frames.
    pub fn read_into(&mut self, output: &mut [f32]) -> Result<ReadResult, SessionError> {
        self.available()?;
        if self.pending_sample_frames() == 0 {
            return Ok(if self.state == SessionState::Ended {
                ReadResult::End
            } else {
                ReadResult::NeedInput
            });
        }
        let channels = self.output_layout().channels();
        if output.is_empty() || !output.len().is_multiple_of(channels) {
            return Err(SessionError::OutputBuffer);
        }
        let count = self.pending_sample_frames().min(output.len() / channels);
        let first_sample = self.output_start + self.output_offset as u64;
        for (pair, i) in output
            .chunks_exact_mut(channels)
            .take(count)
            .zip(self.output_offset..)
        {
            for (value, plane) in pair.iter_mut().zip(&self.pcm) {
                *value = plane[i];
            }
        }
        self.output_offset += count;
        if self.output_offset == 1024 && self.state == SessionState::Draining {
            self.state = SessionState::Ended;
        }
        Ok(ReadResult::Samples(PcmChunk {
            first_sample,
            frames: count,
            sample_rate_hz: 48000,
            channels: channels as u8,
            output_layout: self.output_layout(),
        }))
    }

    /// Explicit EOF. Repeated EOF/drain is idempotent; a partial final header or
    /// payload fails instead of silently discarding bytes or synthesizing audio.
    pub fn finish(&mut self) -> Result<(), SessionError> {
        self.available()?;
        if self.state != SessionState::Accepting {
            return Ok(());
        }
        if self.buffered != 0 {
            return self.fail(SessionError::TruncatedInput {
                buffered_bytes: self.buffered,
            });
        }
        if self.discard_until > self.next_sample {
            return self.fail(SessionError::SeekBeyondEnd {
                requested: self.discard_until,
                end: self.next_sample,
            });
        }
        self.state = if self.pending_sample_frames() == 0 {
            SessionState::Ended
        } else {
            SessionState::Draining
        };
        Ok(())
    }
    pub fn drain_into(&mut self, output: &mut [f32]) -> Result<ReadResult, SessionError> {
        self.finish()?;
        self.read_into(output)
    }

    /// Capture only a fully consumed packet boundary with no queued output.
    /// Capturing/cloning checkpoints allocates; ordinary feed/pull does not.
    pub fn checkpoint(&self) -> Result<SessionCheckpoint, SessionError> {
        self.available()?;
        if self.state != SessionState::Accepting
            || self.buffered != 0
            || self.pending_sample_frames() != 0
            || self.discard_until > self.next_sample
        {
            return Err(SessionError::Busy);
        }
        Ok(SessionCheckpoint {
            identity: self.identity.clone(),
            decoder: self.decoder.checkpoint().map_err(SessionError::Decode)?,
            packetizer: self.packetizer.clone(),
            input_position: self.input_position,
            sample_position: self.next_sample,
        })
    }

    /// Restore all numerical state and discard decoded samples before target.
    /// This does not perform I/O or find a checkpoint, and makes no cold-seek
    /// latency promise. A sync marker alone cannot supply this state.
    pub fn restore(
        &mut self,
        checkpoint: &SessionCheckpoint,
        target_sample: u64,
    ) -> Result<(), SessionError> {
        if !Arc::ptr_eq(&self.identity, &checkpoint.identity) {
            return Err(SessionError::ForeignCheckpoint);
        }
        if target_sample < checkpoint.sample_position {
            return Err(SessionError::TargetBeforeCheckpoint);
        }
        self.decoder.restore(&checkpoint.decoder);
        self.packetizer = checkpoint.packetizer.clone();
        self.input_position = checkpoint.input_position;
        self.next_sample = checkpoint.sample_position;
        self.discard_until = target_sample;
        self.buffered = 0;
        self.output_offset = 1024;
        self.output_start = checkpoint.sample_position;
        self.pcm.fill([0.; 1024]);
        self.state = SessionState::Accepting;
        Ok(())
    }

    /// Adopt an exactly certified packet-boundary reconstruction in this source
    /// generation. The caller must certify all numerical history against the
    /// same immutable source; this method checks lifecycle and clock bounds,
    /// not source bytes. The originating zero checkpoint is the generation key.
    #[cfg(feature = "seek-research")]
    pub fn restore_reconstruction(
        &mut self,
        origin: &SessionCheckpoint,
        checkpoint: &PcmCheckpoint,
        input_position: u64,
    ) -> Result<(), SessionError> {
        self.available()?;
        if !Arc::ptr_eq(&self.identity, &origin.identity)
            || checkpoint.output_layout() != self.output_layout()
            || origin.packet_index() != 0
            || origin.input_position != 0
            || origin.sample_position != 0
        {
            return Err(SessionError::ForeignCheckpoint);
        }
        let frames = checkpoint.frame_index();
        let next = frames
            .checked_mul(1024)
            .ok_or(SessionError::CounterOverflow)?;
        let minimum = frames.checked_mul(4).ok_or(SessionError::CounterOverflow)?;
        let maximum = frames
            .checked_mul(self.input.len() as u64)
            .ok_or(SessionError::CounterOverflow)?;
        if frames == 0 || !(minimum..=maximum).contains(&input_position) {
            return Err(SessionError::CounterOverflow);
        }
        self.decoder.restore(checkpoint);
        self.packetizer = checkpoint.packetizer();
        self.input_position = input_position;
        self.next_sample = next;
        self.discard_until = next;
        self.buffered = 0;
        self.output_offset = 1024;
        self.output_start = next;
        self.pcm.fill([0.; 1024]);
        self.state = SessionState::Accepting;
        Ok(())
    }
}

#[cfg(test)]
mod tests;
