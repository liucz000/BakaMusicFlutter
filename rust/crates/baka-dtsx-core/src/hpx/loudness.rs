//! Fixed-block HPX loudness analysis, lookahead and gain control at 44.1/48 kHz.
//! Caller-supplied K-weighting filters and optional noise-analysis window.
use super::{
    Error, bounded,
    reverb::{Biquad, BiquadCoefficients, valid_filter},
};
use crate::OutputLayout;

#[cfg(test)]
mod runtime_tests;
#[cfg(test)]
pub(super) mod tests;

mod control;
mod log10;
mod math;
mod noise;
mod shelf;
pub use control::{LoudnessPreset, LoudnessUpdate};
use noise::NoiseManager;
pub use noise::{NoiseProfile, WINDOW_FRAMES};
use shelf::Shelf;

pub const FRAMES: usize = 64;
pub const MAX_PROFILE_BYTES: usize = 4280;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LoudnessControls {
    pub enabled: bool,
    /// Copy without analysis, delay or history advancement.
    pub process_discard: bool,
    /// 2304 frames of lookahead instead of 256.
    pub high_latency: bool,
    pub target_db: i32,
    pub ratio_q15: u32,
    pub max_gain_db: u32,
    pub upper_db: u32,
    pub lower_db: i32,
    /// Deadband in tenths of a dB.
    pub freeze_tenths: u32,
    pub quiet_db: i32,
    pub attack: u32,
    pub release: u32,
    pub compressor_threshold_db: u32,
    pub compressor_ratio_q15: u32,
    pub limiter_ceiling_db: i32,
    pub limiter_enabled: bool,
}

