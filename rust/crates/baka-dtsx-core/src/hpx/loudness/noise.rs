//! Spectral noise classification for loudness gating, not waveform denoising.
use super::super::{
    Error,
    fft::{Complex, NoiseFft},
};
use std::sync::Arc;

pub const WINDOW_FRAMES: usize = 1024;

/// Caller-supplied analysis window and three integer sensitivities (0..=100).
#[derive(Debug, Clone)]
pub struct NoiseProfile {
    pub(super) controls: [u32; 3],
    window: Arc<[f32; WINDOW_FRAMES]>,
}
impl NoiseProfile {
    pub fn new(controls: [u32; 3], window: [f32; WINDOW_FRAMES]) -> Result<Self, Error> {
        if controls.iter().any(|&x| x > 100)
            || window.iter().any(|x| !(0.0..=1.0).contains(x))
            || !window.iter().any(|&x| x > 0.)
        {
            return Err(Error::Profile);
        }
        Ok(Self {
            controls,
            window: Arc::new(window),
        })
    }
}

#[derive(Debug, Clone)]
struct Channel {
    pcm: [f32; WINDOW_FRAMES],
    position: i32,
    difference: [f32; 16],
    flatness: [f32; 16],
}
impl Default for Channel {
    fn default() -> Self {
        Self {
            pcm: [0.; WINDOW_FRAMES],
            position: -1024,
            difference: [0.; 16],
            flatness: [0.; 16],
        }
    }
}

#[derive(Debug, Clone)]
pub(super) struct NoiseManager {
    profile: NoiseProfile,
    fft: Arc<NoiseFft>,
    channels: [Channel; 3],
    magnitudes: [f32; 128],
    startup: u32,
    non_noise_hold: u32,
    noise_hold: u32,
    pub(super) detected: bool,
    flags: [u32; 30],
}
impl NoiseManager {
    pub(super) fn set_controls(&mut self, controls: [u32; 3]) {
        self.profile.controls = controls;
    }
    pub(super) fn new(profile: NoiseProfile) -> Self {
        Self {
            profile,
            fft: Arc::new(NoiseFft::new()),
            channels: std::array::from_fn(|_| Channel::default()),
            magnitudes: [0.; 128],
            startup: 0,
            non_noise_hold: 0,
            noise_hold: 0,
            detected: false,
            flags: [0; 30],
        }
    }
    pub(super) fn reset(&mut self) {
        self.channels = std::array::from_fn(|_| Channel::default());
        self.magnitudes.fill(0.);
        self.startup = 0;
        self.non_noise_hold = 0;
        self.noise_hold = 0;
        self.detected = false;
        self.flags.fill(0);
    }
    pub(super) fn process(&mut self, pcm: &[f32], channels: usize, quiet_db: i32) -> bool {
        let threshold = if channels == 2 {
            libm::powf(10., quiet_db as f32 / 10.)
        } else {
            1e-14
        };
        let left = self.channel(pcm, channels, if channels == 2 { 0 } else { 2 }, threshold);
        let right = if channels == 2 {
            self.channel(pcm, channels, 1, threshold)
        } else {
            left
        };
        self.startup = (self.startup + 1).min(17);
        if self.startup < 17 {
            self.detected = false;
        } else {
            if left && right {
                self.non_noise_hold = 1;
                self.noise_hold += 1;
            }
            if self.noise_hold > 32 {
                self.noise_hold = 33;
                self.detected = true;
            }
            if !left && !right {
                self.noise_hold = 1;
                self.non_noise_hold += 1;
            }
            if self.non_noise_hold > 32 {
                self.non_noise_hold = 33;
                self.detected = false;
            }
        }
        self.flags.copy_within(1.., 0);
        self.flags[29] = u32::from(self.detected);
        self.detected
    }
    fn channel(&mut self, pcm: &[f32], channels: usize, ch: usize, threshold: f32) -> bool {
        let state = &mut self.channels[ch];
        state.pcm.copy_within(64.., 0);
        let mut power = 0.;
        for (i, frame) in pcm.chunks_exact(channels).enumerate() {
            let x = frame[ch];
            state.pcm[960 + i] = x;
            power += x * x;
        }
        state.position = (state.position + 64).rem_euclid(1024);
        let mut input = [0.; 1024];
        for (i, (&x, &w)) in state.pcm.iter().zip(self.profile.window.iter()).enumerate() {
            input[(i + state.position as usize) % 1024] = x * w;
        }
        let mut spectrum = [Complex::default(); 513];
        let mut scratch = [0.; 1024];
        self.fft.forward(&input, &mut spectrum, &mut scratch);
        let dc = spectrum[0].re * (1. / 1024.);
        // The original conditional negate preserves -0; fabs would clear it.
        self.magnitudes[0] = if dc < 0. { -dc } else { dc };
        for (m, s) in self.magnitudes[1..].iter_mut().zip(&spectrum[1..]) {
            *m = super::math::magnitude(s.re * (1. / 1024.), -(s.im * (1. / 1024.)));
        }
        // Quiet blocks update the transform/history position but freeze features.
        power * (1. / 64.) > threshold && classify(&self.magnitudes, state, self.profile.controls)
    }
    #[cfg(test)]
    pub(super) fn observation(&self) -> Vec<u32> {
        let mut words: Vec<_> = self.magnitudes.iter().map(|x| x.to_bits()).collect();
        words.extend(self.channels.iter().map(|s| s.position as u32));
        for s in &self.channels {
            words.extend(s.difference.map(f32::to_bits));
        }
        for s in &self.channels {
            words.extend(s.flatness.map(f32::to_bits));
        }
        words.extend([
            self.startup,
            self.non_noise_hold,
            self.noise_hold,
            u32::from(self.detected),
        ]);
        words.extend(self.flags);
        words.push(0); // alignment before the SDK's window pointer
        words
    }
}

fn classify(magnitudes: &[f32; 128], state: &mut Channel, controls: [u32; 3]) -> bool {
    let mut sum = 0.;
    let mut logs = 0.;
    let mut difference = 0.;
    for (i, &x) in magnitudes.iter().enumerate() {
        if x != 0. {
            logs += super::math::logarithm(x);
        }
        if i > 0 {
            difference += (x - magnitudes[i - 1]).abs();
        }
        sum += x;
    }
    let flatness = if sum == 0. {
        1.
    } else {
        (super::math::exponential(logs * (1. / 128.)) * 128.) / sum
    };
    state.difference.copy_within(1.., 0);
    state.flatness.copy_within(1.., 0);
    state.difference[15] = if sum == 0. {
        difference
    } else {
        difference / sum
    };
    state.flatness[15] = flatness;
    // Original assembly deliberately excludes the newest sample from these
    // sums, divides by sixteen, then includes all sixteen deviations.
    let ds: f32 = state.difference[..15].iter().copied().sum();
    let fa: f32 = state.flatness[..15].iter().copied().sum();
    let mean = ds * (1. / 16.);
    let mut variance = 0.;
    for &x in &state.difference {
        let d = x - mean;
        variance += d * d;
    }
    let [a, b, c] = controls.map(|x| x as f32 / 100.);
    fa * (1. / 16.) > (1. / (a * 1.5 + 0.5)) * 0.6 - 0.3
        && ds < (1. / (2.5 - (b * 1.5 + 0.5))) * 3.333 + 4.333
        && libm::sqrtf(variance) * (1. / 16.) < (1. / (2.5 - (c * 1.5 + 0.5))) * 0.039 - 0.017
}
