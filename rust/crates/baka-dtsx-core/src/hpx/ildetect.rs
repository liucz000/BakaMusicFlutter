//! Six-channel ILDetect adaptive MF upmix. Parameters and filters are supplied
//! by the caller; this module contains no room models or SDK dependencies.
use super::{
    Error, bounded,
    upmix::{FRAMES, UpmixProcessor, UpmixProfile},
};

#[cfg(test)]
pub(super) mod tests;

pub const PROFILE_BYTES: usize = 32 + super::upmix::PROFILE_BYTES;
const STRIDE: usize = 16;

#[derive(Debug, Clone, Copy)]
pub struct IlDetectControls {
    pub enabled: bool,
    pub master_bypass: bool,
    /// Absolute level at the first C/Ls/Rs sample of each 16-frame group.
    pub threshold: f32,
    pub tolerance: f32,
    /// Detector hold interval, in 16-frame groups (not samples or milliseconds).
    pub hold_groups: u32,
}

#[derive(Debug, Clone)]
pub struct IlDetectProfile {
    upmix: UpmixProfile,
    controls: IlDetectControls,
}
impl IlDetectProfile {
    pub fn new(upmix: UpmixProfile, controls: IlDetectControls) -> Result<Self, Error> {
        if !(0.0..=1.).contains(&controls.threshold)
            || !(0.0..=1.).contains(&controls.tolerance)
            || !(1..=200).contains(&controls.hold_groups)
        {
            return Err(Error::Profile);
        }
        Ok(Self { upmix, controls })
    }
    pub fn sample_rate(&self) -> u32 {
        self.upmix.sample_rate()
    }
    /// BHPXIL01, 44.1/48 kHz, enable/bypass u32, threshold/tolerance f32,
    /// hold_groups u32, then a complete BHPXUP01 profile.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        if bytes.len() != PROFILE_BYTES || &bytes[..8] != b"BHPXIL01" {
            return Err(Error::Profile);
        }
        let w = |i| u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap());
        if !matches!(w(8), 44100 | 48000) || w(12) > 1 || w(16) > 1 {
            return Err(Error::Profile);
        }
        let upmix = UpmixProfile::from_bytes(&bytes[32..])?;
        if upmix.sample_rate() != w(8) {
            return Err(Error::Profile);
        }
        Self::new(
            upmix,
            IlDetectControls {
                enabled: w(12) != 0,
                master_bypass: w(16) != 0,
                threshold: f32::from_bits(w(20)),
                tolerance: f32::from_bits(w(24)),
                hold_groups: w(28),
            },
        )
    }
}

#[derive(Debug, Clone, Default)]
struct Detector {
    envelope: f32,
    countdown: u32,
    target: f32,
    maximum: f32,
    mix: f32,
    previous: f32,
}
impl Detector {
    fn update(&mut self, detected: bool, controls: IlDetectControls) -> f32 {
        let detected = u32::from(detected) as f32;
        // Preserve the non-fused ARM64 arithmetic and integer countdown.
        if detected > self.envelope {
            self.envelope = detected - (detected - self.envelope) * f32::from_bits(0x3f7cac08);
            self.target = self.envelope;
            self.countdown = controls.hold_groups;
            self.maximum = self.envelope;
        } else {
            self.envelope =
                self.target + (self.envelope - self.target) * f32::from_bits(0x3f7f1c7c);
            self.maximum = self.maximum.max(detected);
        }
        self.countdown -= 1;
        if self.countdown == 0 {
            self.target = self.maximum;
            self.maximum = 0.;
            self.countdown = controls.hold_groups;
        }
        let distance = (1. - self.envelope).abs();
        let candidate = if distance <= controls.tolerance {
            distance
        } else {
            1.
        };
        if candidate > self.mix {
            self.mix = candidate + (candidate - self.mix) * -0.98;
            if 1. - self.mix < 1e-15 {
                self.mix = 1.;
            }
        } else {
            self.mix = if self.mix >= 1e-15 {
                self.mix * 0.98
            } else {
                0.
            };
        }
        self.mix
    }
}

/// Fixed 64-frame L R C LFE Ls Rs input/output. Fronts crossfade between the
/// original and MF signal; C/Ls/Rs add the weighted MF signal; LFE is copied.
/// Bypass copies all bits and freezes both histories. Clone/reset include the
/// detector, MF steering and surround delay. Processing/reset allocate nothing.
#[derive(Debug, Clone)]
pub struct IlDetectProcessor {
    upmix: UpmixProcessor,
    controls: IlDetectControls,
    detector: Detector,
}
impl IlDetectProcessor {
    pub fn sample_rate(&self) -> u32 {
        self.upmix.sample_rate()
    }
    pub fn new(profile: IlDetectProfile) -> Self {
        Self {
            upmix: UpmixProcessor::new(profile.upmix),
            controls: profile.controls,
            detector: Detector {
                countdown: profile.controls.hold_groups,
                ..Detector::default()
            },
        }
    }
    pub fn reset(&mut self) {
        self.upmix.reset();
        self.detector = Detector {
            countdown: self.controls.hold_groups,
            ..Detector::default()
        };
    }
    pub fn process_into(&mut self, input: &[f32], output: &mut [f32]) -> Result<usize, Error> {
        if input.len() != FRAMES * 6 || output.len() < FRAMES * 6 {
            return Err(Error::Buffer);
        }
        if !bounded(input) {
            return Err(Error::Samples);
        }
        self.process_validated(input, &mut output[..FRAMES * 6]);
        Ok(FRAMES)
    }
    pub(super) fn process_validated(&mut self, input: &[f32], output: &mut [f32]) {
        if !self.controls.enabled || self.controls.master_bypass {
            output.copy_from_slice(input);
            return;
        }
        let stereo: [f32; FRAMES * 2] = std::array::from_fn(|i| input[i / 2 * 6 + i % 2]);
        self.upmix.process_validated(&stereo, output);
        for start in (0..FRAMES).step_by(STRIDE) {
            let detected = [2, 4, 5]
                .iter()
                .any(|&c| input[start * 6 + c].abs() >= self.controls.threshold);
            let mix = self.detector.update(detected, self.controls);
            let previous = self.detector.previous;
            let step = (mix - previous) * 0.0625;
            for i in 0..STRIDE {
                let weight = previous + step * i as f32;
                let offset = (start + i) * 6;
                for c in 0..2 {
                    output[offset + c] =
                        (1. - weight) * input[offset + c] + weight * output[offset + c];
                }
                for c in [2, 4, 5] {
                    output[offset + c] = input[offset + c] + weight * output[offset + c];
                }
                output[offset + 3] = input[offset + 3];
            }
            self.detector.previous = mix;
        }
    }
}