#[derive(Debug, Clone)]
pub struct LoudnessProfile {
    sample_rate: u32,
    layout: OutputLayout,
    controls: LoudnessControls,
    filters: [BiquadCoefficients; 2],
    weights: [f32; 10],
    noise: Option<NoiseProfile>,
    noise_enabled: bool,
    shaping: u32,
}
impl LoudnessProfile {
    /// Weights and PCM use public speaker order (L R C LFE Ls Rs ...).
    pub fn new(
        layout: OutputLayout,
        controls: LoudnessControls,
        filters: [BiquadCoefficients; 2],
        weights: &[f32],
    ) -> Result<Self, Error> {
        Self::with_sample_rate(layout, controls, filters, weights, 48000)
    }
    /// Filters, weights and optional noise window describe the declared rate.
    pub fn with_sample_rate(
        layout: OutputLayout,
        controls: LoudnessControls,
        filters: [BiquadCoefficients; 2],
        weights: &[f32],
        sample_rate: u32,
    ) -> Result<Self, Error> {
        if !matches!(sample_rate, 44100 | 48000) {
            return Err(Error::Profile);
        }
        let c = controls;
        if !(-40..=0).contains(&c.target_db)
            || c.ratio_q15 > 32767
            || c.max_gain_db > 40
            || c.upper_db > 20
            || !(-20..=0).contains(&c.lower_db)
            || c.freeze_tenths > 100
            || !(-80..=-20).contains(&c.quiet_db)
            || !(30..=120).contains(&c.attack)
            || !(100..=6000).contains(&c.release)
            || c.compressor_threshold_db > 16
            || c.compressor_ratio_q15 > 32767
            || !(-20..=0).contains(&c.limiter_ceiling_db)
            || weights.len() != layout.channels()
            || weights.iter().any(|w| !(0.0..=2.0).contains(w))
            || filters.iter().any(|f| !valid_filter(*f, 16.))
        {
            return Err(Error::Profile);
        }
        let mut stored = [0.; 10];
        stored[..weights.len()].copy_from_slice(weights);
        Ok(Self {
            sample_rate,
            layout,
            controls,
            filters,
            weights: stored,
            noise: None,
            noise_enabled: false,
            shaping: 0,
        })
    }
    /// Enable noise classification using a caller-supplied window.
    pub fn with_noise(mut self, noise: NoiseProfile) -> Self {
        self.noise = Some(noise);
        self.noise_enabled = true;
        self
    }
    pub fn with_prepared_noise(mut self, noise: NoiseProfile, enabled: bool) -> Self {
        self.noise = Some(noise);
        self.noise_enabled = enabled;
        self
    }
    /// Gain-dependent shelf strength, in Q15 (0 disables shaping).
    pub fn with_shaping(mut self, shaping: u32) -> Result<Self, Error> {
        if shaping > 32767 {
            return Err(Error::Profile);
        }
        self.shaping = shaping;
        Ok(self)
    }
    /// BHPXLC01: rate/channels u32; 18 control words (enable, discard,
    /// latency, noise, target, ratio, max gain, upper, lower, freeze, quiet,
    /// attack, release, compressor threshold/ratio, shaping, ceiling, limiter);
    /// reference level f32 (must be zero), two biquads, then channel weights.
    /// All words are little endian. V1 retains its noise/shaping-zero contract.
    /// BHPXLC02 additionally permits shaping and appends three sensitivity words
    /// and 1024 window floats when noise is enabled.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        if bytes.len() < 140
            || bytes.len() > MAX_PROFILE_BYTES
            || !matches!(&bytes[..8], b"BHPXLC01" | b"BHPXLC02" | b"BHPXLC03")
        {
            return Err(Error::Profile);
        }
        let w = |i| u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap());
        let layout = match w(12) {
            2 => OutputLayout::Stereo,
            6 => OutputLayout::Surround51,
            8 => OutputLayout::Surround71,
            10 => OutputLayout::Surround514,
            _ => return Err(Error::Profile),
        };
        let v3 = &bytes[..8] == b"BHPXLC03";
        let v2 = &bytes[..8] == b"BHPXLC02" || v3;
        let base = 132 + layout.channels() * 4;
        let noise = w(28) & 1 != 0;
        let prepared = if v3 { w(28) & 2 != 0 } else { noise };
        if bytes.len() != base + if prepared && v2 { 4108 } else { 0 }
            || !matches!(w(8), 44100 | 48000)
            || [16, 20, 24, 84].iter().any(|&i| w(i) > 1)
            || (if v3 {
                !matches!(w(28), 0 | 2 | 3)
            } else {
                w(28) > 1
            })
            || (!v2 && (noise || w(76) != 0))
            || w(76) > 32767
            || w(88) != 0
        {
            return Err(Error::Profile);
        }
        let profile = Self::with_sample_rate(
            layout,
            LoudnessControls {
                enabled: w(16) != 0,
                process_discard: w(20) != 0,
                high_latency: w(24) != 0,
                target_db: w(32) as i32,
                ratio_q15: w(36),
                max_gain_db: w(40),
                upper_db: w(44),
                lower_db: w(48) as i32,
                freeze_tenths: w(52),
                quiet_db: w(56) as i32,
                attack: w(60),
                release: w(64),
                compressor_threshold_db: w(68),
                compressor_ratio_q15: w(72),
                limiter_ceiling_db: w(80) as i32,
                limiter_enabled: w(84) != 0,
            },
            std::array::from_fn(|i| {
                std::array::from_fn(|j| f32::from_bits(w(92 + i * 20 + j * 4)))
            }),
            &std::array::from_fn::<_, 10, _>(|i| {
                if i < layout.channels() {
                    f32::from_bits(w(132 + i * 4))
                } else {
                    0.
                }
            })[..layout.channels()],
            w(8),
        )?
        .with_shaping(w(76))?;
        Ok(if prepared {
            profile.with_prepared_noise(
                NoiseProfile::new(
                    std::array::from_fn(|i| w(base + i * 4)),
                    std::array::from_fn(|i| f32::from_bits(w(base + 12 + i * 4))),
                )?,
                noise,
            )
        } else {
            profile
        })
    }
    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }
}

#[derive(Debug, Clone)]
struct Analysis {
    peak: f32,
    hold: u32,
    long: f32,
    short: f32,
    loudness: f32,
    gain: f32,
    gain_db: f32,
}
impl Default for Analysis {
    fn default() -> Self {
        Self {
            peak: -80.,
            hold: 0,
            long: -24.,
            short: -24.,
            loudness: -24.,
            gain: 0.,
            gain_db: 0.,
        }
    }
}

