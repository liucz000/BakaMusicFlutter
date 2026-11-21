//! Layout-aware spatial selection with the public 1024-frame fade.
//! All model data and tuning are supplied by the caller. Initialization validates
//! the supplied targets; multichannel accepts Default only. Selections retain
//! DSP history and update after fade-out; unsupported modes leave state intact.
use super::{
    AeqProfile, DeviceControls, DeviceProfile, Dynamics, Error, HeadphoneProcessor, LoudnessUpdate,
    MbhlProfile, OutputLayout, RoomControls, RoomProfile, bounded, rate96::Headphone96Processor,
};
use std::sync::Arc;

#[cfg(test)]
mod tests;

pub const BLOCK_FRAMES: usize = 1024;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u32)]
pub enum SpatialMode {
    Default = 0,
    Front = 1,
    Wide = 2,
    Upmix = 3,
}
impl SpatialMode {
    const ALL: [Self; 4] = [Self::Default, Self::Front, Self::Wide, Self::Upmix];
}

/// One prepared preset. Shared room indices identify the same model: selecting
/// a different preset with the same room must not clear its reverb delay.
#[derive(Clone, Debug)]
pub struct SpatialPreset {
    pub room_index: usize,
    pub room_controls: RoomControls,
    pub aeq: AeqProfile,
    pub mbhl: MbhlProfile,
}

