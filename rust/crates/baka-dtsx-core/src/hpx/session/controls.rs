//! Bounded append-only source-clock automation. Checkpoints retain a cursor;
//! later appends stay available when replaying an earlier checkpoint.
use super::*;
use crate::hpx::{
    device::{DeviceControls, DeviceProfile},
    headphone::spatial::SpatialMode,
    loudness::LoudnessUpdate,
};
use std::sync::Arc;

pub const MAX_CONTROL_EVENTS: usize = 4096;

#[derive(Debug, Clone)]
pub enum Control {
    DeviceControls(DeviceControls),
    DeviceProfile(Arc<DeviceProfile>),
    Loudness(LoudnessUpdate),
    LoudnessTargetDb(i32),
    SpatialMode(SpatialMode),
}
#[derive(Debug, Clone)]
pub struct ControlEvent {
    /// Original source PCM clock, before container trims; divisible by 1024.
    pub sample_frame: u64,
    pub control: Control,
}
impl Processor {
    pub(super) fn apply(&mut self, control: &Control) -> Result<(), super::super::Error> {
        match (self, control) {
            (Self::Fixed(p), Control::DeviceControls(v)) => p.set_device_controls(*v),
            (Self::Fixed(p), Control::DeviceProfile(v)) => p.set_device_profile(v.as_ref().clone()),
            (Self::Fixed(p), Control::Loudness(v)) => p.update_loudness(*v),
            (Self::Fixed(p), Control::LoudnessTargetDb(v)) => {
                p.update_loudness(LoudnessUpdate::TargetDb(*v))
            }
            (Self::Fixed(_), Control::SpatialMode(_)) => Err(super::super::Error::Profile),
            (Self::Spatial(p), Control::DeviceControls(v)) => p.set_device_controls(*v),
            (Self::Spatial(p), Control::DeviceProfile(v)) => {
                p.set_device_profile(v.as_ref().clone())
            }
            (Self::Spatial(p), Control::Loudness(v)) => p.update_loudness(*v),
            (Self::Spatial(p), Control::LoudnessTargetDb(v)) => p.set_loudness_target_db(*v),
            (Self::Spatial(p), Control::SpatialMode(v)) => p.select(*v),
        }
    }
}
/// Validate a complete source-clock journal against a private spatial chain.
/// Does not construct a decoder, mutate the supplied processor or retain PCM.
/// Intended for control-thread preparation before replacing a playback journal.
pub fn validate_spatial_control_events(
    processor: &SpatialProcessor,
    events: &[ControlEvent],
) -> Result<(), Error> {
    if events.len() > MAX_CONTROL_EVENTS {
        return Err(super::super::Error::Profile.into());
    }
    validate_order(events, 0)?;
    let mut trial = Processor::Spatial(Box::new(processor.clone()));
    for event in events {
        trial.apply(&event.control)?;
    }
    Ok(())
}
fn validate_order(events: &[ControlEvent], mut last: u64) -> Result<(), Error> {
    for event in events {
        if !event.sample_frame.is_multiple_of(1024) || event.sample_frame < last {
            return Err(super::super::Error::Profile.into());
        }
        last = event.sample_frame;
    }
    Ok(())
}
impl HeadphoneSession {
    /// Append ordered controls at source packet boundaries, before feeding input.
    /// Equal timestamps execute in append order. The entire batch is validated
    /// on a private chain before committing; queued PCM and history are untouched.
    /// Appends may not precede existing future automation. Branch replacement is
    /// not implicit. Model/validation preparation may allocate outside playback.
    /// reset/cancel clear the source journal and invalidate its checkpoints,
    /// retaining the currently applied controls and cancelling an unapplied fade.
    pub fn append_control_events(&mut self, events: &[ControlEvent]) -> Result<(), Error> {
        self.available()?;
        if self.state() != SessionState::Accepting {
            return Err(SessionError::InputClosed.into());
        }
        if self.offset != 1024
            || self.decoder.pending_sample_frames() != 0
            || self.decoder.buffered_input_bytes() != 0
        {
            return Err(SessionError::Busy.into());
        }
        if events.len() > MAX_CONTROL_EVENTS.saturating_sub(self.events.len()) {
            return Err(super::super::Error::Profile.into());
        }
        let last = self
            .events
            .last()
            .map_or(self.decoder.decoded_sample_position(), |e| {
                e.sample_frame.max(self.decoder.decoded_sample_position())
            });
        validate_order(events, last)?;
        let mut trial = self.processor.clone();
        for event in self.events[self.event_index..].iter().chain(events) {
            trial.apply(&event.control)?;
        }
        self.events
            .try_reserve(events.len())
            .map_err(|_| SessionError::Allocation)?;
        self.events.extend_from_slice(events);
        Ok(())
    }
    pub(super) fn apply_events(&mut self, frame: u64) -> Result<(), Error> {
        while let Some(event) = self.events.get(self.event_index) {
            if event.sample_frame > frame {
                break;
            }
            if event.sample_frame < frame {
                return Err(SessionError::CounterOverflow.into());
            }
            self.processor.apply(&event.control)?;
            self.event_index += 1;
        }
        Ok(())
    }
}
