//! Bounded original MP4 reads, presentation PCM, cancellation and checkpoint seeks.
#![forbid(unsafe_code)]

mod cache;
#[cfg(feature = "certified-seek")]
mod certified;
#[cfg(feature = "playback")]
pub mod playback;
mod source;
use baka_dtsx_container::{Mp4Index, Options, PcmTimeline, SeekTarget};
pub use baka_dtsx_core::OutputLayout;
use baka_dtsx_core::{DecoderSession, FeedState, ReadResult, SessionError};
pub use cache::CacheStats;
#[cfg(feature = "certified-seek")]
pub use certified::{CertifiedSeekOptions, PreparedSeek, ReconstructionStats};
use std::fmt;
use std::io::{Read, Seek};
use std::sync::{
    Arc,
    atomic::{AtomicBool, Ordering},
};

#[derive(Debug)]
pub enum Error {
    Container(baka_dtsx_container::Error),
    Core(SessionError),
    InvalidOptions(&'static str),
    OutputBuffer,
    Allocation,
    Invariant(&'static str),
    Cancelled,
    Failed,
}
impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Container(e) => e.fmt(f),
            Self::Core(e) => e.fmt(f),
            other => write!(f, "DTS stream {other:?}"),
        }
    }
}
impl std::error::Error for Error {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::Container(e) => Some(e),
            Self::Core(e) => Some(e),
            _ => None,
        }
    }
}
impl From<baka_dtsx_container::Error> for Error {
    fn from(e: baka_dtsx_container::Error) -> Self {
        Self::Container(e)
    }
}
impl From<SessionError> for Error {
    fn from(e: SessionError) -> Self {
        Self::Core(e)
    }
}
pub type Result<T> = std::result::Result<T, Error>;

/// Thread-safe stop request, independent of the worker owning the decoder.
/// Reader implementations must also honor cancellation/timeouts during blocking
/// I/O. The library checks before/after each read, decode, and PCM publication.
#[derive(Debug, Clone, Default)]
pub struct Cancellation(Arc<AtomicBool>);
impl Cancellation {
    pub fn new() -> Self {
        Self::default()
    }
    pub fn cancel(&self) {
        self.0.store(true, Ordering::Release);
    }
    pub fn is_cancelled(&self) -> bool {
        self.0.load(Ordering::Acquire)
    }
    fn check(&self) -> Result<()> {
        if self.is_cancelled() {
            Err(Error::Cancelled)
        } else {
            Ok(())
        }
    }
}

