//! 44.1/48 kHz MF stereo upmix in the observed 64-frame wrapper cadence.
//! Caller supplies filter coefficients and controls; no room/model assets here.
use super::{Error, bounded};
#[cfg(test)]
pub(super) mod tests;

pub const FRAMES: usize = 64;
pub const PROFILE_BYTES: usize = 68;

#[derive(Debug, Clone, Copy)]
pub struct UpmixControls {
    pub front_gain: f32,
    pub surround_gain: f32,
    pub front_retention: f32,
    pub steering_limit: f32,
    pub surround_delay: bool,
}

#[derive(Debug, Clone)]
pub struct UpmixProfile {
    sample_rate: u32,
    coefficients: [[f32; 3]; 3],
    controls: UpmixControls,
}
impl UpmixProfile {
    /// Each filter is [a1, b0, b1]: lowpass, highpass and VCA smoothing.
    pub fn new(coefficients: [[f32; 3]; 3], controls: UpmixControls) -> Result<Self, Error> {
        Self::with_sample_rate(coefficients, controls, 48000)
    }
    /// Coefficients come from the actual SDK configuration at this rate.
    /// The observed SDK retains its fixed 650-frame delay at both rates.
    pub fn with_sample_rate(
        coefficients: [[f32; 3]; 3],
        controls: UpmixControls,
        sample_rate: u32,
    ) -> Result<Self, Error> {
        if !matches!(sample_rate, 44100 | 48000) {
            return Err(Error::Profile);
        }
        for [a, b, c] in coefficients {
            if ![a, b, c].iter().all(|v| v.is_finite())
                || a.abs() >= 1.
                || ((b as f64 + c as f64) / (1. + a as f64)).abs() > 4.
                || ((b as f64 - c as f64) / (1. - a as f64)).abs() > 4.
            {
                return Err(Error::Profile);
            }
        }
        if !(0.0625..=0.5).contains(&controls.front_gain)
            || !(0.25..=1.).contains(&controls.surround_gain)
            || !(0.0..=1.).contains(&controls.front_retention)
            || !(0.072667174..=0.25).contains(&controls.steering_limit)
        {
            return Err(Error::Profile);
        }
        Ok(Self {
            sample_rate,
            coefficients,
            controls,
        })
    }
    /// BHPXUP01, rate, delay bool, four controls, nine filter coefficients.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        if bytes.len() != PROFILE_BYTES || &bytes[..8] != b"BHPXUP01" {
            return Err(Error::Profile);
        }
        let w = |i| u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap());
        if !matches!(w(8), 44100 | 48000) || w(12) > 1 {
            return Err(Error::Profile);
        }
        let f = |i| f32::from_bits(w(i));
        Self::with_sample_rate(
            std::array::from_fn(|i| std::array::from_fn(|j| f(32 + i * 12 + j * 4))),
            UpmixControls {
                front_gain: f(16),
                surround_gain: f(20),
                front_retention: f(24),
                steering_limit: f(28),
                surround_delay: w(12) != 0,
            },
            w(8),
        )
    }
    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }
}

#[derive(Debug, Clone, Copy, Default)]
struct Iir {
    x: f32,
    y: f32,
}
impl Iir {
    fn sample(&mut self, x: f32, [a, b, c]: [f32; 3]) -> f32 {
        let y = (c * self.x + b * x) - a * self.y;
        self.x = x;
        self.y = y;
        y
    }
    fn finish(&mut self) {
        if (self.y as f64).abs() < 1e-15 {
            self.y = 0.;
        }
    }
}