/// Exactly 64 interleaved frames per call. Disabled gain still analyzes and
/// delays the signal. Discard freezes every history and copies bits unchanged.
/// Clone/reset include analysis, filters, lookahead and independent limiters.
/// Construction allocates bounded storage; processing and reset allocate none.
#[derive(Debug, Clone)]
pub struct LoudnessProcessor {
    profile: LoudnessProfile,
    filters: [[Biquad; 2]; 10],
    history: Analysis,
    delay: Vec<f32>,
    levels: [f32; 36],
    lookahead_blocks: [usize; 2],
    position: usize,
    limiter: [f32; 10],
    ceiling: f32,
    noise: Option<NoiseManager>,
    shelf: Shelf,
}
impl LoudnessProcessor {
    pub fn new(profile: LoudnessProfile) -> Self {
        let ceiling = libm::powf(10., profile.controls.limiter_ceiling_db as f32 * 0.05);
        Self {
            delay: vec![0.; 36 * FRAMES * profile.layout.channels()],
            noise: profile.noise.clone().map(NoiseManager::new),
            shelf: Shelf::with_sample_rate(profile.sample_rate),
            profile,
            filters: std::array::from_fn(|_| std::array::from_fn(|_| Biquad::default())),
            history: Analysis::default(),
            levels: [-24.; 36],
            lookahead_blocks: [1, 9],
            position: 0,
            limiter: [1.; 10],
            ceiling,
        }
    }
    pub fn input_layout(&self) -> OutputLayout {
        self.profile.layout
    }
    pub fn sample_rate(&self) -> u32 {
        self.profile.sample_rate()
    }
    pub fn controls(&self) -> LoudnessControls {
        self.profile.controls
    }
    pub fn update(&mut self, update: LoudnessUpdate) -> Result<(), Error> {
        use LoudnessUpdate::*;
        update.validate()?;
        if matches!(update, NoiseEnabled(true) | NoiseSensitivities(_)) && self.noise.is_none() {
            return Err(Error::Profile);
        }
        let c = &mut self.profile.controls;
        match update {
            Enabled(v) => c.enabled = v,
            ProcessDiscard(v) => c.process_discard = v,
            HighLatency(v) => {
                // Init/reset use 1/9; the first non-discarded process changes
                // these to 4/36. The setter reads the current counts.
                let blocks = self.lookahead_blocks[usize::from(v)];
                let previous = if self.position > 0 {
                    self.position - 1
                } else {
                    blocks - 1
                };
                let level = self.levels[previous];
                self.levels.fill(level);
                self.position = 0;
                c.high_latency = v;
            }
            TargetDb(v) => c.target_db = v,
            RatioQ15(v) => c.ratio_q15 = v,
            MaxGainDb(v) => c.max_gain_db = v,
            UpperDb(v) => c.upper_db = v,
            LowerDb(v) => c.lower_db = v,
            FreezeTenths(v) => c.freeze_tenths = v,
            QuietDb(v) => c.quiet_db = v,
            Attack(v) => c.attack = v,
            Release(v) => c.release = v,
            CompressorThresholdDb(v) => c.compressor_threshold_db = v,
            CompressorRatioQ15(v) => c.compressor_ratio_q15 = v,
            ShapingQ15(v) => self.profile.shaping = v,
            LimiterCeilingDb(v) => {
                if c.limiter_ceiling_db != v {
                    self.ceiling = libm::powf(10., v as f32 * 0.05);
                    self.limiter.fill(1.);
                }
                c.limiter_ceiling_db = v;
            }
            LimiterEnabled(v) => c.limiter_enabled = v,
            NoiseEnabled(v) => self.profile.noise_enabled = v,
            NoiseSensitivities(v) => {
                self.noise.as_mut().unwrap().set_controls(v);
                self.profile.noise.as_mut().unwrap().controls = v;
            }
            Preset(p) => {
                c.freeze_tenths = p.freeze_tenths;
                c.attack = p.attack;
                c.release = p.release;
                c.compressor_threshold_db = p.compressor_threshold_db;
                c.compressor_ratio_q15 = p.compressor_ratio_q15;
                c.quiet_db = p.quiet_db;
            }
        }
        Ok(())
    }
    pub(super) fn compensation_target_db(&self) -> Option<i32> {
        let c = self.profile.controls;
        (c.enabled && !c.process_discard).then_some(c.target_db)
    }
    pub fn latency_frames(&self) -> usize {
        if self.profile.controls.process_discard {
            0
        } else if self.profile.controls.high_latency {
            2304
        } else {
            256
        }
    }
    pub fn reset(&mut self) {
        self.filters = std::array::from_fn(|_| std::array::from_fn(|_| Biquad::default()));
        self.history = Analysis::default();
        self.delay.fill(0.);
        self.levels.fill(-24.);
        self.lookahead_blocks = [1, 9];
        self.position = 0;
        self.limiter.fill(1.);
        self.shelf = Shelf::with_sample_rate(self.profile.sample_rate);
        if let Some(noise) = &mut self.noise {
            noise.reset();
        }
    }
    pub fn process_into(&mut self, input: &[f32], output: &mut [f32]) -> Result<usize, Error> {
        let size = FRAMES * self.input_layout().channels();
        if input.len() != size || output.len() < size {
            return Err(Error::Buffer);
        }
        if !bounded(input) {
            return Err(Error::Samples);
        }
        output[..size].copy_from_slice(input);
        self.process_validated(&mut output[..size]);
        Ok(FRAMES)
    }
    pub(super) fn process_validated(&mut self, pcm: &mut [f32]) {
        let c = self.profile.controls;
        if c.process_discard {
            return;
        }
        let channels = self.input_layout().channels();
        self.lookahead_blocks = [4, 36];
        for block in pcm.chunks_exact_mut(FRAMES * channels) {
            if self.profile.noise_enabled
                && let Some(noise) = &mut self.noise
            {
                noise.process(block, channels, c.quiet_db);
            }
            if c.enabled && self.profile.shaping > 0 {
                self.shelf
                    .process(block, channels, self.history.gain_db, self.profile.shaping);
            }
            let level = self.power(block);
            let delayed_level = self.levels[self.position];
            self.levels[self.position] = level;
            let start = self.position * FRAMES * channels;
            for (x, d) in block
                .iter_mut()
                .zip(&mut self.delay[start..start + FRAMES * channels])
            {
                std::mem::swap(x, d);
            }
            self.position = (self.position + 1) % if c.high_latency { 36 } else { 4 };
            let (gain, compression) = self.analyze(level, delayed_level);
            let step =
                (1. / 64.) * (approx_gain(gain) * approx_gain(compression) - self.history.gain);
            for frame in block.chunks_exact_mut(channels) {
                self.history.gain += step;
                let gain = if c.enabled { self.history.gain } else { 1. };
                for (ch, x) in frame.iter_mut().enumerate() {
                    *x *= gain;
                    if c.enabled && c.limiter_enabled {
                        let desired =
                            self.ceiling * (1. / x.abs().max(self.ceiling.max(f32::EPSILON)));
                        self.limiter[ch] = (500. / (self.profile.sample_rate as f32 * 1000.)
                            + self.limiter[ch])
                            .min(desired);
                        *x *= self.limiter[ch].min(1.);
                    }
                }
            }
        }
    }
    fn power(&mut self, pcm: &[f32]) -> f32 {
        let channels = self.input_layout().channels();
        // The SDK sums channels in its internal C L R Ls Rs LFE ... order.
        let order: [usize; 10] = if channels == 2 {
            [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
        } else if channels == 8 {
            [2, 0, 1, 3, 4, 5, 6, 7, 8, 9]
        } else {
            [2, 0, 1, 4, 5, 3, 6, 7, 8, 9]
        };
        let mut total = 0_f64;
        for &ch in &order[..channels] {
            let mut power = 0_f64;
            for frame in pcm.chunks_exact(channels) {
                let x = self.filters[ch][0].sample(frame[ch], self.profile.filters[0]);
                let x = self.filters[ch][1].sample(x, self.profile.filters[1]);
                power += f64::from(x * x);
            }
            for filter in &mut self.filters[ch] {
                filter.flush(true);
            }
            total += power * f64::from(self.profile.weights[ch]);
        }
        total *= 1. / 64.;
        let level = if total >= f64::from(1e-14_f32) {
            log10::positive(total as f32) * 10. + -0.691
        } else {
            -100.691
        };
        level.max(-80.)
    }
    fn analyze(&mut self, level: f32, delayed: f32) -> (f32, f32) {
        let c = self.profile.controls;
        let h = &mut self.history;
        let difference = if level <= c.quiet_db as f32 {
            0.
        } else {
            level - h.loudness
        };
        let noise = self.profile.noise_enabled && self.noise.as_ref().is_some_and(|n| n.detected);
        let suppress = noise && level.max(h.loudness) < c.target_db as f32;
        let scale = if difference > 4. && !suppress {
            let d = difference + -4.;
            if c.high_latency && d > 2. {
                d + d
            } else {
                d * d
            }
        } else {
            0.
        };
        let peak_difference = level - h.peak;
        let peak_scale = if peak_difference > 8. {
            let d = peak_difference + -8.;
            d * d
        } else {
            0.
        };
        let time = if level > h.peak {
            h.hold = 0;
            0.048
        } else if (h.hold as f32) < (self.profile.sample_rate * 3) as f32 / FRAMES as f32 {
            h.hold += 1;
            40.
        } else {
            4.
        };
        let rate = self.profile.sample_rate as f32;
        let alpha = libm::expf(-64. / (rate * time)).clamp(0., 1.);
        h.peak = h.peak * alpha + (1. - alpha) * level;
        let extra = if c.high_latency { 10. } else { 0. };
        let release = (1. / (scale + 1.)) * (c.release * 2) as f32 + extra;
        // Preserve the assembly grouping: scale * ((attack - 10) * 33),
        // then attack * (sample_rate * 0.001). Reassociation changes ramps.
        let attack =
            ((1. / (scale + 1. + peak_scale)) * ((c.attack - 10) as f32 * 33.) + extra).max(1.);
        let ar = libm::expf(-64. / (rate * 0.001 * release)).clamp(0., 1.);
        let aa = libm::expf(-64. / (attack * (rate * 0.001))).clamp(0., 1.);
        let level = if level <= c.quiet_db as f32 || suppress {
            h.loudness
        } else {
            level
        };
        h.long = ar * h.long + level * (1. - ar);
        h.short = aa * h.short + level * (1. - aa);
        let delta = h.long.max(h.short) - h.loudness;
        let half = c.freeze_tenths as f32 / 10. * 0.5;
        let delta = if delta > 0. {
            (delta - half).max(0.)
        } else if delta < 0. {
            (delta + half).min(0.)
        } else {
            0.
        };
        h.loudness = (delta + h.loudness).max(c.target_db as f32 - c.max_gain_db as f32);
        let gain = c.target_db as f32 - h.loudness;
        let gain = if gain > 0. {
            (gain + c.lower_db as f32).max(0.)
        } else if gain < 0. {
            (gain + c.upper_db as f32).min(0.)
        } else {
            0.
        };
        let ratio = c.ratio_q15 as f32 / 32767.;
        let gain = gain * ratio;
        let excursion = (gain + delayed)
            - (delayed - ratio * (delayed - (c.upper_db as i32 + c.target_db) as f32));
        let compression = if c.enabled && excursion > c.compressor_threshold_db as f32 {
            -((excursion - c.compressor_threshold_db as f32)
                * (c.compressor_ratio_q15 as f32 / 32767.))
        } else {
            0.
        };
        h.gain_db = gain;
        (gain, compression)
    }
}

fn approx_gain(db: f32) -> f32 {
    let x = db * 0.05 * std::f32::consts::LOG2_10;
    // FRINTM (floor), followed by scaled FCVTZS and an integer-to-float bitcast.
    let fraction = x - libm::floorf(x);
    f32::from_bits((((x + 127.) - (fraction - fraction * fraction) * 0.33971) * 8388608.) as u32)
}
