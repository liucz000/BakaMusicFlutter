//! Exact integer mapping for the frozen sequential 48 kHz / 1024-sample codec.
use crate::{Error, Mp4Index, Result};
use std::ops::Range;

const RATE: u64 = 48_000;
const UNIT: u64 = 1024;

/// A seek destination in the decoder's original sample clock. This identifies
/// the target packet, not a safe restart point; complete history is still needed.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SeekTarget {
    Sample {
        decoder_sample: u64,
        packet_index: usize,
        offset_in_packet: usize,
    },
    End,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PresentationSpan {
    /// Offset/count in sample frames (L/R pairs), not interleaved scalar values.
    pub source_offset: usize,
    pub frames: usize,
    /// Zero-based position in the retained presentation sample grid.
    pub first_sample: u64,
}

/// Validated mapping with no I/O, decoder history, allocation, or delay fitting.
/// Each compressed sample must span exactly 1024 samples at 48 kHz, with no ctts
/// reordering/offset. A single normal edit selects the half-open media interval.
/// Fractional edit boundaries round up to the first PCM sample at/after them;
/// the endpoint is clamped to available PCM (movie duration often rounds up).
/// Presentation sample zero is the first retained PCM sample, so a fractional
/// start is quantized once by less than one sample, never repeatedly per packet.
/// Does not apply undocumented priming/padding or invent a filter tail.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PcmTimeline {
    source_samples: u64,
    first: u64,
    end: u64,
}
impl PcmTimeline {
    pub fn from_index(index: &Mp4Index) -> Result<Self> {
        if index.timescale == 0 || index.movie_timescale == 0 {
            return Err(Error::Invalid("zero timeline timescale"));
        }
        if index.sample_rate_hz != RATE as u32
            || index.config.sample_rate_hz != RATE as u32
            || index.config.frame_duration_ticks != UNIT as u32
            || index.config.profile != 2
        {
            return Err(Error::Unsupported("PCM timeline codec configuration"));
        }
        let count =
            u64::try_from(index.samples().len()).map_err(|_| Error::Limit("PCM sample count"))?;
        let source_samples = count
            .checked_mul(UNIT)
            .ok_or(Error::Limit("PCM duration"))?;
        if source_samples == 0 {
            return Err(Error::Invalid("empty PCM timeline"));
        }
        let scale = u128::from(index.timescale);
        let edit_start = index.edit.map_or(0, |edit| edit.media_time);
        for (number, sample) in index.samples().iter().enumerate() {
            if u128::from(sample.dts) * u128::from(RATE)
                != number as u128 * u128::from(UNIT) * scale
                || u128::from(sample.duration) * u128::from(RATE) != u128::from(UNIT) * scale
            {
                return Err(Error::Unsupported(
                    "PCM duration differs from packet timeline",
                ));
            }
            if i128::from(sample.pts) != i128::from(sample.dts) - i128::from(edit_start) {
                return Err(Error::Unsupported("PCM composition offset/reordering"));
            }
        }
        if u128::from(index.media_duration_ticks) * u128::from(RATE)
            != u128::from(source_samples) * scale
        {
            return Err(Error::Invalid("PCM media duration mismatch"));
        }
        let (first, end) = if let Some(edit) = index.edit {
            if edit.media_time > index.media_duration_ticks {
                return Err(Error::Invalid("PCM edit outside media"));
            }
            let movie_scale = u128::from(index.movie_timescale);
            let start = u128::from(edit.media_time) * u128::from(RATE);
            let endpoint = start * movie_scale
                + u128::from(edit.duration_movie_ticks) * u128::from(RATE) * scale;
            (
                start.div_ceil(scale).min(u128::from(source_samples)) as u64,
                endpoint
                    .div_ceil(scale * movie_scale)
                    .min(u128::from(source_samples)) as u64,
            )
        } else {
            (0, source_samples)
        };
        Ok(Self {
            source_samples,
            first,
            end,
        })
    }

    pub fn source_range(&self) -> Range<u64> {
        self.first..self.end
    }
    pub fn source_sample_frames(&self) -> u64 {
        self.source_samples
    }
    pub fn sample_frames(&self) -> u64 {
        self.end - self.first
    }
    /// Floor only at the external microsecond boundary; internal clocks stay in
    /// sample frames and therefore do not accumulate packet rounding errors.
    pub fn duration_us(&self) -> u64 {
        (u128::from(self.sample_frames()) * 1_000_000 / u128::from(RATE)).min(u128::from(u64::MAX))
            as u64
    }
    /// First sample at/after the requested time, clamped to presentation EOF.
    pub fn sample_at_time_us(&self, time_us: u64) -> u64 {
        (u128::from(time_us) * u128::from(RATE))
            .div_ceil(1_000_000)
            .min(u128::from(self.sample_frames())) as u64
    }
    pub fn seek_target(&self, presentation_sample: u64) -> Result<SeekTarget> {
        if presentation_sample > self.sample_frames() {
            return Err(Error::Invalid("seek after presentation EOF"));
        }
        if presentation_sample == self.sample_frames() {
            return Ok(SeekTarget::End);
        }
        let decoder_sample = self.first + presentation_sample;
        Ok(SeekTarget::Sample {
            decoder_sample,
            packet_index: usize::try_from(decoder_sample / UNIT)
                .map_err(|_| Error::Limit("seek index"))?,
            offset_in_packet: (decoder_sample % UNIT) as usize,
        })
    }
    /// Intersect a decoder chunk with the edit interval. Validate the source
    /// range even when it is fully trimmed; arbitrary out-of-range chunks fail.
    pub fn present(&self, first_sample: u64, frames: usize) -> Result<Option<PresentationSpan>> {
        let last = first_sample
            .checked_add(u64::try_from(frames).map_err(|_| Error::Limit("PCM chunk"))?)
            .filter(|&end| end <= self.source_samples)
            .ok_or(Error::Invalid("PCM chunk outside source"))?;
        let first = first_sample.max(self.first);
        let end = last.min(self.end);
        if first >= end {
            return Ok(None);
        }
        Ok(Some(PresentationSpan {
            source_offset: usize::try_from(first - first_sample)
                .map_err(|_| Error::Limit("PCM chunk offset"))?,
            frames: usize::try_from(end - first).map_err(|_| Error::Limit("PCM chunk count"))?,
            first_sample: first - self.first,
        }))
    }
}

#[cfg(test)]
mod tests;
