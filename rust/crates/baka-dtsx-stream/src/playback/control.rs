use super::*;

#[derive(Clone)]
pub struct Control(pub(super) Arc<Shared>);
impl Control {
    pub fn snapshot(&self) -> Snapshot {
        self.0.lock().snapshot.clone()
    }
    /// Replaces the source and immediately invalidates queued/in-flight output.
    /// Starts at a presentation sample; preserves the explicit paused setting.
    pub fn select(&self, factory: SourceFactory, target: u64) -> Result<u64, ControlError> {
        let mut s = self.0.lock();
        let generation = next(&s)?;
        s.token.cancel();
        s.command = Some(Command {
            source: Some(factory),
            target: Some(target),
            generation,
        });
        s.snapshot.sample_frames = None;
        s.snapshot.selected = true;
        changed(&mut s, generation);
        self.0.wake.notify_all();
        Ok(generation)
    }
    /// A single pending slot coalesces seek requests; it retains a pending source
    /// selection. An interrupted active source is reopened only by its factory.
    pub fn seek(&self, target: u64) -> Result<u64, ControlError> {
        let mut s = self.0.lock();
        let generation = next(&s)?;
        if !s.snapshot.selected {
            return Err(ControlError::NoSource);
        }
        if s.snapshot.sample_frames.is_some_and(|end| target > end) {
            return Err(ControlError::InvalidTarget);
        }
        if s.snapshot.busy {
            s.token.cancel();
        }
        let source = s.command.take().and_then(|c| c.source);
        s.command = Some(Command {
            source,
            target: Some(target),
            generation,
        });
        changed(&mut s, generation);
        self.0.wake.notify_all();
        Ok(generation)
    }
    pub fn stop(&self) -> Result<u64, ControlError> {
        let mut s = self.0.lock();
        let generation = next(&s)?;
        s.token.cancel();
        s.command = Some(Command {
            source: None,
            target: None,
            generation,
        });
        s.snapshot.selected = false;
        s.snapshot.sample_frames = None;
        changed(&mut s, generation);
        self.0.wake.notify_all();
        Ok(generation)
    }
    /// Pausing preserves queued samples/checkpoints. At most the already active
    /// packet/seek completes; no further PCM is decoded until resumed.
    pub fn set_paused(&self, paused: bool) -> Result<(), ControlError> {
        let mut s = self.0.lock();
        if s.snapshot.closed {
            return Err(ControlError::Closed);
        }
        s.snapshot.paused = paused;
        self.0.wake.notify_all();
        Ok(())
    }
}
fn next(s: &State) -> Result<u64, ControlError> {
    if s.snapshot.closed {
        return Err(ControlError::Closed);
    }
    s.snapshot
        .generation
        .checked_add(1)
        .ok_or(ControlError::GenerationExhausted)
}
fn changed(s: &mut State, generation: u64) {
    s.clear_pcm();
    s.snapshot.generation = generation;
    s.snapshot.pending_commands = 1;
    s.snapshot.prepared = None;
    s.snapshot.failure = None;
    s.snapshot.ended = false;
}