#[derive(Debug, Clone, Copy)]
pub struct StreamOptions {
    pub output_layout: OutputLayout,
    pub index: Options,
    /// Logical checkpoint budget, including the fixed slot array and origin.
    /// Upper limit 16 MiB. Allocation overhead and source/index buffers separate.
    pub checkpoint_budget_bytes: usize,
}
impl Default for StreamOptions {
    fn default() -> Self {
        Self {
            output_layout: OutputLayout::Stereo,
            index: Options::default(),
            checkpoint_budget_bytes: 8 * 1024 * 1024,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum State {
    Ready,
    Seeking,
    Ended,
    Failed,
    Cancelled,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Pull {
    /// Interleaved f32 at 48 kHz in Mp4Stream::output_layout() speaker order;
    /// positions/counts are sample frames, independent of channel count.
    Samples {
        first_sample: u64,
        frames: usize,
    },
    /// Exactly one packet consumed, entirely before the selected presentation.
    /// Call again after checking worker cancellation/backpressure.
    Progress,
    End,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SeekPlan {
    pub presentation_sample: u64,
    pub decoder_sample: Option<u64>,
    pub first_packet: Option<usize>,
    pub packets_to_decode: usize,
    pub starts_at_origin: bool,
}

/// One immutable source entity, index, decoder generation, and checkpoint cache.
/// No compressed/PCM full-track cache, worker, network stack, or global state.
/// Each poll handles at most one packet and returns at most its pending PCM.
/// The source adapter owns entity validation, permissions, and interruptible I/O.
/// A source replacement requires a new Mp4Stream; readers aren't exposed mutable.
pub struct Mp4Stream<R> {
    source: R,
    index: Mp4Index,
    timeline: PcmTimeline,
    decoder: Box<DecoderSession>,
    cache: cache::Checkpoints,
    cancellation: Cancellation,
    input: Vec<u8>,
    pcm: Box<[f32]>,
    next_packet: usize,
    position: u64,
    pending_offset: usize,
    pending_frames: usize,
    state: State,
}
#[inline(never)]
fn make_decoder(capacity: usize, layout: OutputLayout) -> Result<Box<DecoderSession>> {
    Ok(Box::new(DecoderSession::with_output_layout(
        capacity, layout,
    )?))
}
impl<R: Read + Seek> Mp4Stream<R> {
    pub fn open(mut source: R, options: StreamOptions, cancellation: Cancellation) -> Result<Self> {
        cancellation.check()?;
        if !(cache::Checkpoints::minimum_budget()..=cache::MAX_BUDGET)
            .contains(&options.checkpoint_budget_bytes)
        {
            return Err(Error::InvalidOptions("checkpoint budget"));
        }
        let read_index = Mp4Index::read(
            &mut source::Checked::new(&mut source, &cancellation),
            options.index,
        );
        cancellation.check()?;
        let index = read_index?;
        let timeline = PcmTimeline::from_index(&index)?;
        let capacity = index.max_sample_bytes();
        let decoder = make_decoder(capacity, options.output_layout)?;
        let cache = cache::Checkpoints::new(
            &decoder,
            index.samples().len(),
            options.checkpoint_budget_bytes,
        )?;
        let mut input = Vec::new();
        input
            .try_reserve_exact(capacity)
            .map_err(|_| Error::Allocation)?;
        input.resize(capacity, 0);
        let mut pcm = Vec::new();
        let pcm_samples = 1024 * options.output_layout.channels();
        pcm.try_reserve_exact(pcm_samples)
            .map_err(|_| Error::Allocation)?;
        pcm.resize(pcm_samples, 0.);
        let state = if timeline.sample_frames() == 0 {
            State::Ended
        } else {
            State::Ready
        };
        cancellation.check()?;
        Ok(Self {
            source,
            index,
            timeline,
            decoder,
            cache,
            cancellation,
            input,
            pcm: pcm.into_boxed_slice(),
            next_packet: 0,
            position: 0,
            pending_offset: 0,
            pending_frames: 0,
            state,
        })
    }
    pub fn timeline(&self) -> PcmTimeline {
        self.timeline
    }
    pub fn output_layout(&self) -> OutputLayout {
        self.decoder.output_layout()
    }
    pub fn index(&self) -> &Mp4Index {
        &self.index
    }
    pub fn position(&self) -> u64 {
        self.position
    }
    pub fn cache_stats(&self) -> CacheStats {
        self.cache.stats()
    }
    pub fn cancellation(&self) -> Cancellation {
        self.cancellation.clone()
    }
    pub fn state(&self) -> State {
        if self.cancellation.is_cancelled() {
            State::Cancelled
        } else {
            self.state
        }
    }
    /// Consumes the decoder and drops all cached state before returning its reader.
    pub fn into_source(self) -> R {
        self.source
    }

    pub fn cancel(&mut self) {
        self.cancellation.cancel();
        if self.state != State::Cancelled {
            self.invalidate(State::Cancelled);
        }
    }
    fn invalidate(&mut self, state: State) {
        self.pending_frames = 0;
        self.cache.clear();
        self.decoder.cancel();
        self.state = state;
    }
    fn available(&mut self) -> Result<()> {
        if self.cancellation.is_cancelled() {
            self.cancel();
            return Err(Error::Cancelled);
        }
        if self.state == State::Failed {
            return Err(Error::Failed);
        }
        Ok(())
    }

    /// A nonterminal invalid target leaves current PCM and state unchanged.
    /// Valid seeks perform no I/O or checkpoint allocations. They drop old queued
    /// PCM and restore the latest available grid checkpoint at/before the target.
    /// Missing future points require on-demand preroll, with no latency promise.
    pub fn seek_to_sample(&mut self, sample: u64) -> Result<SeekPlan> {
        self.available()?;
        let target = self.timeline.seek_target(sample)?;
        self.cancellation.check()?;
        let plan = match target {
            SeekTarget::End => SeekPlan {
                presentation_sample: sample,
                decoder_sample: None,
                first_packet: None,
                packets_to_decode: 0,
                starts_at_origin: false,
            },
            SeekTarget::Sample {
                decoder_sample,
                packet_index,
                ..
            } => {
                let checkpoint = self.cache.before(decoder_sample)?;
                let first = usize::try_from(checkpoint.packet_index())
                    .map_err(|_| Error::Invariant("checkpoint packet index"))?;
                // The stream discards preroll itself, so core checkpoints remain
                // capturable at every grid boundary while traversing cold input.
                if let Err(error) = self
                    .decoder
                    .restore(checkpoint, checkpoint.sample_position())
                {
                    self.invalidate(State::Failed);
                    return Err(error.into());
                }
                self.next_packet = first;
                SeekPlan {
                    presentation_sample: sample,
                    decoder_sample: Some(decoder_sample),
                    first_packet: Some(first),
                    packets_to_decode: packet_index - first + 1,
                    starts_at_origin: first == 0,
                }
            }
        };
        self.pending_frames = 0;
        self.position = sample;
        self.state = if target == SeekTarget::End {
            State::Ended
        } else {
            State::Seeking
        };
        Ok(plan)
    }
    pub fn seek_to_time_us(&mut self, time_us: u64) -> Result<SeekPlan> {
        self.seek_to_sample(self.timeline.sample_at_time_us(time_us))
    }

    /// Positive output holding complete sample frames; errors leave it unchanged.
    /// An already ended stream returns End without reading or validating output.
    pub fn poll_into(&mut self, output: &mut [f32]) -> Result<Pull> {
        self.available()?;
        if self.state == State::Ended {
            return Ok(Pull::End);
        }
        if output.is_empty() || !output.len().is_multiple_of(self.output_layout().channels()) {
            return Err(Error::OutputBuffer);
        }
        let result = self.poll_inner(output);
        if let Err(error) = &result {
            self.invalidate(if matches!(error, Error::Cancelled) {
                State::Cancelled
            } else {
                State::Failed
            });
        }
        result
    }
    fn poll_inner(&mut self, output: &mut [f32]) -> Result<Pull> {
        if self.pending_frames == 0 {
            self.decode_one()?;
        }
        self.cancellation.check()?;
        if self.pending_frames == 0 {
            return Ok(Pull::Progress);
        }
        let channels = self.output_layout().channels();
        let frames = self.pending_frames.min(output.len() / channels);
        let first_sample = self.position;
        let end = first_sample + frames as u64;
        if end == self.timeline.sample_frames() {
            self.decoder.finish()?;
        }
        // All fallible work precedes this publication. A caller must still bind
        // delivery to its playback/source epoch when cancellation races return.
        self.cancellation.check()?;
        let start = self.pending_offset * channels;
        output[..frames * channels].copy_from_slice(&self.pcm[start..start + frames * channels]);
        self.pending_offset += frames;
        self.pending_frames -= frames;
        self.position = end;
        self.state = if end == self.timeline.sample_frames() {
            State::Ended
        } else {
            State::Ready
        };
        Ok(Pull::Samples {
            first_sample,
            frames,
        })
    }
    fn decode_one(&mut self) -> Result<()> {
        self.cancellation.check()?;
        let packet = self.next_packet;
        let read_sample = self.index.read_sample(
            &mut source::Checked::new(&mut self.source, &self.cancellation),
            packet,
            &mut self.input,
        );
        self.cancellation.check()?;
        let bytes = read_sample?;
        let feed = self.decoder.push(&self.input[..bytes])?;
        if feed.consumed != bytes || feed.state != FeedState::OutputReady {
            return Err(Error::Invariant("MP4 packet is not one access unit"));
        }
        let ReadResult::Samples(chunk) = self.decoder.read_into(&mut self.pcm)? else {
            return Err(Error::Invariant("missing decoded frame"));
        };
        if chunk.frames != 1024
            || chunk.first_sample != packet as u64 * 1024
            || usize::from(chunk.channels) != self.output_layout().channels()
            || chunk.output_layout != self.output_layout()
            || chunk.sample_rate_hz != 48000
        {
            return Err(Error::Invariant("decoder/index format or clock mismatch"));
        }
        self.cancellation.check()?;
        self.next_packet += 1;
        self.cache.capture(&self.decoder, self.next_packet)?;
        if let Some(span) = self.timeline.present(chunk.first_sample, chunk.frames)?
            && span.first_sample + span.frames as u64 > self.position
        {
            let skip = self.position.saturating_sub(span.first_sample) as usize;
            if span.first_sample + skip as u64 != self.position {
                return Err(Error::Invariant("presentation gap"));
            }
            self.pending_offset = span.source_offset + skip;
            self.pending_frames = span.frames - skip;
        }
        Ok(())
    }
}

#[cfg(test)]
mod fixture;
#[cfg(test)]
mod tests;