/// Stereo L/R to interleaved L R C LFE Ls Rs. LFE is explicitly zero.
/// Fixed 64-frame blocks; no adapter delay. The optional surround delay is 650
/// frames, within the signal, not a uniform delay for all six output channels.
/// Clone retains all history; reset recreates fresh state with the same profile.
#[derive(Debug, Clone)]
pub struct UpmixProcessor {
    profile: UpmixProfile,
    filters: [Iir; 10],
    phase: usize,
    slopes: [f32; 6],
    gains: [f32; 6],
    delay: Box<[[f32; 1024]; 2]>,
    read: usize,
    write: usize,
}
impl UpmixProcessor {
    pub fn sample_rate(&self) -> u32 {
        self.profile.sample_rate()
    }
    pub fn new(profile: UpmixProfile) -> Self {
        Self {
            profile,
            filters: [Iir::default(); 10],
            phase: 0,
            slopes: [0.; 6],
            gains: [0.; 6],
            delay: Box::new([[0.; 1024]; 2]),
            read: 0,
            write: 650,
        }
    }
    pub fn reset(&mut self) {
        self.filters.fill(Iir::default());
        self.phase = 0;
        self.slopes.fill(0.);
        self.gains.fill(0.);
        self.delay.fill([0.; 1024]);
        self.read = 0;
        self.write = 650;
    }
    pub fn process_into(&mut self, input: &[f32], output: &mut [f32]) -> Result<usize, Error> {
        if input.len() != FRAMES * 2 || output.len() < FRAMES * 6 {
            return Err(Error::Buffer);
        }
        if !bounded(input) {
            return Err(Error::Samples);
        }
        self.process_validated(input, &mut output[..FRAMES * 6]);
        Ok(FRAMES)
    }
    pub(super) fn process_validated(&mut self, input: &[f32], output: &mut [f32]) {
        let [lp, hp, vca] = self.profile.coefficients;
        let mut lr = [[0.; FRAMES]; 2];
        let mut sum = [0.; FRAMES];
        let mut difference = [0.; FRAMES];
        let mut balance = 0.;
        let mut coherence = 0.;
        for i in 0..FRAMES {
            let l = input[2 * i] * 0.63;
            let r = input[2 * i + 1] * 0.63;
            lr[0][i] = l;
            lr[1][i] = r;
            difference[i] = l * 0.8 - r * 0.8;
            sum[i] = l * 0.8 + r * 0.8;
            let l = self.filters[2].sample(l, hp);
            let r = self.filters[3].sample(r, hp);
            balance = self.filters[0].sample(log_level(r) - log_level(l), lp);
            let d = self.filters[4].sample(difference[i], hp);
            let s = self.filters[5].sample(sum[i], hp);
            coherence = self.filters[1].sample(log_level(s) - log_level(d), lp);
        }
        for f in &mut self.filters[..6] {
            f.finish();
        }
        self.phase += FRAMES;
        if self.phase == 128 {
            self.update(balance, coherence);
            self.phase = 0;
        }
        for i in 0..FRAMES {
            for c in [0, 1, 3, 4, 5] {
                self.gains[c] += self.slopes[c];
            }
            let side = difference[i] * self.profile.controls.surround_gain * self.gains[3];
            let mut ls = self.gains[4] * side;
            let mut rs = -(side * self.gains[5]);
            if self.profile.controls.surround_delay {
                self.delay[0][self.write] = ls;
                self.delay[1][self.write] = rs;
                ls = self.delay[0][self.read];
                rs = self.delay[1][self.read];
                self.write = (self.write + 1) % 1024;
                self.read = (self.read + 1) % 1024;
            }
            let left_cancel = self.filters[8].sample(self.gains[0], vca);
            let right_cancel = self.filters[9].sample(self.gains[1], vca);
            let l = lr[0][i];
            let r = lr[1][i];
            let fg = self.profile.controls.front_gain;
            output[i * 6] = (l - right_cancel * r) * 0.9981479 + l * fg;
            output[i * 6 + 1] = r * fg + (r - l * left_cancel) * 0.9981479;
            output[i * 6 + 3] = 0.;
            output[i * 6 + 4] = ls;
            output[i * 6 + 5] = rs;
        }
        self.filters[8].finish();
        self.filters[9].finish();
        self.gains[2] += FRAMES as f32 * self.slopes[2];
        for i in 0..FRAMES {
            output[i * 6 + 2] = self.gains[2] * 1.414 * sum[i];
        }
    }
    fn update(&mut self, balance: f32, coherence: f32) {
        let coherence = coherence * 1.3;
        let level = balance.abs().max(coherence.abs()) * 2.;
        let smooth = if level < 0.0007266718 {
            0.65639204
        } else if level < 0.072667174 {
            0.9977739
        } else {
            level.min(self.profile.controls.steering_limit) * -0.368133 + 1.024525
        };
        let coeff = [-smooth, 1. - smooth, 0.];
        let cs = self.filters[6].sample(coherence + coherence, coeff);
        let lr = self.filters[7].sample(balance, coeff);
        self.filters[6].finish();
        self.filters[7].finish();
        let half = lr * 0.5;
        let neg_half = lr * -0.5;
        let abs_half = half.abs();
        let rear = (-cs).max(0.);
        let rear = if rear < 0.1629821 {
            0.004296869
        } else {
            rear.min(0.24395408) * 0.9117738 + -0.14430594
        };
        let direction = lr * rear * 128.;
        let common = cs * -1.5 + 0.15571538;
        let retain = 1. - self.profile.controls.front_retention;
        let targets = [
            power(common.max(neg_half.max(0.)) * -19.265919) * retain,
            power(common.max(half.max(0.)) * -19.265919) * retain,
            power((abs_half * 0.5 + 0.015571538 + cs * -0.075) * -19.265919),
            power(abs_half * -7.7063684),
            power(if direction > 0. {
                direction * -7.7063684
            } else {
                -0.
            }),
            power(if direction > 0. {
                -0.
            } else {
                direction * 7.7063684
            }),
        ];
        for (i, target) in targets.into_iter().enumerate() {
            self.slopes[i] = (target - self.gains[i]) * 0.0078125;
            self.gains[i] = target - self.slopes[i] * 128.;
        }
    }
}
fn power(x: f32) -> f32 {
    // Match the controlled Android libm reference without a platform math call.
    libm::powf(10., x.clamp(-4., 0.))
}
fn log_level(x: f32) -> f32 {
    let mut x = x.abs().max(4.656613e-10);
    let mut exponent = 0_i16;
    while x < 0.5 {
        x += x;
        exponent -= 1;
    }
    // ARM64 adds the constant before the exponent; reassociation changes steering.
    exponent as f32 * 0.03125 + (x * (x * -0.04215279 + 0.12477448) + -0.08282631)
}
