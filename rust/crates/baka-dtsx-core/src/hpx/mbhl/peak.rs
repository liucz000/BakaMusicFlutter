//! Stateful stereo peak reduction after three-band recombination.
//! The enclosing MBHL controls eligibility and output-limiter hold separately.
use crate::hpx::{Error, bounded};
mod math;

pub const PROFILE_BYTES: usize = 40;

#[derive(Clone, Debug)]
pub struct PeakProfile {
    sample_rate: u32,
    smoothing: [f32; 4],
    knee: f32,
    base: f32,
    mode: u32,
}
impl PeakProfile {
    /// Envelope rise/fall, exponent rise/fall, waveform knee, logarithm base,
    /// and initial mode 0..=5. Coefficients are supplied by the caller.
    pub fn new(smoothing: [f32; 4], knee: f32, base: f32, mode: u32) -> Result<Self, Error> {
        Self::with_sample_rate(smoothing, knee, base, mode, 48000)
    }
    /// Coefficients are already designed for the declared rate by the caller.
    pub fn with_sample_rate(
        smoothing: [f32; 4],
        knee: f32,
        base: f32,
        mode: u32,
        sample_rate: u32,
    ) -> Result<Self, Error> {
        if !matches!(sample_rate, 44100 | 48000 | 96000)
            || smoothing
                .iter()
                .any(|x| !x.is_finite() || !(0.0..=1.0).contains(x))
            || !knee.is_finite()
            || !(0.00001..=1.0).contains(&knee)
            || !base.is_finite()
            || !(1.00001..=16.0).contains(&base)
            || mode > 5
        {
            return Err(Error::Profile);
        }
        Ok(Self {
            sample_rate,
            smoothing,
            knee,
            base,
            mode,
        })
    }
    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }
    /// BHPXPK01, rate/mode u32le, four smoothing f32le, knee/base f32le.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        if bytes.len() != PROFILE_BYTES || &bytes[..8] != b"BHPXPK01" {
            return Err(Error::Profile);
        }
        let word = |i| u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap());
        Self::with_sample_rate(
            std::array::from_fn(|i| f32::from_bits(word(16 + i * 4))),
            f32::from_bits(word(32)),
            f32::from_bits(word(36)),
            word(12),
            word(8),
        )
    }
}

#[derive(Clone, Debug)]
pub struct PeakProcessor {
    profile: PeakProfile,
    cap: f32,
    logbase: f32,
    minimum: f32,
    envelope: [f32; 2],
    exponent: [f32; 2],
}
impl PeakProcessor {
    pub fn new(profile: PeakProfile) -> Self {
        let mode = profile.mode;
        let logbase = math::logarithm(profile.base);
        let mut p = Self {
            profile,
            cap: 1.1,
            logbase,
            minimum: 1.,
            envelope: [1.; 2],
            exponent: [0.00125; 2],
        };
        p.set_mode(mode).unwrap();
        p
    }
    pub fn mode(&self) -> u32 {
        self.profile.mode
    }
    /// Changing or disabling a mode retains envelope and exponent history.
    pub fn set_mode(&mut self, mode: u32) -> Result<(), Error> {
        if mode > 5 {
            return Err(Error::Profile);
        }
        self.profile.mode = mode;
        if mode != 0 {
            self.cap = [1.045, 1.1, 1.2, 1.3, 1.4][mode as usize - 1];
        }
        self.minimum = self.logbase / math::logarithm(self.cap * self.profile.base);
        Ok(())
    }
    /// Clear all history while retaining the selected mode and coefficients.
    pub fn reset(&mut self) {
        self.envelope = [1.; 2];
        self.exponent = [0.00125; 2];
    }
    /// One 32-frame stereo block. Disabled mode freezes history and PCM.
    pub fn process_in_place(&mut self, pcm: &mut [f32]) -> Result<usize, Error> {
        if pcm.len() != 64 {
            return Err(Error::Buffer);
        }
        if !bounded(pcm) {
            return Err(Error::Samples);
        }
        self.process_validated(pcm);
        Ok(32)
    }
    pub(in crate::hpx) fn process_validated(&mut self, pcm: &mut [f32]) {
        if self.mode() == 0 {
            return;
        }
        let p = &self.profile;
        for ear in 0..2 {
            let peak = pcm
                .as_chunks::<2>()
                .0
                .iter()
                .fold(0.0_f32, |a, f| a.max(f[ear].abs()));
            follow(
                &mut self.envelope[ear],
                peak,
                p.smoothing[0],
                p.smoothing[1],
            );
            let envelope = self.envelope[ear];
            let target = if envelope > self.cap {
                self.minimum
            } else if envelope > 1. {
                self.logbase / math::logarithm(envelope * p.base)
            } else {
                1.
            };
            follow(
                &mut self.exponent[ear],
                target,
                p.smoothing[2],
                p.smoothing[3],
            );
            if envelope > 1. {
                for frame in pcm.as_chunks_mut::<2>().0.iter_mut() {
                    let sample = &mut frame[ear];
                    if sample.abs() > p.knee {
                        *sample = (math::power(sample.abs() / p.knee, self.exponent[ear]) * p.knee)
                            .copysign(*sample);
                    }
                }
            }
        }
    }
}
fn follow(state: &mut f32, target: f32, rise: f32, fall: f32) {
    if target != *state {
        let a = if target > *state { rise } else { fall };
        *state = target * a + *state * (1. - a);
    }
}

#[cfg(test)]
mod tests;
