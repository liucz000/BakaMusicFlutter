use crate::{Error, Result};
use baka_dtsx_core::{DecoderSession, SessionCheckpoint};

const MAX_POINTS: usize = 128;
pub(crate) const MAX_BUDGET: usize = 16 * 1024 * 1024;

/// Logical retained bytes exclude allocator bookkeeping; packet/PCM/source
/// buffers and the container index are accounted for separately.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CacheStats {
    pub checkpoints: usize,
    pub capacity: usize,
    pub stride_packets: usize,
    pub retained_bytes: usize,
    pub limit_bytes: usize,
    pub maximum_checkpoint_bytes: usize,
}

pub(crate) struct Checkpoints {
    points: [Option<Box<SessionCheckpoint>>; MAX_POINTS],
    capacity: usize,
    stride: usize,
    packets: usize,
    bytes: usize,
    limit: usize,
}
impl Checkpoints {
    pub(crate) const fn minimum_budget() -> usize {
        std::mem::size_of::<Self>() + std::mem::size_of::<SessionCheckpoint>()
    }
    pub(crate) fn new(session: &DecoderSession, packets: usize, limit: usize) -> Result<Self> {
        let origin = Box::new(session.checkpoint()?);
        let bytes = std::mem::size_of::<Self>() + origin.storage_bytes();
        if bytes > limit {
            return Err(Error::InvalidOptions("checkpoint budget below origin size"));
        }
        let capacity =
            (1 + (limit - bytes) / SessionCheckpoint::maximum_storage_bytes()).min(MAX_POINTS);
        let stride = if capacity > 1 {
            packets.div_ceil(capacity - 1)
        } else {
            usize::MAX
        };
        let mut points = std::array::from_fn(|_| None);
        points[0] = Some(origin);
        Ok(Self {
            points,
            capacity,
            stride,
            packets,
            bytes,
            limit,
        })
    }
    pub(crate) fn capture(&mut self, session: &DecoderSession, packet: usize) -> Result<()> {
        if packet == 0 || packet >= self.packets || !packet.is_multiple_of(self.stride) {
            return Ok(());
        }
        let slot = packet / self.stride;
        if slot >= self.capacity || self.points[slot].is_some() {
            return Ok(());
        }
        // Reserve a worst-case capture before allocating any snapshot history.
        if self.bytes + SessionCheckpoint::maximum_storage_bytes() > self.limit {
            return Err(Error::Invariant("checkpoint reservation exceeded"));
        }
        let checkpoint = Box::new(session.checkpoint()?);
        if checkpoint.packet_index() != packet as u64
            || checkpoint.storage_bytes() > SessionCheckpoint::maximum_storage_bytes()
        {
            return Err(Error::Invariant("checkpoint position/size mismatch"));
        }
        self.bytes += checkpoint.storage_bytes();
        self.points[slot] = Some(checkpoint);
        Ok(())
    }
    pub(crate) fn before(&self, sample: u64) -> Result<&SessionCheckpoint> {
        self.points
            .iter()
            .rev()
            .flatten()
            .find(|cp| cp.sample_position() <= sample)
            .map(|cp| cp.as_ref())
            .ok_or(Error::Invariant("missing source origin checkpoint"))
    }
    pub(crate) fn clear(&mut self) {
        self.points.fill_with(|| None);
        self.bytes = std::mem::size_of::<Self>();
    }
    pub(crate) fn stats(&self) -> CacheStats {
        CacheStats {
            checkpoints: self.points.iter().flatten().count(),
            capacity: self.capacity,
            stride_packets: self.stride,
            retained_bytes: self.bytes,
            limit_bytes: self.limit,
            maximum_checkpoint_bytes: SessionCheckpoint::maximum_storage_bytes(),
        }
    }
}
