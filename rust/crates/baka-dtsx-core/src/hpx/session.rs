//! Source-bound decoder + HPX checkpoints. Seeking replays PCM through every
//! DSP stage before discarding it. Native-only seek cannot reconstruct HPX.
use super::{
    BLOCK_FRAMES,
    headphone::{
        HeadphoneProcessor,
        spatial::{SpatialProcessor, SpatialState},
    },
};
use crate::{
    DecoderSession, FeedResult, FeedState, OutputLayout, PcmChunk, ReadResult, SessionCheckpoint,
    SessionError, SessionState,
};
mod controls;
pub use controls::{Control, ControlEvent, MAX_CONTROL_EVENTS, validate_spatial_control_events};
#[cfg(test)]
mod oracle_tests;
#[cfg(test)]
mod tests;

#[derive(Debug, Clone)]
enum Processor {
    Fixed(Box<HeadphoneProcessor>),
    Spatial(Box<SpatialProcessor>),
}
impl Processor {
    fn input_layout(&self) -> OutputLayout {
        match self {
            Self::Fixed(p) => p.input_layout(),
            Self::Spatial(p) => p.input_layout(),
        }
    }
    fn sample_rate(&self) -> u32 {
        match self {
            Self::Fixed(p) => p.sample_rate(),
            Self::Spatial(p) => p.sample_rate(),
        }
    }
    fn latency_frames(&self) -> usize {
        match self {
            Self::Fixed(p) => p.latency_frames(),
            Self::Spatial(p) => p.latency_frames(),
        }
    }
    fn reset(&mut self) {
        match self {
            Self::Fixed(p) => p.reset(),
            Self::Spatial(p) => p.reset(),
        }
    }
    fn process_into(&mut self, input: &[f32], output: &mut [f32]) -> Result<(), super::Error> {
        match self {
            Self::Fixed(p) => {
                for (src, dst) in input
                    .chunks_exact(BLOCK_FRAMES * p.input_layout().channels())
                    .zip(output.as_chunks_mut::<512>().0.iter_mut())
                {
                    p.process_into(src, dst)?;
                }
            }
            Self::Spatial(p) => {
                p.process_into(input, output)?;
            }
        }
        Ok(())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    Decoder(SessionError),
    Hpx(super::Error),
    ControlBeyondEnd { sample_frame: u64, end: u64 },
}
impl From<SessionError> for Error {
    fn from(e: SessionError) -> Self {
        Self::Decoder(e)
    }
}
impl From<super::Error> for Error {
    fn from(e: super::Error) -> Self {
        Self::Hpx(e)
    }
}
impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "headphone session {self:?}")
    }
}
impl std::error::Error for Error {}

#[derive(Debug, Clone)]
pub struct HeadphoneCheckpoint {
    decoder: SessionCheckpoint,
    processor: Processor,
    event_index: usize,
}
impl HeadphoneCheckpoint {
    pub fn input_position(&self) -> u64 {
        self.decoder.input_position()
    }
    pub fn sample_position(&self) -> u64 {
        self.decoder.sample_position()
    }
    pub fn packet_index(&self) -> u64 {
        self.decoder.packet_index()
    }
}

