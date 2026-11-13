//! Explicit, blocking preparation on the owning stream's one immutable reader.
//! Workers receive bounded owned bytes, never a reopened URL/file or live reader.
mod scan;
#[cfg(test)]
mod tests;
mod worker;
use crate::{Cancellation, Error, Mp4Stream, Result, SeekPlan, State};
use baka_dtsx_core::{
    CaptureCheckpoint, CaptureDecoder, PcmCheckpoint, ReplayLimiter, SessionError,
};
use std::{
    io::{Read, Seek},
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    thread,
    time::Instant,
};

const DIRECT_PACKETS: usize = 256;
const MAX_SCAN_BYTES: usize = 8 * 1024 * 1024;

#[derive(Debug, Clone, Copy)]
pub struct CertifiedSeekOptions {
    pub workers: usize,
    /// None chooses ceil(prefix/workers), clamped to 32..2048 packets.
    pub chunk_packets: Option<usize>,
    pub warmup_packets: usize,
    /// Aggregate compressed bytes held by all outstanding jobs. Not total RSS.
    pub compressed_budget_bytes: usize,
}
impl Default for CertifiedSeekOptions {
    fn default() -> Self {
        Self {
            workers: 8,
            chunk_packets: None,
            warmup_packets: 32,
            compressed_budget_bytes: 8 * 1024 * 1024,
        }
    }
}
impl CertifiedSeekOptions {
    pub(crate) fn validate(self) -> Result<()> {
        if !(1..=8).contains(&self.workers)
            || self
                .chunk_packets
                .is_some_and(|n| !(32..=2048).contains(&n))
            || !(1..=1024).contains(&self.warmup_packets)
            || !(1024..=16 * 1024 * 1024).contains(&self.compressed_budget_bytes)
        {
            return Err(Error::InvalidOptions(
                "certified seek budget/workers/chunk/warmup",
            ));
        }
        Ok(())
    }
}
#[derive(Debug, Clone, Default)]
pub struct ReconstructionStats {
    pub reconstructed_packets: usize,
    pub certified_segments: usize,
    pub fallback_segments: usize,
    pub fallback_packets: usize,
    pub decoded_packets_including_preroll: usize,
    pub maximum_workers: usize,
    pub compressed_high_water_bytes: usize,
    pub scan_metadata_bytes: usize,
    pub summary_and_checkpoint_bound_bytes: usize,
    pub scan_ns: u128,
    pub reconstruction_ns: u128,
    pub limiter_ns: u128,
    pub budget_fallback: bool,
}
#[derive(Debug, Clone)]
pub struct PreparedSeek {
    pub plan: SeekPlan,
    pub stats: ReconstructionStats,
}
#[derive(Clone)]
struct Stop {
    source: Cancellation,
    workers: Arc<AtomicBool>,
}
impl Stop {
    fn check(&self) -> Result<()> {
        self.source.check()?;
        if self.workers.load(Ordering::Acquire) {
            Err(Error::Cancelled)
        } else {
            Ok(())
        }
    }
}
struct CancelOnError {
    stop: Stop,
    armed: bool,
}
impl Drop for CancelOnError {
    fn drop(&mut self) {
        if self.armed {
            self.stop.workers.store(true, Ordering::Release);
        }
    }
}
fn decode_error(e: baka_dtsx_core::PcmError) -> Error {
    Error::Core(SessionError::Decode(e))
}

impl<R: Read + Seek> Mp4Stream<R> {
    /// Explicit blocking seek preparation; unlike seek_to_sample this may read
    /// the prefix and run bounded workers. Use the playback worker, not the UI.
    /// All work is scoped to this borrowed stream/source generation. Workers
    /// are joined before returning and no transferable result is exposed.
    /// Small/warm seeks and inputs exceeding preparation budgets retain normal
    /// on-demand sequential preroll. No caller PCM is published here.
    pub fn prepare_seek_to_sample(
        &mut self,
        sample: u64,
        options: CertifiedSeekOptions,
    ) -> Result<PreparedSeek> {
        options.validate()?;
        let plan = self.seek_to_sample(sample)?;
        let mut result = PreparedSeek {
            plan,
            stats: ReconstructionStats::default(),
        };
        // The certified reconstruction workers include the stereo limiter.
        // Native output uses ordinary checkpoint/preroll seeks, never adopts
        // stereo state or changes the requested output format.
        if self.output_layout() != crate::OutputLayout::Stereo
            || !plan.starts_at_origin
            || plan.packets_to_decode <= DIRECT_PACKETS
        {
            return Ok(result);
        }
        let count = (plan
            .decoder_sample
            .ok_or(Error::Invariant("missing seek clock"))?
            / 1024) as usize;
        if count <= DIRECT_PACKETS {
            return Ok(result);
        }
        let prepared = self.reconstruct_prefix(count, options, &mut result.stats);
        // Cancellation wins even if a blocking reader reported a different error.
        let prepared = self.cancellation.check().and(prepared);
        match prepared {
            Ok(Some((checkpoint, input_bytes))) => {
                let restored = self.decoder.restore_reconstruction(
                    self.cache.before(0)?,
                    &checkpoint,
                    input_bytes,
                );
                if let Err(e) = restored {
                    self.invalidate(State::Failed);
                    return Err(e.into());
                }
                self.next_packet = count;
                if let Err(e) = self.cache.capture(&self.decoder, count) {
                    self.invalidate(State::Failed);
                    return Err(e);
                }
                self.available()?;
                result.plan.first_packet = Some(count);
                result.plan.packets_to_decode = 1;
                result.plan.starts_at_origin = false;
                Ok(result)
            }
            Ok(None) => Ok(result),
            Err(e) => {
                self.invalidate(if matches!(e, Error::Cancelled) {
                    State::Cancelled
                } else {
                    State::Failed
                });
                Err(e)
            }
        }
    }

