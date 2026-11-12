use super::*;
use crate::Pull;

type Stream = Mp4Stream<Box<dyn Reader>>;
struct Active {
    factory: Option<SourceFactory>,
    identity: Option<SourceIdentity>,
    stream: Option<Stream>,
    token: Cancellation,
    generation: u64,
}
impl Active {
    fn prepare(
        &mut self,
        command: Command,
        options: Options,
    ) -> Result<Option<PreparedSeek>, Failure> {
        self.generation = command.generation;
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
            self.stream = Some(
                Mp4Stream::open(opened.reader, options.stream, self.token.clone())
                    .map_err(|_| Failure::Index)?,
            );
        }
        self.stream
            .as_mut()
            .unwrap()
            .prepare_seek_to_sample(target, options.seek)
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
            if active.token.is_cancelled() || command.source.is_some() || command.target.is_none() {
                active.stream = None;
                active.token = Cancellation::new();
            }
            s.token = active.token.clone();
            s.snapshot.pending_commands = 0;
            s.snapshot.busy = true;
            drop(s);
            let result = active.prepare(command, options);
            let mut s = shared.lock();
            s.snapshot.busy = false;
            if s.snapshot.generation == active.generation
                && !s.snapshot.closed
                && s.snapshot.failure.is_none()
            {
                match result {
                    Ok(prepared) => {
                        s.snapshot.prepared = prepared;
                        s.snapshot.sample_frames =
                            active.stream.as_ref().map(|s| s.timeline().sample_frames());
                    }
                    Err(e) => {
                        s.fail(e);
                        active.stream = None;
                    }
                }
            }
            shared.wake.notify_all();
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
                            active.stream = None;
                        }
                        _ => unreachable!(),
                    }
                }
            }
        }
        shared.wake.notify_all();
    }
}