/// One bounded compressed packet and 1024 stereo frames. No I/O, caching or
/// background work. Finish preserves the SDK's original 1024-frames-per-packet
/// duration; use HeadphoneRenderer separately for explicitly extended tails.
/// The fixed-block chain adds loudness/limiter lookahead, without an adapter block.
#[derive(Debug)]
pub struct HeadphoneSession {
    decoder: DecoderSession,
    processor: Processor,
    events: Vec<ControlEvent>,
    event_index: usize,
    native: Vec<f32>,
    stereo: Box<[f32; 2048]>,
    offset: usize,
    start: u64,
    discard_until: u64,
    failed: bool,
}
impl HeadphoneSession {
    pub fn new(max_packet_bytes: usize, processor: HeadphoneProcessor) -> Result<Self, Error> {
        processor.validate_rate()?;
        Self::build(max_packet_bytes, Processor::Fixed(Box::new(processor)))
    }
    /// Prepared spatial bank on the currently supported 48 kHz compressed path.
    /// Processes one public 1024-frame block per decoded access unit, without a
    /// buffering renderer or an extra adapter delay.
    pub fn with_spatial(
        max_packet_bytes: usize,
        processor: SpatialProcessor,
    ) -> Result<Self, Error> {
        Self::build(max_packet_bytes, Processor::Spatial(Box::new(processor)))
    }
    fn build(max_packet_bytes: usize, mut processor: Processor) -> Result<Self, Error> {
        if processor.sample_rate() != 48000 {
            return Err(super::Error::Profile.into());
        }
        // New compressed source always starts with fresh DSP history.
        processor.reset();
        let layout = processor.input_layout();
        Ok(Self {
            decoder: DecoderSession::with_output_layout(max_packet_bytes, layout)?,
            processor,
            events: Vec::new(),
            event_index: 0,
            native: vec![0.; layout.channels() * 1024],
            stereo: Box::new([0.; 2048]),
            offset: 1024,
            start: 0,
            discard_until: 0,
            failed: false,
        })
    }
    pub fn input_layout(&self) -> OutputLayout {
        self.processor.input_layout()
    }
    pub fn spatial_state(&self) -> Option<SpatialState> {
        match &self.processor {
            Processor::Spatial(p) => Some(p.state()),
            Processor::Fixed(_) => None,
        }
    }
    pub fn applied_control_events(&self) -> usize {
        self.event_index
    }
    pub fn latency_frames(&self) -> usize {
        self.input_layout().processing_delay_samples() + self.processor.latency_frames()
    }
    pub fn input_position(&self) -> u64 {
        self.decoder.input_position()
    }
    pub fn decoded_sample_position(&self) -> u64 {
        self.decoder.decoded_sample_position()
    }
    pub fn pending_sample_frames(&self) -> usize {
        1024 - self.offset + self.decoder.pending_sample_frames()
    }
    pub fn state(&self) -> SessionState {
        if self.failed {
            SessionState::Failed
        } else if self.offset < 1024 && self.decoder.state() == SessionState::Ended {
            SessionState::Draining
        } else {
            self.decoder.state()
        }
    }
    fn available(&self) -> Result<(), Error> {
        match self.state() {
            SessionState::Failed => Err(SessionError::NeedReset.into()),
            SessionState::Cancelled => Err(SessionError::Cancelled.into()),
            _ => Ok(()),
        }
    }
    fn clear(&mut self) {
        self.processor.reset();
        self.native.fill(0.);
        self.stereo.fill(0.);
        self.offset = 1024;
        self.start = 0;
        self.discard_until = 0;
        self.failed = false;
        self.events.clear();
        self.event_index = 0;
    }
    pub fn reset(&mut self) {
        self.decoder.reset();
        self.clear();
    }
    pub fn cancel(&mut self) {
        self.decoder.cancel();
        self.clear();
    }
    pub fn push(&mut self, bytes: &[u8]) -> Result<FeedResult, Error> {
        self.available()?;
        if self.state() != SessionState::Accepting {
            return Err(SessionError::InputClosed.into());
        }
        if self.offset < 1024 {
            return Ok(FeedResult {
                consumed: 0,
                state: FeedState::OutputReady,
            });
        }
        Ok(self.decoder.push(bytes)?)
    }
    pub fn read_into(&mut self, output: &mut [f32]) -> Result<ReadResult, Error> {
        self.available()?;
        if output.is_empty() || !output.len().is_multiple_of(2) {
            return Err(SessionError::OutputBuffer.into());
        }
        if self.offset == 1024 && self.decoder.pending_sample_frames() != 0 {
            let ReadResult::Samples(chunk) = self.decoder.read_into(&mut self.native)? else {
                self.failed = true;
                return Err(SessionError::CounterOverflow.into());
            };
            if chunk.frames != 1024 {
                self.failed = true;
                return Err(SessionError::CounterOverflow.into());
            }
            self.start = chunk.first_sample;
            if let Err(error) = self.apply_events(self.start) {
                self.failed = true;
                return Err(error);
            }
            if let Err(error) = self
                .processor
                .process_into(&self.native, &mut self.stereo[..])
            {
                self.failed = true;
                return Err(error.into());
            }
            self.offset = self.discard_until.saturating_sub(self.start).min(1024) as usize;
        }
        if self.offset == 1024 {
            return Ok(if self.state() == SessionState::Ended {
                ReadResult::End
            } else {
                ReadResult::NeedInput
            });
        }
        let frames = (1024 - self.offset).min(output.len() / 2);
        let first_sample = self.start + self.offset as u64;
        output[..frames * 2]
            .copy_from_slice(&self.stereo[self.offset * 2..(self.offset + frames) * 2]);
        self.offset += frames;
        Ok(ReadResult::Samples(PcmChunk {
            first_sample,
            frames,
            sample_rate_hz: 48000,
            channels: 2,
            output_layout: OutputLayout::Stereo,
        }))
    }
    pub fn finish(&mut self) -> Result<(), Error> {
        self.available()?;
        self.decoder.finish()?;
        if self.discard_until > self.decoder.decoded_sample_position() {
            self.failed = true;
            return Err(SessionError::SeekBeyondEnd {
                requested: self.discard_until,
                end: self.decoder.decoded_sample_position(),
            }
            .into());
        }
        let end = self.decoder.decoded_sample_position();
        if let Some(event) = self.events.last().filter(|e| e.sample_frame >= end) {
            self.failed = true;
            return Err(Error::ControlBeyondEnd {
                sample_frame: event.sample_frame,
                end,
            });
        }
        Ok(())
    }
    pub fn drain_into(&mut self, output: &mut [f32]) -> Result<ReadResult, Error> {
        self.available()?;
        if output.is_empty() || !output.len().is_multiple_of(2) {
            return Err(SessionError::OutputBuffer.into());
        }
        self.finish()?;
        self.read_into(output)
    }
    /// Only fully consumed packet boundaries may be checkpointed. Allocates.
    pub fn checkpoint(&self) -> Result<HeadphoneCheckpoint, Error> {
        self.available()?;
        if self.offset != 1024 || self.discard_until > self.decoder.decoded_sample_position() {
            return Err(SessionError::Busy.into());
        }
        Ok(HeadphoneCheckpoint {
            decoder: self.decoder.checkpoint()?,
            processor: self.processor.clone(),
            event_index: self.event_index,
        })
    }
    /// A foreign/invalid checkpoint leaves all state intact. Restores both
    /// histories, then emits only samples >= target while replaying every stage.
    /// Caller must resume the same source at checkpoint.input_position().
    pub fn restore(&mut self, checkpoint: &HeadphoneCheckpoint, target: u64) -> Result<(), Error> {
        if target < checkpoint.sample_position() {
            return Err(SessionError::TargetBeforeCheckpoint.into());
        }
        self.decoder
            .restore(&checkpoint.decoder, checkpoint.sample_position())?;
        self.processor.clone_from(&checkpoint.processor);
        self.event_index = checkpoint.event_index;
        self.native.fill(0.);
        self.stereo.fill(0.);
        self.offset = 1024;
        self.start = checkpoint.sample_position();
        self.discard_until = target;
        self.failed = false;
        Ok(())
    }
}
