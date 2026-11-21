//! Joint HPX source owned by the playback worker. One origin checkpoint; no
//! certified stereo reconstruction can adopt state into this processor chain.
use super::*;
use crate::{Pull, SeekPlan};
use baka_dtsx_container::{Mp4Index, PcmTimeline, SeekTarget};
use baka_dtsx_core::{
    ReadResult,
    hpx::{
        headphone::spatial::SpatialProcessor,
        session::{HeadphoneCheckpoint, HeadphoneSession},
    },
};

pub(super) struct Stream {
    source: Box<dyn Reader>,
    index: Mp4Index,
    timeline: PcmTimeline,
    session: Box<HeadphoneSession>,
    origin: Box<HeadphoneCheckpoint>,
    token: Cancellation,
    input: Vec<u8>,
    pcm: Box<[f32; 2048]>,
    packet: usize,
    position: u64,
    offset: usize,
    pending: usize,
}
impl Stream {
    pub(super) fn open(
        mut source: Box<dyn Reader>,
        options: StreamOptions,
        token: Cancellation,
        processor: SpatialProcessor,
        controls: &[baka_dtsx_core::hpx::session::ControlEvent],
    ) -> Result<Self, Failure> {
        let index = Mp4Index::read(
            &mut crate::source::Checked::new(&mut source, &token),
            options.index,
        )
        .map_err(|_| Failure::Index)?;
        if token.is_cancelled() {
            return Err(Failure::Prepare);
        }
        let timeline = PcmTimeline::from_index(&index).map_err(|_| Failure::Index)?;
        let mut session = Box::new(
            HeadphoneSession::with_spatial(index.max_sample_bytes(), processor)
                .map_err(|_| Failure::Prepare)?,
        );
        session
            .append_control_events(controls)
            .map_err(|_| Failure::Prepare)?;
        let origin = Box::new(session.checkpoint().map_err(|_| Failure::Prepare)?);
        Ok(Self {
            input: vec![0; index.max_sample_bytes()],
            source,
            index,
            timeline,
            session,
            origin,
            token,
            pcm: Box::new([0.; 2048]),
            packet: 0,
            position: 0,
            offset: 0,
            pending: 0,
        })
    }
    pub(super) fn timeline(&self) -> PcmTimeline {
        self.timeline
    }
    pub(super) fn seek(&mut self, target: u64) -> Result<PreparedSeek, Failure> {
        let seek = self
            .timeline
            .seek_target(target)
            .map_err(|_| Failure::Prepare)?;
        if self.token.is_cancelled() {
            return Err(Failure::Prepare);
        }
        // Restore origin even at EOF so stale pending DSP/PCM cannot survive.
        self.session
            .restore(&self.origin, self.origin.sample_position())
            .map_err(|_| Failure::Prepare)?;
        self.packet = 0;
        self.position = target;
        self.pending = 0;
        let plan = match seek {
            SeekTarget::End => SeekPlan {
                presentation_sample: target,
                decoder_sample: None,
                first_packet: None,
                packets_to_decode: 0,
                starts_at_origin: false,
            },
            SeekTarget::Sample {
                decoder_sample,
                packet_index,
                ..
            } => SeekPlan {
                presentation_sample: target,
                decoder_sample: Some(decoder_sample),
                first_packet: Some(0),
                packets_to_decode: packet_index + 1,
                starts_at_origin: true,
            },
        };
        Ok(PreparedSeek {
            plan,
            stats: Default::default(),
        })
    }
    pub(super) fn poll_into(&mut self, output: &mut [f32]) -> Result<Pull, Failure> {
        if self.token.is_cancelled() {
            return Err(Failure::Decode);
        }
        if self.position == self.timeline.sample_frames() {
            return Ok(Pull::End);
        }
        if output.is_empty() || !output.len().is_multiple_of(2) {
            return Err(Failure::Decode);
        }
        if self.pending == 0 {
            self.decode_one()?;
        }
        if self.token.is_cancelled() {
            return Err(Failure::Decode);
        }
        if self.pending == 0 {
            return Ok(Pull::Progress);
        }
        let frames = self.pending.min(output.len() / 2);
        let end = self.position + frames as u64;
        if end == self.timeline.sample_frames() {
            self.session.finish().map_err(|_| Failure::Decode)?;
        }
        if self.token.is_cancelled() {
            return Err(Failure::Decode);
        }
        output[..frames * 2]
            .copy_from_slice(&self.pcm[self.offset * 2..(self.offset + frames) * 2]);
        let first_sample = self.position;
        self.position = end;
        self.offset += frames;
        self.pending -= frames;
        Ok(Pull::Samples {
            first_sample,
            frames,
        })
    }
    fn decode_one(&mut self) -> Result<(), Failure> {
        let packet = self.packet;
        let n = self
            .index
            .read_sample(
                &mut crate::source::Checked::new(&mut self.source, &self.token),
                packet,
                &mut self.input,
            )
            .map_err(|_| Failure::Decode)?;
        if self.token.is_cancelled() {
            return Err(Failure::Decode);
        }
        let feed = self
            .session
            .push(&self.input[..n])
            .map_err(|_| Failure::Decode)?;
        if feed.consumed != n {
            return Err(Failure::Decode);
        }
        let ReadResult::Samples(chunk) = self
            .session
            .read_into(&mut self.pcm[..])
            .map_err(|_| Failure::Decode)?
        else {
            return Err(Failure::Decode);
        };
        if chunk.frames != 1024
            || chunk.first_sample != packet as u64 * 1024
            || chunk.channels != 2
            || chunk.sample_rate_hz != 48000
        {
            return Err(Failure::Decode);
        }
        self.packet += 1;
        if let Some(span) = self
            .timeline
            .present(chunk.first_sample, chunk.frames)
            .map_err(|_| Failure::Decode)?
            && span.first_sample + span.frames as u64 > self.position
        {
            let skip = self.position.saturating_sub(span.first_sample) as usize;
            if span.first_sample + skip as u64 != self.position {
                return Err(Failure::Decode);
            }
            self.offset = span.source_offset + skip;
            self.pending = span.frames - skip;
        }
        Ok(())
    }
}
