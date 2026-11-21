//! Opt-in bounded playback worker and serialized sink publication.
//!
//! A factory is confined to one worker and must reopen the SAME immutable source
//! after interrupted I/O. Its identity must include the actual entity revision,
//! not just a URL/path. A source replacement requires `Control::select`.
//! Sink callbacks must be nonblocking and must not reenter this playback object.
mod control;
mod hpx;
mod output;
#[cfg(test)]
mod tests;
mod worker;

use crate::{
    Cancellation, CertifiedSeekOptions, Mp4Stream, OutputLayout, PreparedSeek, StreamOptions,
};
use baka_dtsx_core::hpx::headphone::spatial::SpatialProcessor;
pub use control::Control;
pub use output::{Delivery, Output, Sink};
use std::{
    collections::VecDeque,
    io::{Read, Seek},
    sync::{Arc, Condvar, Mutex, MutexGuard},
    thread::{self, JoinHandle},
};

pub trait Reader: Read + Seek {}
impl<R: Read + Seek> Reader for R {}

/// Exact opaque identity bytes (e.g. content length + strong ETag). No hash-based
/// acceptance inside this layer. Debug deliberately does not disclose the bytes.
#[derive(Clone, PartialEq, Eq)]
pub struct SourceIdentity(Vec<u8>);
impl SourceIdentity {
    pub fn new(bytes: &[u8]) -> Result<Self, Failure> {
        if bytes.is_empty() || bytes.len() > 16 * 1024 {
            return Err(Failure::SourceIdentity);
        }
        Ok(Self(bytes.to_vec()))
    }
}
impl std::fmt::Debug for SourceIdentity {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("SourceIdentity(<redacted>)")
    }
}
pub struct OpenedSource {
    reader: Box<dyn Reader>,
    identity: SourceIdentity,
}
impl OpenedSource {
    /// The reader need not be Send: it is constructed and used on the worker.
    pub fn new(reader: impl Reader + 'static, identity: SourceIdentity) -> Self {
        Self {
            reader: Box::new(reader),
            identity,
        }
    }
}
pub type SourceFactory =
    Box<dyn FnMut(Cancellation) -> Result<OpenedSource, Failure> + Send + 'static>;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Failure {
    Open,
    SourceIdentity,
    SourceChanged,
    Index,
    Prepare,
    Decode,
    Sink,
    WorkerPanicked,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ControlError {
    Closed,
    NoSource,
    InvalidTarget,
    GenerationExhausted,
    HpxUnavailable,
    NotPrepared,
    StaleGeneration,
    InvalidControls,
    InvalidModel,
}
impl std::fmt::Display for Failure {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "DTS playback {self:?}")
    }
}
impl std::error::Error for Failure {}
impl std::fmt::Display for ControlError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "DTS playback control {self:?}")
    }
}
impl std::error::Error for ControlError {}
#[derive(Debug, Clone, Copy)]
pub struct Options {
    pub stream: StreamOptions,
    pub seek: CertifiedSeekOptions,
    /// 1..=4 packets, plus one reusable in-flight packet. Default two.
    pub queue_packets: usize,
}
impl Default for Options {
    fn default() -> Self {
        Self {
            stream: StreamOptions::default(),
            seek: CertifiedSeekOptions::default(),
            queue_packets: 2,
        }
    }
}
#[derive(Debug, Clone)]
pub struct Snapshot {
    pub generation: u64,
    pub selected: bool,
    pub paused: bool,
    pub busy: bool,
    pub pending_commands: usize,
    pub buffered_packets: usize,
    pub maximum_buffered_packets: usize,
    pub sample_frames: Option<u64>,
    pub prepared: Option<PreparedSeek>,
    pub ended: bool,
    pub failure: Option<Failure>,
    pub closed: bool,
}
struct Block {
    pcm: Box<[f32]>,
    layout: OutputLayout,
    first: u64,
    frames: usize,
    offset: usize,
}
struct Command {
    source: Option<SourceFactory>,
    target: Option<u64>, // None is stop, Some is select/seek.
    generation: u64,
    controls: Arc<[baka_dtsx_core::hpx::session::ControlEvent]>,
    hpx: Option<Arc<SpatialProcessor>>,
}
struct State {
    snapshot: Snapshot,
    command: Option<Command>,
    token: Cancellation,
    queue: VecDeque<Block>,
    free: Vec<Block>,
    capacity: usize,
    controls: Arc<[baka_dtsx_core::hpx::session::ControlEvent]>,
    source_frames: Option<u64>,
    hpx: Option<Arc<SpatialProcessor>>,
}
impl State {
    fn clear_pcm(&mut self) {
        self.free.extend(self.queue.drain(..));
        self.snapshot.buffered_packets = 0;
    }
    fn fail(&mut self, failure: Failure) {
        self.token.cancel();
        self.clear_pcm();
        self.snapshot.failure = Some(failure);
        self.snapshot.busy = false;
    }
}
struct Shared {
    state: Mutex<State>,
    wake: Condvar,
}
impl Shared {
    fn lock(&self) -> MutexGuard<'_, State> {
        // Only a panicking sink can poison this lock. Fail closed on recovery.
        self.state.lock().unwrap_or_else(|e| {
            let mut state = e.into_inner();
            state.fail(Failure::Sink);
            state.snapshot.closed = true;
            self.wake.notify_all();
            state
        })
    }
    fn wait<'a>(&self, state: MutexGuard<'a, State>) -> MutexGuard<'a, State> {
        self.wake.wait(state).unwrap_or_else(|e| {
            let mut state = e.into_inner();
            state.fail(Failure::Sink);
            state.snapshot.closed = true;
            self.wake.notify_all();
            state
        })
    }
}

