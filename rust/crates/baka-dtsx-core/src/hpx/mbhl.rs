//! 44.1/48/96 kHz HPX crossover and dynamics, followed by the output limiter.
//! Caller-owned coefficients, stereo balance and smooth balance changes.
//! Optional peak reduction precedes the output limiter.
use super::{
    Error, MAX_INPUT_FRAMES, bounded,
    limiter::{LIMITER_BYTES, LimiterProcessor, LimiterProfile, RATE_LIMITER_BYTES},
    reverb::{Biquad, BiquadCoefficients, valid_filter},
};

mod balance;
pub mod peak;
#[cfg(test)]
mod rates_tests;
#[cfg(test)]
pub(in crate::hpx) mod runtime_tests;
#[cfg(test)]
mod tests;
pub use balance::StereoBalance;
use peak::{PeakProcessor, PeakProfile};

pub const PROFILE_BYTES: usize = 112 + 4 * LIMITER_BYTES;
pub const RATE_PROFILE_BYTES: usize = 112 + 4 * RATE_LIMITER_BYTES;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct MbhlControls {
    pub master_bypass: bool,
    pub enabled: bool,
    pub three_band: bool,
    pub output_gain: f32,
    pub bypass_gain: f32,
}

#[derive(Clone, Debug, PartialEq)]
pub struct MbhlProfile {
    controls: MbhlControls,
    crossovers: [BiquadCoefficients; 4],
    limiters: [LimiterProfile; 4],
}
impl MbhlProfile {
    /// Filters: lower low-pass/high-pass, upper low-pass/high-pass. Each occurs
    /// twice. Limiters: output, low, middle, high. The output limiter's center
    /// controls are shared with all bands, as in SDK InternalProcess.
    pub fn new(
        controls: MbhlControls,
        crossovers: [BiquadCoefficients; 4],
        mut limiters: [LimiterProfile; 4],
    ) -> Result<Self, Error> {
        if [controls.output_gain, controls.bypass_gain]
            .iter()
            .any(|x| !x.is_finite() || !(0.0..=16.0).contains(x))
            || crossovers.iter().any(|&f| !valid_filter(f, 16.))
            || limiters
                .iter()
                .any(|p| p.sample_rate() != limiters[0].sample_rate())
        {
            return Err(Error::Profile);
        }
        let (output, bands) = limiters.split_first_mut().unwrap();
        for band in bands {
            band.copy_center_from(output);
        }
        Ok(Self {
            controls,
            crossovers,
            limiters,
        })
    }
    pub fn sample_rate(&self) -> u32 {
        self.limiters[0].sample_rate()
    }
    /// BHPXMB01, rate/three flags/two f32 gains, four five-f32 filters, then
    /// four complete BHPXLM01 profiles; fixed 448-byte little-endian extent.
    /// BHPXMB02 uses four BHPXLM02 profiles (464 bytes total) and requires
    /// their declared rates to match the outer header.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        let legacy = bytes.len() == PROFILE_BYTES && &bytes[..8] == b"BHPXMB01";
        let rate_aware = bytes.len() == RATE_PROFILE_BYTES && &bytes[..8] == b"BHPXMB02";
        if !legacy && !rate_aware {
            return Err(Error::Profile);
        }
        let word = |i| u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap());
        if (legacy && word(8) != 48000) || [12, 16, 20].iter().any(|&i| word(i) > 1) {
            return Err(Error::Profile);
        }
        let mut limiters = Vec::with_capacity(4);
        let size = if legacy {
            LIMITER_BYTES
        } else {
            RATE_LIMITER_BYTES
        };
        for data in bytes[112..].chunks_exact(size) {
            let p = LimiterProfile::from_bytes(data)?;
            if p.sample_rate() != word(8) {
                return Err(Error::Profile);
            }
            limiters.push(p);
        }
        Self::new(
            MbhlControls {
                master_bypass: word(12) != 0,
                enabled: word(16) != 0,
                three_band: word(20) != 0,
                output_gain: f32::from_bits(word(24)),
                bypass_gain: f32::from_bits(word(28)),
            },
            std::array::from_fn(|i| {
                std::array::from_fn(|j| f32::from_bits(word(32 + i * 20 + j * 4)))
            }),
            limiters.try_into().unwrap(),
        )
    }
}

