//! Integrated headphone stages at matching 44.1/48 kHz component rates.
//! Caller supplies all models and controls. This does not interpret QQ YAML or
//! embed room/headphone model data.
use super::{
    BLOCK_FRAMES, Error, MAX_INPUT_FRAMES,
    aeq::{AeqProcessor, AeqProfile},
    bounded,
    device::{DeviceControls, DeviceProcessor, DeviceProfile},
    geq::{GeqControls, GeqProcessor},
    ildetect::IlDetectProcessor,
    limiter::LimiterProcessor,
    loudness::{LoudnessProcessor, LoudnessUpdate},
    mbhl::{MbhlProcessor, MbhlProfile, StereoBalance},
    room::{RoomControls, RoomProcessor, RoomProfile},
    upmix::UpmixProcessor,
};
use crate::OutputLayout;

pub mod rate96;
#[cfg(test)]
mod rates_tests;
#[cfg(test)]
mod runtime_dynamics_tests;
pub mod spatial;
#[cfg(test)]
mod tests;

/// Fixed 256-frame processing in SDK order. No buffering adapter is inserted.
/// Configuration matches the multichannel Headphone Default topology when the
/// caller supplies its SD2/Focus/AEQ/limiter controls and bypasses device EQ.
/// Clone captures every DSP history; reset retains configuration and clears it.
#[derive(Debug, Clone)]
pub struct HeadphoneProcessor {
    upmix: Option<Box<UpmixProcessor>>,
    upmix_enabled: bool,
    ildetect: Option<Box<IlDetectProcessor>>,
    loudness: Option<Box<LoudnessProcessor>>,
    room: RoomProcessor,
    device: Option<DeviceProcessor>,
    geq: Option<GeqProcessor>,
    aeq: AeqProcessor,
    limiter: Dynamics,
}
#[derive(Debug, Clone)]
enum Dynamics {
    Single(Box<LimiterProcessor>, StereoBalance),
    Mbhl(Box<MbhlProcessor>),
}
impl Dynamics {
    fn sample_rate(&self) -> u32 {
        match self {
            Self::Single(p, _) => p.sample_rate(),
            Self::Mbhl(p) => p.sample_rate(),
        }
    }
    fn latency_frames(&self) -> usize {
        match self {
            Self::Single(p, _) => p.latency_frames(),
            Self::Mbhl(p) => p.latency_frames(),
        }
    }
    fn reset(&mut self) {
        match self {
            Self::Single(p, balance) => {
                p.reset();
                balance.reset();
            }
            Self::Mbhl(p) => p.reset(),
        }
    }
    fn process_validated(&mut self, pcm: &mut [f32]) {
        match self {
            Self::Single(p, balance) => {
                p.process_validated(pcm);
                balance.process_validated(pcm);
            }
            Self::Mbhl(p) => p.process_validated(pcm),
        }
    }
    #[cfg(test)]
    fn process_in_place(&mut self, pcm: &mut [f32]) -> Result<usize, Error> {
        match self {
            Self::Single(p, balance) => {
                let n = p.process_in_place(pcm)?;
                balance.process_in_place(pcm)?;
                Ok(n)
            }
            Self::Mbhl(p) => p.process_in_place(pcm),
        }
    }
    fn set_balance(&mut self, value: i32) -> Result<(), Error> {
        match self {
            Self::Single(_, balance) => balance.set_balance(value),
            Self::Mbhl(p) => p.set_balance(value),
        }
    }
}
impl HeadphoneProcessor {
    pub fn new(
        room: RoomProcessor,
        device: Option<DeviceProcessor>,
        aeq: AeqProcessor,
        limiter: LimiterProcessor,
    ) -> Self {
        let balance = StereoBalance::with_sample_rate(0, limiter.sample_rate()).unwrap();
        Self {
            upmix: None,
            upmix_enabled: false,
            ildetect: None,
            loudness: None,
            room,
            device,
            geq: None,
            aeq,
            limiter: Dynamics::Single(Box::new(limiter), balance),
        }
    }
    /// Full MBHL topology, including optional three-band processing. All
    /// buffering, checkpoint and reset semantics remain shared with `new`.
    pub fn with_mbhl(
        room: RoomProcessor,
        device: Option<DeviceProcessor>,
        aeq: AeqProcessor,
        mbhl: MbhlProcessor,
    ) -> Self {
        Self {
            upmix: None,
            upmix_enabled: false,
            ildetect: None,
            loudness: None,
            room,
            device,
            geq: None,
            aeq,
            limiter: Dynamics::Mbhl(Box::new(mbhl)),
        }
    }
    /// Add MF stereo upmix before a six-channel room. Its 64-frame processing
    /// cadence and all history are included in clone/reset and session snapshots.
    pub fn with_upmix(mut self, upmix: UpmixProcessor) -> Result<Self, Error> {
        if self.room.input_layout() != OutputLayout::Surround51
            || upmix.sample_rate() != self.sample_rate()
            || self.ildetect.is_some()
            || self.upmix.is_some()
            || self
                .loudness
                .as_ref()
                .is_some_and(|p| p.input_layout() != OutputLayout::Stereo)
        {
            return Err(Error::Profile);
        }
        self.upmix = Some(Box::new(upmix));
        self.upmix_enabled = true;
        Ok(self)
    }
    /// Prepare a stereo chain for later MF activation. The current stereo
    /// route remains active; the same MF and room histories survive switching.
    pub fn with_stereo_upmix(mut self, upmix: UpmixProcessor) -> Result<Self, Error> {
        if self.room.input_layout() != OutputLayout::Stereo
            || upmix.sample_rate() != self.sample_rate()
            || self.ildetect.is_some()
            || self.upmix.is_some()
        {
            return Err(Error::Profile);
        }
        self.upmix = Some(Box::new(upmix));
        Ok(self)
    }
    /// Change stereo/MF routing without rebuilding the prepared processors.
    /// External input remains stereo. Disabled MF keeps all its histories.
    pub fn set_upmix_enabled(&mut self, enabled: bool) -> Result<(), Error> {
        if self.upmix.is_none() {
            return Err(Error::Profile);
        }
        self.room.set_input_layout(if enabled {
            OutputLayout::Surround51
        } else {
            OutputLayout::Stereo
        })?;
        self.upmix_enabled = enabled;
        Ok(())
    }
    /// Select a model and stereo/MF route as one validated operation. Models
    /// for Front/Wide need not support the previous six-channel route.
    pub fn set_upmix_room_profile(
        &mut self,
        enabled: bool,
        profile: RoomProfile,
    ) -> Result<(), Error> {
        if self.upmix.is_none() {
            return Err(Error::Profile);
        }
        self.room.set_profile_and_layout(
            profile,
            if enabled {
                OutputLayout::Surround51
            } else {
                OutputLayout::Stereo
            },
        )?;
        self.upmix_enabled = enabled;
        Ok(())
    }
    /// Adaptive six-channel MF mixing before a six-channel room. This is an
    /// explicit control variation, not the named stereo Headphone Upmix preset.
    pub fn with_ildetect(mut self, ildetect: IlDetectProcessor) -> Result<Self, Error> {
        if self.room.input_layout() != OutputLayout::Surround51
            || ildetect.sample_rate() != self.sample_rate()
            || self.upmix.is_some()
            || self.ildetect.is_some()
        {
            return Err(Error::Profile);
        }
        self.ildetect = Some(Box::new(ildetect));
        Ok(self)
    }
    pub fn input_layout(&self) -> OutputLayout {
        if self.upmix.is_some() {
            OutputLayout::Stereo
        } else {
            self.room.input_layout()
        }
    }
    /// Signed stereo balance, applied after dynamics at the next processing
    /// boundary. Initial values are immediate; later changes ramp over 480 frames.
    pub fn set_balance(&mut self, value: i32) -> Result<(), Error> {
        self.limiter.set_balance(value)
    }
    /// Change peak reduction on an MBHL processor with attached peak profile.
    pub fn set_peak_mode(&mut self, mode: u32) -> Result<(), Error> {
        match &mut self.limiter {
            Dynamics::Mbhl(p) => p.set_peak_mode(mode),
            Dynamics::Single(_, _) => Err(Error::Profile),
        }
    }
    /// Insert stereo GEQ after room/device and before AEQ/dynamics.
    pub fn with_geq(mut self, geq: GeqProcessor) -> Result<Self, Error> {
        if self.geq.is_some() || geq.sample_rate() != self.sample_rate() {
            return Err(Error::Profile);
        }
        self.geq = Some(geq);
        Ok(self)
    }
    /// Apply validated controls without discarding EQ history.
    pub fn set_geq_controls(&mut self, controls: GeqControls) -> Result<(), Error> {
        self.geq
            .as_mut()
            .ok_or(Error::Profile)?
            .set_controls(controls);
        Ok(())
    }
    pub fn set_device_controls(&mut self, controls: DeviceControls) -> Result<(), Error> {
        self.device
            .as_mut()
            .ok_or(Error::Profile)?
            .set_controls(controls);
        Ok(())
    }
    pub fn set_room_controls(&mut self, controls: RoomControls) {
        self.room.set_controls(controls);
    }
    pub fn set_room_profile(&mut self, profile: RoomProfile) -> Result<(), Error> {
        self.room.set_profile(profile)
    }
    /// Apply same-rate application EQ without changing any DSP history.
    pub fn set_aeq_profile(&mut self, profile: AeqProfile) -> Result<(), Error> {
        self.aeq.set_profile(profile)
    }
    /// Refresh prepared dynamics controls without replacing the processor.
    pub fn set_mbhl_profile(&mut self, profile: MbhlProfile) -> Result<(), Error> {
        match &mut self.limiter {
            Dynamics::Mbhl(p) => p.set_profile(profile),
            Dynamics::Single(_, _) => Err(Error::Profile),
        }
    }
    /// Keep filter histories and clear only the model's delay histories.
    pub fn set_device_profile(&mut self, profile: DeviceProfile) -> Result<(), Error> {
        if profile.sample_rate() != self.sample_rate() {
            return Err(Error::Profile);
        }
        self.device
            .as_mut()
            .ok_or(Error::Profile)?
            .set_profile(profile)
    }
    /// Add loudness control before stereo MF upmix, or after six-channel
    /// ILDetect. Attach stereo upmix before attaching its loudness processor.
    pub fn with_loudness(mut self, loudness: LoudnessProcessor) -> Result<Self, Error> {
        if self.loudness.is_some()
            || loudness.input_layout() != self.input_layout()
            || loudness.sample_rate() != self.sample_rate()
        {
            return Err(Error::Profile);
        }
        self.loudness = Some(Box::new(loudness));
        Ok(self)
    }
    pub fn update_loudness(&mut self, update: LoudnessUpdate) -> Result<(), Error> {
        self.loudness.as_mut().ok_or(Error::Profile)?.update(update)
    }
    /// Loudness and limiter lookahead. Room and per-ear acoustic response delays remain
    /// in the supplied models; the native decoder's delay is accounted separately.
    pub fn latency_frames(&self) -> usize {
        self.limiter.latency_frames() + self.loudness.as_ref().map_or(0, |p| p.latency_frames())
    }
    pub fn reset(&mut self) {
        if let Some(loudness) = &mut self.loudness {
            loudness.reset();
        }
        if let Some(ildetect) = &mut self.ildetect {
            ildetect.reset();
        }
        if let Some(upmix) = &mut self.upmix {
            upmix.reset();
        }
        self.room.reset();
        if let Some(device) = &mut self.device {
            device.reset();
        }
        self.aeq.reset();
        if let Some(geq) = &mut self.geq {
            geq.reset();
        }
        self.limiter.reset();
    }
    /// Native interleaved speaker input to interleaved L/R, exactly 256 frames.
    /// Invalid input leaves both state and output intact; suffixes stay untouched.
    pub fn process_into(&mut self, input: &[f32], output: &mut [f32]) -> Result<usize, Error> {
        self.validate_rate()?;
        if input.len() != BLOCK_FRAMES * self.input_layout().channels()
            || output.len() < BLOCK_FRAMES * 2
        {
            return Err(Error::Buffer);
        }
        if !bounded(input) {
            return Err(Error::Samples);
        }
        self.process_validated(input, &mut output[..BLOCK_FRAMES * 2]);
        Ok(BLOCK_FRAMES)
    }
    pub fn sample_rate(&self) -> u32 {
        self.room.sample_rate()
    }
    pub(super) fn validate_rate(&self) -> Result<(), Error> {
        self.validate_low_rate(self.sample_rate())?;
        if self.limiter.sample_rate() != self.sample_rate() {
            return Err(Error::Profile);
        }
        Ok(())
    }
    fn validate_low_rate(&self, rate: u32) -> Result<(), Error> {
        if !matches!(rate, 44100 | 48000)
            || self.room.sample_rate() != rate
            || self.aeq.sample_rate() != rate
            || self.upmix.as_ref().is_some_and(|p| p.sample_rate() != rate)
            || self
                .ildetect
                .as_ref()
                .is_some_and(|p| p.sample_rate() != rate)
            || self
                .loudness
                .as_ref()
                .is_some_and(|p| p.sample_rate() != rate)
            || self
                .device
                .as_ref()
                .is_some_and(|p| p.sample_rate() != rate)
            || self.geq.as_ref().is_some_and(|p| p.sample_rate() != rate)
        {
            return Err(Error::Profile);
        }
        Ok(())
    }
    fn process_validated(&mut self, input: &[f32], output: &mut [f32]) {
        self.process_low_band(input, output);
        for block in output.as_chunks_mut::<{ 32 * 2 }>().0.iter_mut() {
            self.limiter.process_validated(block);
        }
    }
    fn process_low_band(&mut self, input: &[f32], output: &mut [f32]) {
        if let Some(upmix) = &mut self.upmix {
            let mut stereo = [0.; BLOCK_FRAMES * 2];
            stereo.copy_from_slice(input);
            if let Some(loudness) = &mut self.loudness {
                loudness.process_validated(&mut stereo);
            }
            // APP removes stereo ILDetect/MF from the chain when room rendering
            // is disabled/discarded. Keep its history frozen for later resume.
            if !self
                .room
                .process_bypass(&stereo, OutputLayout::Stereo, output)
            {
                if self.upmix_enabled {
                    let mut native = [0.; BLOCK_FRAMES * 6];
                    for (src, dst) in stereo
                        .as_chunks::<{ 64 * 2 }>()
                        .0
                        .iter()
                        .zip(native.as_chunks_mut::<{ 64 * 6 }>().0.iter_mut())
                    {
                        upmix.process_validated(src, dst);
                    }
                    self.room.process_validated(&native, output);
                } else {
                    self.room.process_validated(&stereo, output);
                }
            }
        } else if let Some(ildetect) = &mut self.ildetect {
            let mut native = [0.; BLOCK_FRAMES * 6];
            for (src, dst) in input
                .as_chunks::<{ 64 * 6 }>()
                .0
                .iter()
                .zip(native.as_chunks_mut::<{ 64 * 6 }>().0.iter_mut())
            {
                ildetect.process_validated(src, dst);
            }
            if let Some(loudness) = &mut self.loudness {
                loudness.process_validated(&mut native);
            }
            self.room.process_validated(&native, output);
        } else if let Some(loudness) = &mut self.loudness {
            let mut native = [0.; BLOCK_FRAMES * 10];
            let native = &mut native[..input.len()];
            native.copy_from_slice(input);
            loudness.process_validated(native);
            self.room.process_validated(native, output);
        } else {
            self.room.process_validated(input, output);
        }
        if let Some(device) = &mut self.device {
            device.process_validated(output);
        }
        // APP's wrappers subdivide a 256-frame room block: AEQ uses 64,
        // MBHL uses 32. Tiny-state cleanup depends on these exact boundaries.
        for block in output.as_chunks_mut::<{ 64 * 2 }>().0.iter_mut() {
            if let Some(geq) = &mut self.geq {
                geq.process_validated(block);
            }
            self.aeq.process_validated(block);
        }
    }
}