/// One manager thread per instance; at most `seek.workers` scoped reconstruction
/// workers at a time. Drop cancels and joins. The source must honor cancellation
/// during blocking I/O; an arbitrary OS reader cannot provide a bounded join.
/// Use `shutdown` on the sink thread to also discard externally buffered audio.
pub struct Playback {
    control: Control,
    output: Output,
    thread: Option<JoinHandle<()>>,
}
impl Playback {
    pub fn new(options: Options) -> crate::Result<Self> {
        Self::build(options, None)
    }
    /// Source-owning HPX worker with stereo sink output. The caller prepares and
    /// authenticates the model before entry. Source decoding remains native
    /// 48 kHz 6/10; every seek replays joint decoder/HPX history from origin.
    /// No certified reconstruction or extra checkpoint cache is used for HPX.
    pub fn with_hpx(options: Options, mut processor: SpatialProcessor) -> crate::Result<Self> {
        if processor.sample_rate() != 48000
            || !matches!(
                processor.input_layout(),
                OutputLayout::Surround51 | OutputLayout::Surround514
            )
        {
            return Err(crate::Error::InvalidOptions("HPX compressed topology"));
        }
        processor.reset();
        Self::build(options, Some(processor))
    }
    fn build(options: Options, hpx: Option<SpatialProcessor>) -> crate::Result<Self> {
        options.seek.validate()?;
        if !(1..=4).contains(&options.queue_packets) {
            return Err(crate::Error::InvalidOptions("playback queue"));
        }
        let layout = if hpx.is_some() {
            OutputLayout::Stereo
        } else {
            options.stream.output_layout
        };
        let shared = Arc::new(Shared {
            state: Mutex::new(State {
                snapshot: Snapshot {
                    generation: 0,
                    selected: false,
                    paused: true,
                    busy: false,
                    pending_commands: 0,
                    buffered_packets: 0,
                    maximum_buffered_packets: 0,
                    sample_frames: None,
                    prepared: None,
                    ended: false,
                    failure: None,
                    closed: false,
                },
                command: None,
                token: Cancellation::new(),
                queue: VecDeque::with_capacity(options.queue_packets),
                free: (0..=options.queue_packets)
                    .map(|_| Block {
                        pcm: vec![0.; 1024 * layout.channels()].into_boxed_slice(),
                        layout,
                        first: 0,
                        frames: 0,
                        offset: 0,
                    })
                    .collect(),
                capacity: options.queue_packets,
                controls: Arc::from([]),
                source_frames: None,
                hpx: hpx.map(Arc::new),
            }),
            wake: Condvar::new(),
        });
        let owner = shared.clone();
        let thread = thread::Builder::new()
            .name("dtsx-playback".into())
            .stack_size(4 * 1024 * 1024)
            .spawn(move || {
                let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    worker::run(&owner, options);
                }));
                if result.is_err() {
                    let mut state = owner.lock();
                    state.fail(Failure::WorkerPanicked);
                    state.snapshot.closed = true;
                    owner.wake.notify_all();
                }
            })
            .map_err(|_| crate::Error::Invariant("playback worker spawn failed"))?;
        Ok(Self {
            control: Control(shared.clone()),
            output: Output::new(shared),
            thread: Some(thread),
        })
    }
    pub fn control(&self) -> Control {
        self.control.clone()
    }
    pub fn output(&mut self) -> &mut Output {
        &mut self.output
    }

    /// Close controls, cancel work, flush the same sink used by `output`, and join.
    /// Joins even if the sink returns an error or unwinds. Drop alone cannot flush
    /// an externally owned sink. Idle means an asynchronous reset is pending,
    /// NOT that external PCM was flushed. Service the sink outside this call and
    /// retry shutdown (or output.pump) until Closed. Controls are already closed
    /// and the worker joined, including while reset is pending or failed.
    pub fn shutdown<S: Sink>(&mut self, sink: &mut S) -> Delivery {
        self.close();
        let result =
            std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| self.output.pump(sink)));
        self.join();
        match result {
            Ok(delivery) => delivery,
            Err(panic) => std::panic::resume_unwind(panic),
        }
    }
    fn close(&self) {
        {
            let mut state = self.control.0.lock();
            state.snapshot.closed = true;
            state.token.cancel();
            state.clear_pcm();
            state.command = None;
            state.snapshot.pending_commands = 0;
            self.control.0.wake.notify_all();
        }
    }
    fn join(&mut self) {
        if let Some(worker) = self.thread.take() {
            let _ = worker.join();
        }
    }
}
impl Drop for Playback {
    fn drop(&mut self) {
        self.close();
        self.join();
    }
}
