//! 96 kHz headphone chain: sampling, 48 kHz spatial stages, then 96 kHz MBHL.
//! Models and MultiRate compensation controls remain caller-supplied.
use super::{
    AeqProfile, DeviceControls, DeviceProfile, Dynamics, Error, GeqControls, HeadphoneProcessor,
    LoudnessUpdate, MAX_INPUT_FRAMES, MbhlProfile, OutputLayout, RoomControls, RoomProfile,
    bounded,
};
use crate::hpx::resample::{
    Downsampler, ResampleProfile, Upsampler,
    multirate::{Analysis96, HighBandControls, MultiRateProfile, Synthesis96},
};

#[cfg(test)]
mod tests;

pub const BLOCK_FRAMES: usize = 512;
pub const SAMPLE_RATE: u32 = 96000;
const LOW_FRAMES: usize = 256;

/// Map a public 96 kHz APP target to the actual low-band LC target. Configure
/// the LC profile with this value; do not subtract headroom a second time.
pub fn low_band_target_db(app_target_db: i32) -> Result<i32, Error> {
    if !(-40..=0).contains(&app_target_db) {
        return Err(Error::Profile);
    }
    Ok((app_target_db - 6).max(-40))
}

/// Select the original independent converter, or stereo split/reconstruction.
#[derive(Clone, Debug)]
pub enum Sampling96 {
    Independent(ResampleProfile),
    MultiRate {
        profile: MultiRateProfile,
        controls: HighBandControls,
    },
    /// Compute initial high-band compensation from the attached LC profile.
    /// HPX gain is the reported Q30 value, not a device/AEQ/MBHL gain.
    CompensatedMultiRate {
        profile: MultiRateProfile,
        hpx_gain_q30: u32,
    },
}

#[derive(Clone, Debug)]
enum Samplers {
    Independent(Downsampler, Upsampler),
    MultiRate(Analysis96, Box<Synthesis96>, HighBandControls),
}
impl Samplers {
    fn multirate(
        profile: MultiRateProfile,
        controls: HighBandControls,
        channels: usize,
    ) -> Result<Self, Error> {
        if channels != 2 {
            return Err(Error::Profile);
        }
        Ok(Self::MultiRate(
            Analysis96::new(profile.clone()),
            Box::new(Synthesis96::new(profile, controls)),
            controls,
        ))
    }
}