    fn reconstruct_prefix(
        &mut self,
        count: usize,
        options: CertifiedSeekOptions,
        stats: &mut ReconstructionStats,
    ) -> Result<Option<(PcmCheckpoint, u64)>> {
        let clock = Instant::now();
        let metadata = count
            .checked_mul(std::mem::size_of::<scan::Packet>())
            .ok_or(Error::Allocation)?;
        if metadata > MAX_SCAN_BYTES {
            stats.budget_fallback = true;
            return Ok(None);
        }
        let chunk = options
            .chunk_packets
            .unwrap_or(count.div_ceil(options.workers).clamp(32, 2048));
        let scan = scan::read(
            &mut self.source,
            &self.index,
            count,
            &mut self.input,
            &self.cancellation,
        )?;
        stats.scan_ns = clock.elapsed().as_nanos();
        stats.scan_metadata_bytes = metadata;
        let lanes = options.workers.min(count.div_ceil(chunk));
        // Preflight all jobs before launching: oversized compressed work falls
        // back to ordinary single-packet polling, never whole-track allocation.
        for start in (0..count).step_by(chunk) {
            self.cancellation.check()?;
            let job = scan.job(start, (start + chunk).min(count), options.warmup_packets);
            if worker::Job::bytes(&self.index, &job)? > options.compressed_budget_bytes / lanes {
                stats.budget_fallback = true;
                return Ok(None);
            }
        }
        stats.summary_and_checkpoint_bound_bytes =
            lanes * chunk * std::mem::size_of::<baka_dtsx_core::LimiterSummary>()
                + (2 * lanes + 1) * CaptureCheckpoint::maximum_storage_bytes();
        let stop = Stop {
            source: self.cancellation.clone(),
            workers: Arc::new(AtomicBool::new(false)),
        };
        let mut anchor = CaptureDecoder::at_sync(0, 0)
            .checkpoint()
            .map_err(decode_error)?;
        let mut limiter = ReplayLimiter::default();
        for batch in (0..count).step_by(lanes * chunk) {
            thread::scope(|scope| -> Result<()> {
                let mut guard = CancelOnError {
                    stop: stop.clone(),
                    armed: true,
                };
                let mut handles = Vec::with_capacity(lanes);
                let mut bytes = 0;
                for start in (batch..(batch + lanes * chunk).min(count)).step_by(chunk) {
                    stop.check()?;
                    let span = scan.job(start, (start + chunk).min(count), options.warmup_packets);
                    let job =
                        worker::Job::load(&mut self.source, &self.index, span, &self.cancellation)?;
                    bytes += job.data.len();
                    let token = stop.clone();
                    handles.push(
                        thread::Builder::new()
                            .name("dtsx-seek".into())
                            .spawn_scoped(scope, move || worker::attempt(job, &token))
                            .map_err(|_| Error::Invariant("seek worker spawn failed"))?,
                    );
                }
                stats.maximum_workers = stats.maximum_workers.max(handles.len());
                stats.compressed_high_water_bytes = stats.compressed_high_water_bytes.max(bytes);
                for handle in handles {
                    stop.check()?;
                    let attempt = handle
                        .join()
                        .map_err(|_| Error::Invariant("seek worker panicked"))?;
                    stats.decoded_packets_including_preroll += attempt.decoded;
                    let segment = match attempt.segment {
                        Ok(s) if anchor.same_history(&s.initial) => {
                            stats.certified_segments += 1;
                            s
                        }
                        rejected => {
                            drop(rejected);
                            stop.check()?;
                            stats.fallback_segments += 1;
                            let count = attempt.job.span.end - attempt.job.span.start;
                            stats.fallback_packets += count;
                            stats.decoded_packets_including_preroll += count;
                            worker::retry(&attempt.job, &anchor, &stop)?
                        }
                    };
                    stop.check()?;
                    let started = Instant::now();
                    for summary in &segment.summaries {
                        stop.check()?;
                        limiter.advance(summary);
                    }
                    stats.limiter_ns += started.elapsed().as_nanos();
                    anchor = segment.final_state;
                }
                guard.armed = false;
                Ok(())
            })?;
        }
        stop.check()?;
        let checkpoint = anchor
            .resume(limiter)
            .map_err(decode_error)?
            .checkpoint()
            .map_err(decode_error)?;
        if checkpoint.frame_index() != count as u64 {
            return Err(Error::Invariant("reconstructed packet clock"));
        }
        stats.reconstructed_packets = count;
        stats.reconstruction_ns = clock.elapsed().as_nanos();
        Ok(Some((checkpoint, scan.input_bytes)))
    }
}
