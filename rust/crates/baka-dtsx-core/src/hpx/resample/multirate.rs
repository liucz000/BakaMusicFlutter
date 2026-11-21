//! 96 kHz stereo analysis/synthesis with a retained high band.
//!
//! The caller processes the low band through HPX, then supplies both matching
//! bands to synthesis. These stages use the original 512/256 frame boundaries.
//! They do not implement a 96 kHz limiter, compute HPX compensation controls,
//! or replace the complete headphone renderer.
use super::{Allpass, Error, bounded};

#[cfg(test)]
mod tests;

pub const HIGH_FRAMES: usize = 512;
pub const LOW_FRAMES: usize = 256;
pub const MAX_DELAY_FRAMES: usize = 2364;
const DELAY_CAPACITY: usize = 2542;

/// The original selectable three/three or three/two all-pass topology.
#[derive(Clone, Debug)]
pub struct MultiRateProfile {
    coefficients: [[f32; 3]; 2],
    high_order: usize,
}
impl MultiRateProfile {
    pub fn new(low: [f32; 3], high: &[f32]) -> Result<Self, Error> {
        if !(2..=3).contains(&high.len())
            || low
                .iter()
                .chain(high)
                .any(|v| !v.is_finite() || v.abs() > 0.9999)
        {
            return Err(Error::Profile);
        }
        let mut coefficients = [low, [0.; 3]];
        coefficients[1][..high.len()].copy_from_slice(high);
        Ok(Self {
            coefficients,
            high_order: high.len(),
        })
    }
    /// BHPXMR01, u32le 96000/high_order, then three low and two/three high f32le poles.
    /// Exact length is 36 or 40 bytes. No SDK coefficients are embedded.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        if ![36, 40].contains(&bytes.len()) || &bytes[..8] != b"BHPXMR01" {
            return Err(Error::Profile);
        }
        let word = |i| u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap());
        let order = word(12) as usize;
        if word(8) != 96000 || !(2..=3).contains(&order) || bytes.len() != 28 + order * 4 {
            return Err(Error::Profile);
        }
        let low = std::array::from_fn(|i| f32::from_bits(word(16 + i * 4)));
        let high: [f32; 3] = std::array::from_fn(|i| {
            if i < order {
                f32::from_bits(word(28 + i * 4))
            } else {
                0.
            }
        });
        Self::new(low, &high[..order])
    }
    fn step(&self, filter: &mut Allpass, branch: usize, x: f32) -> f32 {
        let k = self.coefficients[branch];
        if branch == 0 || self.high_order == 3 {
            return filter.step(x, k);
        }
        let [a, b, c, d] = filter.history;
        let p = (x - b) * k[0];
        let q = p + a;
        let t = q * k[1];
        filter.history = [(x - t) - b, p, q, d];
        c + t
    }
}

/// A fixed stereo block. Both output bands are interleaved L/R at 48 kHz.
#[derive(Clone, Debug)]
pub struct Analysis96 {
    profile: MultiRateProfile,
    filters: [[Allpass; 2]; 2],
    odd: [f32; 2],
}
impl Analysis96 {
    pub fn new(profile: MultiRateProfile) -> Self {
        Self {
            profile,
            filters: Default::default(),
            odd: [0.; 2],
        }
    }
    /// Changing filter selection retains all four words, including the dormant
    /// third-order word while the second-order branch is selected.
    pub fn set_profile(&mut self, profile: MultiRateProfile) {
        self.profile = profile;
    }
    pub fn reset(&mut self) {
        self.filters = Default::default();
        self.odd.fill(0.);
    }
    pub fn process_into(
        &mut self,
        input: &[f32],
        low: &mut [f32],
        high: &mut [f32],
    ) -> Result<(), Error> {
        if input.len() != HIGH_FRAMES * 2 || !bounded(input) {
            return Err(Error::Samples);
        }
        if low.len() < LOW_FRAMES * 2 || high.len() < LOW_FRAMES * 2 {
            return Err(Error::Buffer);
        }
        self.process_validated(input, low, high);
        Ok(())
    }
    pub(in crate::hpx) fn process_validated(
        &mut self,
        input: &[f32],
        low: &mut [f32],
        high: &mut [f32],
    ) {
        for i in 0..LOW_FRAMES {
            for c in 0..2 {
                let even = input[i * 4 + c] * 0.25;
                let odd = self.odd[c];
                self.odd[c] = input[i * 4 + 2 + c] * 0.25;
                let a = self.profile.step(&mut self.filters[c][0], 0, even);
                let b = self.profile.step(&mut self.filters[c][1], 1, odd);
                low[i * 2 + c] = a + b;
                high[i * 2 + c] = a - b;
            }
        }
    }
}

