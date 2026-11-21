use super::*;
use crate::Pull;

enum Stream {
    Native(Box<Mp4Stream<Box<dyn Reader>>>),
    Hpx(Box<super::hpx::Stream>),
}
impl Stream {
    fn timeline(&self) -> baka_dtsx_container::PcmTimeline {
        match self {
            Self::Native(s) => s.timeline(),
            Self::Hpx(s) => s.timeline(),
        }
    }
    fn poll_into(&mut self, output: &mut [f32]) -> Result<Pull, Failure> {
        match self {
            Self::Native(s) => s.poll_into(output).map_err(|_| Failure::Decode),
            Self::Hpx(s) => s.poll_into(output),
        }
    }
    fn prepare(&mut self, target: u64, options: Options) -> Result<PreparedSeek, Failure> {
        match self {
            Self::Native(s) => s
                .prepare_seek_to_sample(target, options.seek)
                .map_err(|_| Failure::Prepare),
            Self::Hpx(s) => s.seek(target),
        }
    }
}
struct Active {
    factory: Option<SourceFactory>,
    identity: Option<SourceIdentity>,
    stream: Option<Stream>,
    token: Cancellation,
    generation: u64,
    hpx: Option<Arc<SpatialProcessor>>,
}
impl Active {
    fn prepare(
        &mut self,
        command: Command,
        options: Options,
    ) -> Result<Option<PreparedSeek>, Failure> {
        self.generation = command.generation;
        self.hpx = command.hpx;
        if command.source.is_some() || command.target.is_none() {
            self.stream = None;
            self.identity = None;
            self.factory = command.source;
        }
        let Some(target) = command.target else {
            return Ok(None);
        };
        if self.stream.is_none() {
            let factory = self.factory.as_mut().ok_or(Failure::Open)?;
            let opened = factory(self.token.clone())?;
            if self
                .identity
                .as_ref()
                .is_some_and(|id| id != &opened.identity)
            {
                return Err(Failure::SourceChanged);
            }
            self.identity = Some(opened.identity);
            self.stream = Some(if let Some(processor) = &self.hpx {
                Stream::Hpx(Box::new(super::hpx::Stream::open(
                    opened.reader,
                    options.stream,
                    self.token.clone(),
                    (**processor).clone(),
                    &command.controls,
                )?))
            } else {
                Stream::Native(Box::new(
                    Mp4Stream::open(opened.reader, options.stream, self.token.clone())
                        .map_err(|_| Failure::Index)?,
                ))
            });
        }
        self.stream
            .as_mut()
            .unwrap()
            .prepare(target, options)
            .map(Some)
            .map_err(|_| Failure::Prepare)
    }
}
pub(super) fn run(shared: &Shared, options: Options) {
    let mut active = Active {
        factory: None,
        identity: None,
        stream: None,
        token: Cancellation::new(),
        generation: 0,
        hpx: None,
    };
    loop {
        let mut s = shared.lock();
        while !s.snapshot.closed
            && s.command.is_none()
            && (s.snapshot.paused
                || !s.snapshot.selected
                || s.snapshot.ended
                || s.snapshot.failure.is_some()
                || s.queue.len() >= s.capacity)
        {
            s = shared.wait(s);
        }
        if s.snapshot.closed {
            break;
        }
        if let Some(command) = s.command.take() {
            let mut retired = None;
            if active.token.is_cancelled() || command.source.is_some() || command.target.is_none() {
                retired = active.stream.take();
                active.token = Cancellation::new();
            }
            s.token = active.token.clone();
            s.snapshot.pending_commands = 0;
            s.snapshot.busy = true;
            drop(s);
            drop(retired);
            let result = active.prepare(command, options);
            let mut s = shared.lock();
            let mut retired = None;
            s.snapshot.busy = false;
            if s.snapshot.generation == active.generation
                && !s.snapshot.closed
                && s.snapshot.failure.is_none()
            {
                match result {
                    Ok(prepared) => {
                        s.snapshot.prepared = prepared;
                        s.source_frames = active
                            .stream
                            .as_ref()
                            .map(|s| s.timeline().source_range().end.div_ceil(1024) * 1024);
                        s.snapshot.sample_frames =
                            active.stream.as_ref().map(|s| s.timeline().sample_frames());
                    }
                    Err(e) => {
                        s.fail(e);
                        retired = active.stream.take();
                    }
                }
            }
            shared.wake.notify_all();
            drop(s);
            drop(retired);
            continue;
        }
        let mut block = s.free.pop().expect("bounded PCM pool");
        s.snapshot.busy = true;
        drop(s);
        let result = active
            .stream
            .as_mut()
            .ok_or(Failure::Decode)
            .and_then(|stream| {
                stream
                    .poll_into(&mut block.pcm)
                    .map_err(|_| Failure::Decode)
            });
        let mut s = shared.lock();
        let mut retired = None;
        s.snapshot.busy = false;
        if s.snapshot.generation != active.generation
            || s.snapshot.closed
            || s.snapshot.failure.is_some()
        {
            s.free.push(block);
        } else {
            match result {
                Ok(Pull::Samples {
                    first_sample,
                    frames,
                }) => {
                    block.first = first_sample;
                    block.frames = frames;
                    block.offset = 0;
                    s.queue.push_back(block);
                    s.snapshot.buffered_packets = s.queue.len();
                    s.snapshot.maximum_buffered_packets =
                        s.snapshot.maximum_buffered_packets.max(s.queue.len());
                }
                other => {
                    s.free.push(block);
                    match other {
                        Ok(Pull::End) => s.snapshot.ended = true,
                        Ok(Pull::Progress) => {}
                        Err(e) => {
                            s.fail(e);
                            retired = active.stream.take();
                        }
                        _ => unreachable!(),
                    }
                }
            }
        }
        shared.wake.notify_all();
        drop(s);
        drop(retired);
    }
}