/// Exactly 512 input frames. Assemble the low-rate room/device/GEQ/AEQ/upmix/LC
/// using HeadphoneProcessor, with a 96 kHz MBHL as its dynamics, then move it here.
/// The 48 kHz processor rejects direct processing of such a mixed-rate assembly.
/// Coefficients must match the original 96 kHz configuration, even for low-rate
/// stages: their values may differ from ordinary 48 kHz presets.
#[derive(Clone, Debug)]
pub struct Headphone96Processor {
    pub(super) inner: HeadphoneProcessor,
    samplers: Samplers,
    compensation_gain: Option<u32>,
}
impl Headphone96Processor {
    pub fn new(inner: HeadphoneProcessor, sampling: Sampling96) -> Result<Self, Error> {
        inner.validate_low_rate(48000)?;
        if !matches!(&inner.limiter, Dynamics::Mbhl(p) if p.sample_rate() == SAMPLE_RATE) {
            return Err(Error::Profile);
        }
        let channels = inner.input_layout().channels();
        let compensation_gain = match &sampling {
            Sampling96::CompensatedMultiRate { hpx_gain_q30, .. } => Some(*hpx_gain_q30),
            _ => None,
        };
        let samplers = match sampling {
            Sampling96::Independent(p) => Samplers::Independent(
                Downsampler::new(p.clone(), channels)?,
                Upsampler::new(p, 2)?,
            ),
            Sampling96::MultiRate { profile, controls } => {
                Samplers::multirate(profile, controls, channels)?
            }
            Sampling96::CompensatedMultiRate {
                profile,
                hpx_gain_q30,
            } => {
                let delay = inner.loudness.as_ref().map_or(0, |p| p.latency_frames());
                let target = inner
                    .loudness
                    .as_ref()
                    .and_then(|p| p.compensation_target_db());
                Samplers::multirate(
                    profile,
                    HighBandControls::from_low_band(hpx_gain_q30, delay, target)?,
                    channels,
                )?
            }
        };
        Ok(Self {
            inner,
            samplers,
            compensation_gain,
        })
    }
    pub fn input_layout(&self) -> OutputLayout {
        self.inner.input_layout()
    }
    pub fn sample_rate(&self) -> u32 {
        SAMPLE_RATE
    }
    /// Low-path loudness/high-band compensation delay and final MBHL lookahead.
    /// Acoustic/IIR response length is not inferred; supply desired tail silence.
    pub fn latency_frames(&self) -> usize {
        let low = self
            .inner
            .loudness
            .as_ref()
            .map_or(0, |p| p.latency_frames());
        let high = match &self.samplers {
            Samplers::MultiRate(_, _, c) => c.delay_frames(),
            _ => 0,
        };
        low.max(high) * 2 + self.inner.limiter.latency_frames()
    }
    pub fn reset(&mut self) {
        self.inner.reset();
        match &mut self.samplers {
            Samplers::Independent(d, u) => {
                d.reset();
                u.reset();
            }
            Samplers::MultiRate(d, u, _) => {
                d.reset();
                u.reset();
            }
        }
    }
    pub fn set_balance(&mut self, value: i32) -> Result<(), Error> {
        self.inner.set_balance(value)
    }
    pub fn set_peak_mode(&mut self, mode: u32) -> Result<(), Error> {
        self.inner.set_peak_mode(mode)
    }
    pub fn set_geq_controls(&mut self, controls: GeqControls) -> Result<(), Error> {
        self.inner.set_geq_controls(controls)
    }
    pub fn set_device_controls(&mut self, controls: DeviceControls) -> Result<(), Error> {
        self.inner.set_device_controls(controls)
    }
    /// Keep explicit high-band controls unchanged. In automatic mode, update
    /// compensation with the room's new reported gain, preserving sampler state.
    pub fn set_room_controls(&mut self, controls: RoomControls) -> Result<(), Error> {
        if self.compensation_gain.is_some() {
            let gain = controls.overall_gain_q30();
            let loudness = self.inner.loudness.as_ref();
            let high = HighBandControls::from_low_band(
                gain,
                loudness.map_or(0, |p| p.latency_frames()),
                loudness.and_then(|p| p.compensation_target_db()),
            )?;
            let Samplers::MultiRate(_, up, current) = &mut self.samplers else {
                unreachable!()
            };
            up.set_controls(high);
            *current = high;
            self.compensation_gain = Some(gain);
        }
        self.inner.set_room_controls(controls);
        Ok(())
    }
    pub fn set_device_profile(&mut self, profile: DeviceProfile) -> Result<(), Error> {
        self.inner.set_device_profile(profile)
    }
    /// The AEQ remains at 48 kHz inside the 96 kHz chain.
    pub fn set_aeq_profile(&mut self, profile: AeqProfile) -> Result<(), Error> {
        self.inner.set_aeq_profile(profile)
    }
    /// Dynamics run at 96 kHz, after reconstruction of the low and high bands.
    pub fn set_mbhl_profile(&mut self, profile: MbhlProfile) -> Result<(), Error> {
        self.inner.set_mbhl_profile(profile)
    }
    pub fn set_upmix_enabled(&mut self, enabled: bool) -> Result<(), Error> {
        self.inner.set_upmix_enabled(enabled)
    }
    pub fn set_upmix_room_profile(
        &mut self,
        enabled: bool,
        profile: RoomProfile,
    ) -> Result<(), Error> {
        self.inner.set_upmix_room_profile(enabled, profile)
    }
    /// Model replacement keeps room gain and all sampler/LC histories.
    pub fn set_room_profile(&mut self, profile: RoomProfile) -> Result<(), Error> {
        self.inner.set_room_profile(profile)
    }
    pub fn update_loudness(&mut self, update: LoudnessUpdate) -> Result<(), Error> {
        self.inner.update_loudness(update)?;
        if let Some(gain) = self.compensation_gain {
            let p = self.inner.loudness.as_ref().unwrap();
            let controls = HighBandControls::from_low_band(
                gain,
                p.latency_frames(),
                p.compensation_target_db(),
            )?;
            let Samplers::MultiRate(_, up, current) = &mut self.samplers else {
                unreachable!()
            };
            up.set_controls(controls);
            *current = controls;
        }
        Ok(())
    }
    /// Public APP target, converted once to the low-band internal target.
    pub fn set_loudness_target_db(&mut self, target: i32) -> Result<(), Error> {
        self.update_loudness(LoudnessUpdate::TargetDb(low_band_target_db(target)?))
    }
    pub fn set_multirate_controls(&mut self, controls: HighBandControls) -> Result<(), Error> {
        let Samplers::MultiRate(_, u, c) = &mut self.samplers else {
            return Err(Error::Profile);
        };
        self.compensation_gain = None;
        u.set_controls(controls);
        *c = controls;
        Ok(())
    }
    pub fn set_multirate_profile(&mut self, profile: MultiRateProfile) -> Result<(), Error> {
        let Samplers::MultiRate(d, u, _) = &mut self.samplers else {
            return Err(Error::Profile);
        };
        d.set_profile(profile.clone());
        u.set_profile(profile);
        Ok(())
    }
    /// All external input and output extents are checked before any DSP mutation.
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
    pub(super) fn process_validated(&mut self, input: &[f32], output: &mut [f32]) {
        let mut native = [0.; LOW_FRAMES * 10];
        let native = &mut native[..LOW_FRAMES * self.input_layout().channels()];
        let mut high = [0.; LOW_FRAMES * 2];
        match &mut self.samplers {
            Samplers::Independent(d, _) => d.process_validated(input, native),
            Samplers::MultiRate(d, _, _) => d.process_validated(input, native, &mut high),
        }
        let mut low = [0.; LOW_FRAMES * 2];
        self.inner.process_low_band(native, &mut low);
        match &mut self.samplers {
            Samplers::Independent(_, u) => u.process_validated(&low, output),
            Samplers::MultiRate(_, u, _) => u.process_validated(&low, &high, output),
        }
        for block in output.as_chunks_mut::<{ 32 * 2 }>().0.iter_mut() {
            self.inner.limiter.process_validated(block);
        }
    }
}