#[derive(Clone, Debug)]
pub struct SpatialProfiles {
    rooms: Vec<RoomProfile>,
    presets: Vec<SpatialPreset>,
}
impl SpatialProfiles {
    /// Presets are ordered Default, Front, Wide, Upmix. Room count is bounded;
    /// target rates, route coverage and reserved IR capacity are checked when
    /// attaching the bank to a processor. No model or tuning is embedded here.
    pub fn new(rooms: Vec<RoomProfile>, presets: [SpatialPreset; 4]) -> Result<Self, Error> {
        Self::build(rooms, Vec::from(presets))
    }
    /// A Default-only bank, including the public multichannel configuration.
    /// Front/Wide/Upmix are stereo-only in the reference configuration and are
    /// rejected rather than mapped to another mode. No MF preparation is needed.
    pub fn default_only(rooms: Vec<RoomProfile>, preset: SpatialPreset) -> Result<Self, Error> {
        Self::build(rooms, vec![preset])
    }
    fn build(rooms: Vec<RoomProfile>, presets: Vec<SpatialPreset>) -> Result<Self, Error> {
        if rooms.is_empty()
            || rooms.len() > 16
            || presets.iter().any(|p| p.room_index >= rooms.len())
        {
            return Err(Error::Profile);
        }
        Ok(Self { rooms, presets })
    }
    fn preset(&self, mode: SpatialMode) -> &SpatialPreset {
        &self.presets[mode as usize]
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FadePhase {
    Idle,
    Out,
    In,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SpatialState {
    pub selected: SpatialMode,
    pub applied: SpatialMode,
    pub phase: FadePhase,
    pub gain: f32,
}

#[derive(Clone, Debug)]
enum Chain {
    Native(Box<HeadphoneProcessor>),
    Rate96(Box<Headphone96Processor>),
}
impl Chain {
    fn inner(&self) -> &HeadphoneProcessor {
        match self {
            Self::Native(p) => p,
            Self::Rate96(p) => &p.inner,
        }
    }
    fn inner_mut(&mut self) -> &mut HeadphoneProcessor {
        match self {
            Self::Native(p) => p,
            Self::Rate96(p) => &mut p.inner,
        }
    }
    fn rate(&self) -> u32 {
        match self {
            Self::Native(p) => p.sample_rate(),
            Self::Rate96(p) => p.sample_rate(),
        }
    }
    fn latency(&self) -> usize {
        match self {
            Self::Native(p) => p.latency_frames(),
            Self::Rate96(p) => p.latency_frames(),
        }
    }
    fn reset(&mut self) {
        match self {
            Self::Native(p) => p.reset(),
            Self::Rate96(p) => p.reset(),
        }
    }
    fn apply(
        &mut self,
        bank: &SpatialProfiles,
        mode: SpatialMode,
        change_room: bool,
        initial: bool,
    ) -> Result<(), Error> {
        let preset = bank.preset(mode);
        let upmix = mode == SpatialMode::Upmix;
        let inner = self.inner_mut();
        if inner.upmix.is_none() {
            if change_room {
                inner.set_room_profile(bank.rooms[preset.room_index].clone())?;
            }
        } else if change_room {
            inner.set_upmix_room_profile(upmix, bank.rooms[preset.room_index].clone())?;
        } else {
            inner.set_upmix_enabled(upmix)?;
        }
        inner.set_aeq_profile(preset.aeq.clone())?;
        let Dynamics::Mbhl(mbhl) = &mut inner.limiter else {
            return Err(Error::Profile);
        };
        if initial {
            mbhl.set_profile(preset.mbhl.clone())?;
        } else {
            mbhl.set_spatial_profile(preset.mbhl.clone())?;
        }
        match self {
            Self::Native(p) => p.set_room_controls(preset.room_controls),
            Self::Rate96(p) => p.set_room_controls(preset.room_controls)?,
        }
        Ok(())
    }
    fn process(&mut self, input: &[f32], output: &mut [f32]) {
        let channels = self.inner().input_layout().channels();
        match self {
            Self::Native(p) => {
                for (src, dst) in input
                    .chunks_exact(256 * channels)
                    .zip(output.as_chunks_mut::<512>().0.iter_mut())
                {
                    p.process_validated(src, dst);
                }
            }
            Self::Rate96(p) => {
                for (src, dst) in input
                    .chunks_exact(512 * channels)
                    .zip(output.as_chunks_mut::<1024>().0.iter_mut())
                {
                    p.process_validated(src, dst);
                }
            }
        }
    }
}

/// A chain with prepared MBHL is required, including sufficient
/// room IR capacity for every target. Construction clears incoming histories
/// and initializes the selected preset without a fade. 96 kHz automatic high
/// band compensation follows room controls; explicit compensation stays explicit.
/// Four-mode banks require stereo input and prepared MF; multichannel uses a
/// Default-only bank and retains its native input layout.
/// Model changes may allocate/prepare FFTs at the application boundary.
#[derive(Clone, Debug)]
pub struct SpatialProcessor {
    chain: Chain,
    profiles: Arc<SpatialProfiles>,
    state: SpatialState,
    step: f32,
    latencies: [usize; 4],
}
impl SpatialProcessor {
    pub fn new(
        processor: HeadphoneProcessor,
        profiles: SpatialProfiles,
        initial: SpatialMode,
    ) -> Result<Self, Error> {
        processor.validate_rate()?;
        Self::build(Chain::Native(Box::new(processor)), profiles, initial)
    }
    pub fn new96(
        processor: Headphone96Processor,
        profiles: SpatialProfiles,
        initial: SpatialMode,
    ) -> Result<Self, Error> {
        Self::build(Chain::Rate96(Box::new(processor)), profiles, initial)
    }
    fn build(
        mut chain: Chain,
        profiles: SpatialProfiles,
        initial: SpatialMode,
    ) -> Result<Self, Error> {
        if initial as usize >= profiles.presets.len()
            || (profiles.presets.len() == 4
                && (chain.inner().input_layout() != OutputLayout::Stereo
                    || chain.inner().upmix.is_none()))
        {
            return Err(Error::Profile);
        }
        // Validate independently before any caller-visible processor is returned.
        // Runtime selections then cannot fail after processing the fade-out block.
        let mut latencies = [0; 4];
        for mode in SpatialMode::ALL.into_iter().take(profiles.presets.len()) {
            let mut trial = chain.clone();
            trial.apply(&profiles, mode, true, true)?;
            latencies[mode as usize] = trial.inner().limiter.latency_frames();
        }
        chain.reset();
        chain.apply(&profiles, initial, true, true)?;
        chain.reset();
        let step = 1.0 / (chain.rate() as f32 * 0.025_f32).ceil();
        Ok(Self {
            chain,
            profiles: Arc::new(profiles),
            step,
            latencies,
            state: SpatialState {
                selected: initial,
                applied: initial,
                phase: FadePhase::Idle,
                gain: 1.0,
            },
        })
    }
    pub fn sample_rate(&self) -> u32 {
        self.chain.rate()
    }
    pub(in crate::hpx) fn prepare_initial(self, initial: SpatialMode) -> Result<Self, Error> {
        Self::build(self.chain, (*self.profiles).clone(), initial)
    }
    pub fn input_layout(&self) -> OutputLayout {
        self.chain.inner().input_layout()
    }
    pub fn supports_mode(&self, mode: SpatialMode) -> bool {
        (mode as usize) < self.profiles.presets.len()
    }
    pub fn latency_frames(&self) -> usize {
        self.chain.latency()
    }
    pub fn state(&self) -> SpatialState {
        self.state
    }
    fn drain_latency(&self) -> usize {
        // LC lookahead is mutable, including the compensated 96 kHz high band.
        // Cache only preset-specific dynamics, not the construction-time LC delay.
        self.chain.latency() - self.chain.inner().limiter.latency_frames()
            + self.latencies[self.state.applied as usize]
                .max(self.latencies[self.state.selected as usize])
    }
    /// Immediate correction controls; retain the spatial fade and DSP histories.
    pub fn set_device_controls(&mut self, controls: DeviceControls) -> Result<(), Error> {
        self.chain.inner_mut().set_device_controls(controls)
    }
    /// Same low-rate model replacement (48 kHz inside a 96 kHz chain).
    /// Retains filter histories and clears only the correction delay rings.
    pub fn set_device_profile(&mut self, profile: DeviceProfile) -> Result<(), Error> {
        self.chain.inner_mut().set_device_profile(profile)
    }
    /// Internal LC control; 96 kHz automatically updates high-band compensation.
    /// Use set_loudness_target_db for an application-level target.
    pub fn update_loudness(&mut self, update: LoudnessUpdate) -> Result<(), Error> {
        match &mut self.chain {
            Chain::Native(p) => p.update_loudness(update),
            Chain::Rate96(p) => p.update_loudness(update),
        }
    }
    /// Public application target; apply the 96 kHz headroom conversion once.
    pub fn set_loudness_target_db(&mut self, target: i32) -> Result<(), Error> {
        match &mut self.chain {
            Chain::Native(p) => p.update_loudness(LoudnessUpdate::TargetDb(target)),
            Chain::Rate96(p) => p.set_loudness_target_db(target),
        }
    }
    /// Repeating the pending selection is a no-op. A new selection during either
    /// fade starts fading out from the current gain, never from unity.
    /// Unsupported modes are rejected before changing the selection or fade.
    pub fn select(&mut self, mode: SpatialMode) -> Result<(), Error> {
        if !self.supports_mode(mode) {
            return Err(Error::Profile);
        }
        if self.state.selected != mode {
            self.state.selected = mode;
            self.state.phase = FadePhase::Out;
        }
        Ok(())
    }
    /// Clear histories and cancel an unapplied selection. The applied preset is
    /// retained with unity gain. Clone, instead, captures the entire transition.
    pub fn reset(&mut self) {
        self.chain.reset();
        self.state.selected = self.state.applied;
        self.state.phase = FadePhase::Idle;
        self.state.gain = 1.0;
    }
    pub fn process_into(&mut self, input: &[f32], output: &mut [f32]) -> Result<usize, Error> {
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
    fn process_validated(&mut self, input: &[f32], output: &mut [f32]) {
        self.chain.process(input, output);
        let mut apply = false;
        for frame in 0..BLOCK_FRAMES {
            match self.state.phase {
                FadePhase::Idle => break,
                FadePhase::Out if self.state.gain <= 0.0 => {
                    self.state.gain = 0.0;
                    self.state.phase = FadePhase::In;
                    output[frame * 2..].fill(0.0);
                    apply = true;
                    break;
                }
                FadePhase::In if self.state.gain >= 1.0 => {
                    self.state.gain = 1.0;
                    self.state.phase = FadePhase::Idle;
                    break;
                }
                phase => {
                    for x in &mut output[frame * 2..frame * 2 + 2] {
                        *x *= self.state.gain;
                    }
                    if phase == FadePhase::Out {
                        self.state.gain -= self.step;
                    } else {
                        self.state.gain += self.step;
                    }
                }
            }
        }
        if apply {
            let changed = self.profiles.preset(self.state.applied).room_index
                != self.profiles.preset(self.state.selected).room_index;
            self.chain
                .apply(&self.profiles, self.state.selected, changed, false)
                .expect("all spatial targets were validated during construction");
            self.state.applied = self.state.selected;
        }
    }
}

/// Arbitrary 1..1024-frame native input with 1024 frames of reported buffering.
/// Selection is accepted only at complete input-block boundaries and before
/// finish. Queued audio retains its original fade/configuration. Supply explicit
/// silence for acoustic tails; finish drains the adapter plus the larger active
/// or pending preset latency, so a pending three-band selection cannot cut it short.
#[derive(Clone, Debug)]
pub struct SpatialRenderer {
    processor: SpatialProcessor,
    input: Vec<f32>,
    pending: Box<[f32; BLOCK_FRAMES * 2]>,
    position: usize,
    has_input: bool,
    remaining: Option<usize>,
}
impl SpatialRenderer {
    pub fn new(processor: SpatialProcessor) -> Self {
        Self {
            input: vec![0.; BLOCK_FRAMES * processor.input_layout().channels()],
            processor,
            pending: Box::new([0.; BLOCK_FRAMES * 2]),
            position: 0,
            has_input: false,
            remaining: None,
        }
    }
    pub fn sample_rate(&self) -> u32 {
        self.processor.sample_rate()
    }
    pub fn input_layout(&self) -> OutputLayout {
        self.processor.input_layout()
    }
    pub fn supports_mode(&self, mode: SpatialMode) -> bool {
        self.processor.supports_mode(mode)
    }
    pub fn latency_frames(&self) -> usize {
        BLOCK_FRAMES + self.processor.latency_frames()
    }
    pub fn state(&self) -> SpatialState {
        self.processor.state()
    }
    pub fn select(&mut self, mode: SpatialMode) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.select(mode)
    }
    fn control_boundary(&self) -> Result<(), Error> {
        if self.remaining.is_some() {
            Err(Error::Finished)
        } else if self.position != 0 {
            Err(Error::Buffer)
        } else {
            Ok(())
        }
    }
    /// Controls change at complete 1024-frame input boundaries, preserving queued PCM.
    pub fn set_device_controls(&mut self, controls: DeviceControls) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_device_controls(controls)
    }
    pub fn set_device_profile(&mut self, profile: DeviceProfile) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_device_profile(profile)
    }
    pub fn update_loudness(&mut self, update: LoudnessUpdate) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.update_loudness(update)
    }
    pub fn set_loudness_target_db(&mut self, target: i32) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_loudness_target_db(target)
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
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        let channels = self.input_layout().channels();
        let frames = input.len() / channels;
        if !input.len().is_multiple_of(channels)
            || !(1..=BLOCK_FRAMES).contains(&frames)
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
    pub fn finish(&mut self) {
        if self.remaining.is_none() {
            self.remaining = Some(if self.has_input {
                BLOCK_FRAMES + self.processor.drain_latency()
            } else {
                0
            });
        }
    }
    pub fn drain_into(&mut self, output: &mut [f32]) -> Result<usize, Error> {
        let remaining = self.remaining.ok_or(Error::Finished)?;
        if remaining == 0 {
            return Ok(0);
        }
        if output.len() < 2 || !output.len().is_multiple_of(2) {
            return Err(Error::Buffer);
        }
        let frames = remaining.min(output.len() / 2).min(BLOCK_FRAMES);
        for dst in output[..frames * 2].as_chunks_mut::<2>().0.iter_mut() {
            self.advance(None, dst);
        }
        self.remaining = Some(remaining - frames);
        Ok(frames)
    }
    fn advance(&mut self, src: Option<&[f32]>, dst: &mut [f32]) {
        let channels = self.input_layout().channels();
        let i = self.position * channels;
        if let Some(src) = src {
            self.input[i..i + channels].copy_from_slice(src);
        } else {
            self.input[i..i + channels].fill(0.);
        }
        dst.copy_from_slice(&self.pending[self.position * 2..self.position * 2 + 2]);
        self.position += 1;
        if self.position == BLOCK_FRAMES {
            self.processor
                .process_validated(&self.input[..], &mut self.pending[..]);
            self.position = 0;
        }
    }
}
