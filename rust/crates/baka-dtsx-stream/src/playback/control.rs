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
        s.controls = Arc::from([]);
        s.source_frames = None;
        s.command = Some(Command {
            source: Some(factory),
            target: Some(target),
            generation,
            controls: s.controls.clone(),
            hpx: s.hpx.clone(),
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
            controls: s.controls.clone(),
            hpx: s.hpx.clone(),
        });
        changed(&mut s, generation);
        self.0.wake.notify_all();
        Ok(generation)
    }
    /// Replace this source's complete HPX automation and seek atomically.
    /// Events use the ORIGINAL source clock (1024-frame boundaries), while
    /// target uses presentation time. Empty events restore the prepared model.
    /// Preparation allocates outside the sink gate. A stale generation, invalid
    /// batch or unknown duration leaves the active queue and history untouched.
    /// This is a discontinuous rebuild, not a click-free live parameter setter.
    /// Later ordinary seeks/reopens retain the journal; select/stop clear it.
    pub fn set_hpx_controls(
        &self,
        expected_generation: u64,
        target: u64,
        events: &[baka_dtsx_core::hpx::session::ControlEvent],
    ) -> Result<u64, ControlError> {
        let processor = {
            let s = self.0.lock();
            hpx_generation(&s, expected_generation, target)?;
            s.hpx.clone().unwrap()
        };
        baka_dtsx_core::hpx::session::validate_spatial_control_events(&processor, events)
            .map_err(|_| ControlError::InvalidControls)?;
        let controls: Arc<[_]> = Arc::from(events);
        let mut s = self.0.lock();
        let generation = hpx_generation(&s, expected_generation, target)?;
        let end = s.source_frames.ok_or(ControlError::NotPrepared)?;
        if events.last().is_some_and(|e| e.sample_frame >= end) {
            return Err(ControlError::InvalidControls);
        }
        // Force a fresh joint origin. Cancelled I/O may reopen only the same
        // immutable entity; normal seek coalescing copies this exact journal.
        s.token.cancel();
        let source = s.command.take().and_then(|c| c.source);
        s.controls = controls.clone();
        s.command = Some(Command {
            source,
            target: Some(target),
            generation,
            controls,
            hpx: s.hpx.clone(),
        });
        changed(&mut s, generation);
        self.0.wake.notify_all();
        Ok(generation)
    }
    /// Replace the prepared model and seek within the selected source. The new
    /// model must retain the current 48 kHz native 6/10 input topology. Its DSP
    /// history is reset outside the sink gate; old automation is cleared.
    /// Seek/reopen/select/stop retain the new model. Invalid/stale requests leave
    /// queued PCM and the current model untouched. The sink must acknowledge the
    /// new generation's reset before delivery. This explicitly repositions audio.
    pub fn replace_hpx_model(
        &self,
        expected_generation: u64,
        target: u64,
        mut processor: SpatialProcessor,
    ) -> Result<u64, ControlError> {
        let current = {
            let s = self.0.lock();
            hpx_generation(&s, expected_generation, target)?;
            s.hpx.clone().unwrap()
        };
        if processor.sample_rate() != current.sample_rate()
            || processor.input_layout() != current.input_layout()
        {
            return Err(ControlError::InvalidModel);
        }
        processor.reset();
        let processor = Arc::new(processor);
        let controls: Arc<[_]> = Arc::from([]);
        let mut s = self.0.lock();
        let generation = hpx_generation(&s, expected_generation, target)?;
        s.token.cancel();
        let mut pending = s.command.take();
        let source = pending.as_mut().and_then(|c| c.source.take());
        let retired = s.hpx.replace(processor.clone());
        let retired_controls = std::mem::replace(&mut s.controls, controls.clone());
        s.command = Some(Command {
            source,
            target: Some(target),
            generation,
            controls,
            hpx: Some(processor),
        });
        changed(&mut s, generation);
        drop(s);
        // A coalesced model may never have reached the worker. Its buffers and
        // the replaced origin must never be freed while holding the sink gate.
        drop(pending);
        drop(retired);
        drop(retired_controls);
        self.0.wake.notify_all();
        Ok(generation)
    }
    pub fn stop(&self) -> Result<u64, ControlError> {
        let mut s = self.0.lock();
        let generation = next(&s)?;
        s.token.cancel();
        s.controls = Arc::from([]);
        s.source_frames = None;
        s.command = Some(Command {
            source: None,
            target: None,
            generation,
            controls: s.controls.clone(),
            hpx: s.hpx.clone(),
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
fn hpx_generation(s: &State, expected: u64, target: u64) -> Result<u64, ControlError> {
    if s.hpx.is_none() {
        return Err(ControlError::HpxUnavailable);
    }
    let generation = next(s)?;
    if s.snapshot.generation != expected {
        return Err(ControlError::StaleGeneration);
    }
    if !s.snapshot.selected {
        return Err(ControlError::NoSource);
    }
    if s.source_frames.is_none() {
        return Err(ControlError::NotPrepared);
    }
    if target > s.snapshot.sample_frames.ok_or(ControlError::NotPrepared)? {
        return Err(ControlError::InvalidTarget);
    }
    Ok(generation)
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