/// Arbitrary 1..1024 whole-frame input, original 512-frame buffering, explicit
/// EOF/drain, complete clone/reset. Processing and reset do not allocate.
#[derive(Clone, Debug)]
pub struct Headphone96Renderer {
    processor: Headphone96Processor,
    input: Vec<f32>,
    pending: [f32; BLOCK_FRAMES * 2],
    position: usize,
    has_input: bool,
    remaining: Option<usize>,
}
impl Headphone96Renderer {
    pub fn new(processor: Headphone96Processor) -> Self {
        Self {
            input: vec![0.; BLOCK_FRAMES * processor.input_layout().channels()],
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
    pub fn sample_rate(&self) -> u32 {
        SAMPLE_RATE
    }
    pub fn latency_frames(&self) -> usize {
        BLOCK_FRAMES + self.processor.latency_frames()
    }
    fn control_boundary(&self) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        Ok(())
    }
    pub fn set_balance(&mut self, value: i32) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_balance(value)
    }
    pub fn set_peak_mode(&mut self, mode: u32) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_peak_mode(mode)
    }
    pub fn set_geq_controls(&mut self, controls: GeqControls) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_geq_controls(controls)
    }
    pub fn set_multirate_controls(&mut self, controls: HighBandControls) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_multirate_controls(controls)
    }
    pub fn set_multirate_profile(&mut self, profile: MultiRateProfile) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_multirate_profile(profile)
    }
    pub fn set_device_controls(&mut self, controls: DeviceControls) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_device_controls(controls)
    }
    pub fn set_room_controls(&mut self, controls: RoomControls) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_room_controls(controls)
    }
    pub fn set_room_profile(&mut self, profile: RoomProfile) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_room_profile(profile)
    }
    pub fn set_device_profile(&mut self, profile: DeviceProfile) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_device_profile(profile)
    }
    pub fn set_aeq_profile(&mut self, profile: AeqProfile) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_aeq_profile(profile)
    }
    pub fn set_mbhl_profile(&mut self, profile: MbhlProfile) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_mbhl_profile(profile)
    }
    pub fn set_upmix_enabled(&mut self, enabled: bool) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_upmix_enabled(enabled)
    }
    pub fn set_upmix_room_profile(
        &mut self,
        enabled: bool,
        profile: RoomProfile,
    ) -> Result<(), Error> {
        self.control_boundary()?;
        self.processor.set_upmix_room_profile(enabled, profile)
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