/// Arbitrary whole-frame chunks of 1..=1024 frames with fixed 256-frame buffering.
/// Filtering always uses 256-frame blocks, including denormal-state cleanup.
/// After explicit tail silence, finish/drain emits the adapter and limiter delay.
/// It does not infer when an infinite room/EQ response becomes inaudible.
/// Processing, reset and draining allocate no heap memory. Clone also preserves
/// partial input/output and EOF state; checkpoint it together with the decoder,
/// source identity/position and output clock when seeking.
#[derive(Debug, Clone)]
pub struct HeadphoneRenderer {
    processor: HeadphoneProcessor,
    input: Vec<f32>,
    pending: [f32; BLOCK_FRAMES * 2],
    position: usize,
    has_input: bool,
    remaining: Option<usize>,
}
impl HeadphoneRenderer {
    pub fn sample_rate(&self) -> u32 {
        self.processor.sample_rate()
    }
    pub fn new(processor: HeadphoneProcessor) -> Self {
        Self {
            input: vec![0.; processor.input_layout().channels() * BLOCK_FRAMES],
            processor,
            pending: [0.; BLOCK_FRAMES * 2],
            position: 0,
            has_input: false,
            remaining: None,
        }
    }
    pub fn input_layout(&self) -> OutputLayout {
        self.processor.input_layout()
    }
    pub fn latency_frames(&self) -> usize {
        BLOCK_FRAMES + self.processor.latency_frames()
    }
    /// Change balance only between complete 256-frame input blocks. Already
    /// buffered output keeps its original controls. Rejects partial blocks and EOF.
    pub fn set_balance(&mut self, value: i32) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        self.processor.set_balance(value)
    }
    /// Apply peak mode only at complete 256-frame input boundaries.
    pub fn set_peak_mode(&mut self, mode: u32) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        self.processor.set_peak_mode(mode)
    }
    /// Change GEQ only at complete input blocks; queued output keeps its old controls.
    pub fn set_geq_controls(&mut self, controls: GeqControls) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        self.processor.set_geq_controls(controls)
    }
    pub fn set_device_controls(&mut self, controls: DeviceControls) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        self.processor.set_device_controls(controls)
    }
    pub fn set_room_controls(&mut self, controls: RoomControls) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        self.processor.set_room_controls(controls);
        Ok(())
    }
    pub fn set_room_profile(&mut self, profile: RoomProfile) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        self.processor.set_room_profile(profile)
    }
    pub fn update_loudness(&mut self, update: LoudnessUpdate) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        self.processor.update_loudness(update)
    }
    /// Apply at a 256-frame input boundary, keeping queued output unchanged.
    pub fn set_aeq_profile(&mut self, profile: AeqProfile) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        self.processor.set_aeq_profile(profile)
    }
    /// Apply at a complete input block, preserving queued PCM.
    pub fn set_mbhl_profile(&mut self, profile: MbhlProfile) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        self.processor.set_mbhl_profile(profile)
    }
    pub fn set_upmix_enabled(&mut self, enabled: bool) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        self.processor.set_upmix_enabled(enabled)
    }
    pub fn set_upmix_room_profile(
        &mut self,
        enabled: bool,
        profile: RoomProfile,
    ) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        self.processor.set_upmix_room_profile(enabled, profile)
    }
    pub fn set_device_profile(&mut self, profile: DeviceProfile) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        self.processor.set_device_profile(profile)
    }
    pub fn reset(&mut self) {
        self.processor.reset();
        self.input.fill(0.);
        self.pending.fill(0.);
        self.position = 0;
        self.has_input = false;
        self.remaining = None;
    }
    pub fn process_into(&mut self, input: &[f32], output: &mut [f32]) -> Result<usize, Error> {
        self.processor.validate_rate()?;
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        let channels = self.input_layout().channels();
        let frames = input.len() / channels;
        if !input.len().is_multiple_of(channels)
            || !(1..=MAX_INPUT_FRAMES).contains(&frames)
            || output.len() < frames * 2
        {
            return Err(Error::Buffer);
        }
        if !bounded(input) {
            return Err(Error::Samples);
        }
        for (src, dst) in input
            .chunks_exact(channels)
            .zip(output.as_chunks_mut::<2>().0.iter_mut())
        {
            self.advance(Some(src), dst);
        }
        self.has_input = true;
        Ok(frames)
    }
    /// Idempotent EOF declaration. Empty streams emit no synthetic tail.
    pub fn finish(&mut self) {
        if self.remaining.is_none() {
            self.remaining = Some(if self.has_input {
                self.latency_frames()
            } else {
                0
            });
        }
    }
    pub fn drain_into(&mut self, output: &mut [f32]) -> Result<usize, Error> {
        self.processor.validate_rate()?;
        let remaining = self.remaining.ok_or(Error::Finished)?;
        if remaining == 0 {
            return Ok(0);
        }
        if output.len() < 2 || !output.len().is_multiple_of(2) {
            return Err(Error::Buffer);
        }
        let frames = remaining.min(output.len() / 2).min(MAX_INPUT_FRAMES);
        for dst in output[..frames * 2].as_chunks_mut::<2>().0.iter_mut() {
            self.advance(None, dst);
        }
        self.remaining = Some(remaining - frames);
        Ok(frames)
    }
    fn advance(&mut self, src: Option<&[f32]>, dst: &mut [f32]) {
        let channels = self.input_layout().channels();
        let block = &mut self.input[self.position * channels..(self.position + 1) * channels];
        if let Some(src) = src {
            block.copy_from_slice(src);
        } else {
            block.fill(0.);
        }
        dst.copy_from_slice(&self.pending[self.position * 2..self.position * 2 + 2]);
        self.position += 1;
        if self.position == BLOCK_FRAMES {
            self.processor
                .process_validated(&self.input, &mut self.pending);
            self.position = 0;
        }
    }
}