#[derive(Clone, Debug)]
pub struct MbhlProcessor {
    profile: MbhlProfile,
    filters: [[Biquad; 2]; 8],
    limiters: [LimiterProcessor; 4],
    scratch: Box<[[f32; MAX_INPUT_FRAMES * 2]; 2]>,
    balance: StereoBalance,
    peak: Option<PeakProcessor>,
    started: bool,
}
impl MbhlProcessor {
    pub fn new(profile: MbhlProfile) -> Self {
        Self {
            filters: std::array::from_fn(|_| std::array::from_fn(|_| Biquad::default())),
            limiters: profile.limiters.clone().map(LimiterProcessor::new),
            scratch: Box::new([[0.; MAX_INPUT_FRAMES * 2]; 2]),
            balance: StereoBalance::with_sample_rate(0, profile.sample_rate()).unwrap(),
            peak: None,
            started: false,
            profile,
        }
    }
    pub fn sample_rate(&self) -> u32 {
        self.profile.sample_rate()
    }
    /// Apply a prepared control profile, retaining crossover, limiter, peak and
    /// balance histories. Rate, lookahead lengths and initialization-only
    /// auxiliary holds must match. Validation precedes every state change.
    ///
    /// Each call represents an SDK control refresh, even for equal profiles:
    /// three-band boosts are refreshed immediately, while a running output
    /// limiter keeps its smoothed boost. Unselected bands remain frozen during
    /// processing. Attached peak mode and balance remain selected.
    pub fn set_profile(&mut self, profile: MbhlProfile) -> Result<(), Error> {
        if self
            .profile
            .limiters
            .iter()
            .zip(&profile.limiters)
            .any(|(old, new)| !old.runtime_compatible(new))
        {
            return Err(Error::Profile);
        }
        for (i, (limiter, new)) in self.limiters.iter_mut().zip(&profile.limiters).enumerate() {
            limiter.set_runtime_profile(
                new.clone(),
                if i == 0 {
                    !self.started
                } else {
                    profile.controls.three_band
                },
            );
        }
        self.profile = profile;
        if self.peak.is_some() {
            self.refresh_peak(false);
        }
        Ok(())
    }
    // Public presets do not set crossovers/band boosts in single-band mode.
    // A no-op selection must not refresh running band boosts.
    pub(in crate::hpx) fn set_spatial_profile(
        &mut self,
        mut profile: MbhlProfile,
    ) -> Result<(), Error> {
        if !profile.controls.three_band {
            profile.crossovers = self.profile.crossovers;
            profile.limiters[1..].clone_from_slice(&self.profile.limiters[1..]);
        }
        if profile == self.profile {
            return Ok(());
        }
        self.set_profile(profile)
    }
    pub fn reset(&mut self) {
        self.started = false;
        if let Some(peak) = &mut self.peak {
            peak.reset();
        }
        self.balance.reset();
        self.filters = std::array::from_fn(|_| std::array::from_fn(|_| Biquad::default()));
        for limiter in &mut self.limiters {
            limiter.reset();
        }
        self.scratch.fill([0.; MAX_INPUT_FRAMES * 2]);
    }
    /// Set -10..=10 balance after output gain. Master bypass freezes its state;
    /// disabled MBHL still applies balance. Reset retains the selected value.
    pub fn set_balance(&mut self, value: i32) -> Result<(), Error> {
        let previous = self.balance.value();
        self.balance.set_balance(value)?;
        if previous != value && self.profile.controls.three_band {
            for band in &mut self.limiters[1..] {
                band.refresh_band_boost();
            }
        }
        Ok(())
    }
    /// Attach caller-owned peak coefficients. Modes affect output hold even
    /// in single-band mode; the waveform stage runs only in enabled three-band.
    pub fn with_peak(mut self, profile: PeakProfile) -> Result<Self, Error> {
        if self.peak.is_some() || profile.sample_rate() != self.sample_rate() {
            return Err(Error::Profile);
        }
        let peak = PeakProcessor::new(profile);
        let mode = peak.mode();
        self.peak = Some(peak);
        self.refresh_peak(mode != 0);
        Ok(self)
    }
    /// Mode 0 disables, 1..=5 select increasing peak reduction. History is
    /// retained; output thresholds below unity suppress peak and use mode-0 hold.
    pub fn set_peak_mode(&mut self, mode: u32) -> Result<(), Error> {
        let peak = self.peak.as_mut().ok_or(Error::Profile)?;
        let previous = peak.mode();
        peak.set_mode(mode)?;
        if previous != mode {
            self.refresh_peak(true);
        }
        Ok(())
    }
    fn refresh_peak(&mut self, refresh_boost: bool) {
        let mode = if self.limiters[0].allows_peak_reduction() {
            self.peak.as_ref().unwrap().mode()
        } else {
            0
        };
        self.limiters[0].set_peak_hold(mode);
        if refresh_boost && self.profile.controls.three_band {
            for band in &mut self.limiters[1..] {
                band.refresh_band_boost();
            }
        }
    }
    /// Largest lookahead through the active branches, excluding IIR phase.
    pub fn latency_frames(&self) -> usize {
        let c = self.profile.controls;
        if c.master_bypass {
            return 0;
        }
        self.limiters[0].latency_frames()
            + if c.enabled && c.three_band {
                self.limiters[1..]
                    .iter()
                    .map(LimiterProcessor::latency_frames)
                    .max()
                    .unwrap()
            } else {
                0
            }
    }
    /// 32..1024 frames in multiples of 32. The caller's block length determines
    /// crossover tiny-state flushing, matching the native API. HPX uses 32.
    pub fn process_in_place(&mut self, pcm: &mut [f32]) -> Result<usize, Error> {
        if pcm.is_empty() || !pcm.len().is_multiple_of(64) || pcm.len() > MAX_INPUT_FRAMES * 2 {
            return Err(Error::Buffer);
        }
        if !bounded(pcm) {
            return Err(Error::Samples);
        }
        self.process_validated(pcm);
        Ok(pcm.len() / 2)
    }
    pub(super) fn process_validated(&mut self, pcm: &mut [f32]) {
        let c = self.profile.controls;
        if c.master_bypass {
            return;
        }
        self.started = true;
        if c.enabled && c.three_band {
            let [middle, high] = &mut *self.scratch;
            let (middle, high) = (&mut middle[..pcm.len()], &mut high[..pcm.len()]);
            middle.copy_from_slice(pcm);
            let coefs = self.profile.crossovers;
            filter(pcm, &mut self.filters[0], coefs[0]);
            filter(pcm, &mut self.filters[1], coefs[0]);
            filter(middle, &mut self.filters[4], coefs[1]);
            filter(middle, &mut self.filters[5], coefs[1]);
            high.copy_from_slice(middle);
            filter(high, &mut self.filters[6], coefs[3]);
            filter(high, &mut self.filters[7], coefs[3]);
            filter(middle, &mut self.filters[2], coefs[2]);
            filter(middle, &mut self.filters[3], coefs[2]);
            self.limiters[1].process_validated(pcm);
            self.limiters[2].process_validated(middle);
            self.limiters[3].process_validated(high);
            for ((low, mid), high) in pcm.iter_mut().zip(middle).zip(high) {
                *low = (*low + *mid) + *high;
            }
            if self.limiters[0].allows_peak_reduction()
                && let Some(peak) = &mut self.peak
            {
                peak.process_validated(pcm);
            }
        }
        self.limiters[0].process_validated(pcm);
        let gain = if c.enabled {
            c.output_gain
        } else {
            c.bypass_gain
        };
        if gain != 1. {
            for sample in pcm.iter_mut() {
                *sample *= gain;
            }
        }
        self.balance.process_validated(pcm);
    }
}

fn filter(pcm: &mut [f32], states: &mut [Biquad; 2], coefficients: BiquadCoefficients) {
    for frame in pcm.as_chunks_mut::<2>().0.iter_mut() {
        for (sample, state) in frame.iter_mut().zip(states.iter_mut()) {
            *sample = state.sample(*sample, coefficients);
        }
    }
    for state in states {
        state.flush(true);
    }
}