/// Caller-computed compensation for the low-band HPX chain; gain is Q31.
#[derive(Clone, Copy, Debug)]
pub struct HighBandControls {
    gain: u32,
    delay: usize,
}
impl HighBandControls {
    /// Compute the APP's compensation from its HPX Q30 gain, low-rate LC delay,
    /// and active target loudness. Pass `None` when LC is disabled or discards
    /// processing. A zero reported HPX gain means unity in this calculation.
    /// This does not infer controls from PCM or include device/AEQ/MBHL gains.
    pub fn from_low_band(
        hpx_gain_q30: u32,
        delay_frames: usize,
        target_db: Option<i32>,
    ) -> Result<Self, Error> {
        if hpx_gain_q30 > i32::MAX as u32 || target_db.is_some_and(|db| !(-40..=0).contains(&db)) {
            return Err(Error::Profile);
        }
        let mut gain = if hpx_gain_q30 == 0 {
            i32::MAX
        } else {
            (i64::from(hpx_gain_q30) * 2).min(i64::from(i32::MAX)) as i32
        };
        if let Some(db) = target_db.filter(|&db| db != 0) {
            let linear = libm::powf(10., db as f32 * 0.05);
            let q30 = (linear * 1_073_741_824.) as i32;
            gain = ((i64::from(q30) * i64::from(gain)) >> 30)
                .clamp(i64::from(i32::MIN), i64::from(i32::MAX)) as i32;
        }
        Self::new(gain.min(0x7fffac00) as u32, delay_frames)
    }

    pub fn gain_q31(&self) -> u32 {
        self.gain
    }
    pub fn new(gain_q31: u32, delay_frames: usize) -> Result<Self, Error> {
        if gain_q31 > i32::MAX as u32 || delay_frames > MAX_DELAY_FRAMES {
            return Err(Error::Profile);
        }
        Ok(Self {
            gain: gain_q31,
            delay: delay_frames,
        })
    }
    pub fn delay_frames(&self) -> usize {
        self.delay
    }
}

#[derive(Clone, Debug)]
struct Delay {
    ring: Vec<f32>,
    write: usize,
    read: usize,
    filled: usize,
}
impl Delay {
    fn new() -> Self {
        Self {
            ring: vec![0.; DELAY_CAPACITY],
            write: 0,
            read: 0,
            filled: 0,
        }
    }
    fn process(&mut self, input: &mut [f32; LOW_FRAMES], frames: usize) {
        if frames == 0 {
            return;
        }
        self.read = (self.write + DELAY_CAPACITY - frames) % DELAY_CAPACITY;
        // The SDK writes the complete block before reading it. Preserve that
        // behavior at the maximum delay, including wraparound and retargeting.
        for &v in input.iter() {
            self.ring[self.write] = v;
            self.write = (self.write + 1) % DELAY_CAPACITY;
        }
        for v in input.iter_mut() {
            *v = self.ring[self.read];
            self.read = (self.read + 1) % DELAY_CAPACITY;
        }
        self.filled = if self.filled < frames {
            self.filled + LOW_FRAMES
        } else {
            frames
        };
    }
    fn reset(&mut self) {
        self.ring.fill(0.);
        self.write = 0;
        self.read = 0;
        self.filled = 0;
    }
}

/// Fixed stereo 48+48 → 96 kHz reconstruction, including high-band compensation,
/// delay, opposite-branch synthesis and the original final ±1 clamp.
/// Controls/profile changes retain history; reset retains controls/profile.
/// Construction allocates; processing and reset do not.
#[derive(Clone, Debug)]
pub struct Synthesis96 {
    profile: MultiRateProfile,
    controls: HighBandControls,
    filters: [[Allpass; 2]; 2],
    delay: [Delay; 2],
}
impl Synthesis96 {
    pub fn new(profile: MultiRateProfile, controls: HighBandControls) -> Self {
        Self {
            profile,
            controls,
            filters: Default::default(),
            delay: std::array::from_fn(|_| Delay::new()),
        }
    }
    pub fn set_profile(&mut self, profile: MultiRateProfile) {
        self.profile = profile;
    }
    pub fn set_controls(&mut self, controls: HighBandControls) {
        self.controls = controls;
    }
    pub fn reset(&mut self) {
        self.filters = Default::default();
        for d in &mut self.delay {
            d.reset();
        }
    }
    pub fn process_into(
        &mut self,
        low: &[f32],
        high: &[f32],
        output: &mut [f32],
    ) -> Result<(), Error> {
        if low.len() != LOW_FRAMES * 2
            || high.len() != LOW_FRAMES * 2
            || !bounded(low)
            || !bounded(high)
        {
            return Err(Error::Samples);
        }
        if output.len() < HIGH_FRAMES * 2 {
            return Err(Error::Buffer);
        }
        self.process_validated(low, high, output);
        Ok(())
    }
    pub(in crate::hpx) fn process_validated(
        &mut self,
        low: &[f32],
        high: &[f32],
        output: &mut [f32],
    ) {
        let gain = self.controls.gain as f32 * 4.656613e-10;
        for c in 0..2 {
            let mut h = std::array::from_fn(|i| high[i * 2 + c] * gain);
            self.delay[c].process(&mut h, self.controls.delay);
            for i in 0..LOW_FRAMES {
                let a = low[i * 2 + c] * 0.5;
                let b = h[i] * 0.5;
                let odd = self.profile.step(&mut self.filters[c][1], 1, a + b);
                let even = self.profile.step(&mut self.filters[c][0], 0, a - b);
                // The first output bypasses the zero-insertion array addition.
                let even = if i == 0 { even } else { 0. + even };
                output[i * 4 + c] = (even * 4.).clamp(-1., 1.);
                output[i * 4 + 2 + c] = ((odd + 0.) * 4.).clamp(-1., 1.);
            }
        }
    }
}
