use super::*;

/// Implement on the actual sink's owning thread. Callbacks are serialized with
/// control changes: no check-then-write gap. Do not block or reenter Control.
pub trait Sink {
    type Error;
    /// Discard ALL samples buffered for the previous generation before new PCM.
    fn reset(&mut self, generation: u64) -> Result<(), Self::Error>;
    fn set_paused(&mut self, paused: bool) -> Result<(), Self::Error>;
    /// Configure the actual output before its first write in each generation.
    /// Return false if unsupported. Existing sinks remain stereo-only; native
    /// adapters must opt in and honor layout.speakers() in subsequent writes.
    fn configure(
        &mut self,
        layout: OutputLayout,
        sample_rate_hz: u32,
    ) -> Result<bool, Self::Error> {
        Ok(layout == OutputLayout::Stereo && sample_rate_hz == 48000)
    }
    /// Nonblocking interleaved f32 write in the configured layout. Return
    /// accepted SAMPLE FRAMES, possibly zero, not interleaved scalar samples.
    fn write(&mut self, first_sample: u64, pcm: &[f32]) -> Result<usize, Self::Error>;
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Delivery {
    Idle,
    Paused,
    Samples(usize),
    /// Decoder and PCM queue exhausted; the hardware sink may still be draining.
    End,
    Failed(Failure),
    Closed,
}
/// Use the same sink adapter for this output's lifetime, including shutdown.
pub struct Output {
    shared: Arc<Shared>,
    generation: Option<u64>,
    paused: Option<bool>,
    failed_reset: bool,
    layout: Option<OutputLayout>,
}
impl Output {
    pub(super) fn new(shared: Arc<Shared>) -> Self {
        Self {
            shared,
            generation: None,
            paused: None,
            failed_reset: false,
            layout: None,
        }
    }
    /// Pump regularly on the sink thread, including while paused or preparing.
    /// A generation change flushes the sink even if no new PCM is ready yet.
    pub fn pump<S: Sink>(&mut self, sink: &mut S) -> Delivery {
        let mut s = self.shared.lock();
        let generation = s.snapshot.generation;
        let reset = self.generation != Some(generation)
            || (s.snapshot.failure.is_some() && !self.failed_reset)
            || (s.snapshot.closed && !self.failed_reset);
        if reset {
            if sink.reset(generation).is_err() {
                return failed(&self.shared, &mut s);
            }
            self.generation = Some(generation);
            self.failed_reset = s.snapshot.failure.is_some() || s.snapshot.closed;
            self.paused = None;
            self.layout = None;
        }
        if s.snapshot.closed {
            return Delivery::Closed;
        }
        if let Some(error) = s.snapshot.failure {
            return Delivery::Failed(error);
        }
        let paused = s.snapshot.paused || !s.snapshot.selected;
        if self.paused != Some(paused) {
            if sink.set_paused(paused).is_err() {
                return failed(&self.shared, &mut s);
            }
            self.paused = Some(paused);
        }
        if paused {
            return Delivery::Paused;
        }
        let Some(block) = s.queue.front_mut() else {
            return if s.snapshot.ended {
                Delivery::End
            } else {
                Delivery::Idle
            };
        };
        if self.layout != Some(block.layout) {
            if !matches!(sink.configure(block.layout, 48000), Ok(true)) {
                return failed(&self.shared, &mut s);
            }
            self.layout = Some(block.layout);
        }
        let channels = block.layout.channels();
        let pcm = &block.pcm[block.offset * channels..block.frames * channels];
        let result = sink.write(block.first + block.offset as u64, pcm);
        match result {
            Ok(n) if n <= block.frames - block.offset => {
                block.offset += n;
                if block.offset == block.frames {
                    let block = s.queue.pop_front().unwrap();
                    s.free.push(block);
                    s.snapshot.buffered_packets = s.queue.len();
                    self.shared.wake.notify_all();
                }
                if n == 0 {
                    Delivery::Idle
                } else {
                    Delivery::Samples(n)
                }
            }
            _ => failed(&self.shared, &mut s),
        }
    }
}
fn failed(shared: &Shared, s: &mut State) -> Delivery {
    s.fail(Failure::Sink);
    shared.wake.notify_all();
    Delivery::Failed(Failure::Sink)
}
