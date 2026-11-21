//! HPX headphone correction: per-ear delay and cascaded biquads, plus gains.
//! Supports the topology of the observed on-ear/over-ear/earbud models. Speaker
//! crosstalk cancellation and FIR device models use a different topology.
use super::{
    Error, MAX_INPUT_FRAMES, bounded,
    reverb::{Biquad, BiquadCoefficients, valid_filter},
};

#[cfg(test)]
mod tests;

pub const MAX_DEVICE_BYTES: usize = 28 + 18 * 20;
const MAX_DELAY: usize = 1024;
const MAX_FILTERS: usize = 9;

#[derive(Clone, Debug)]
pub struct DeviceProfile {
    sample_rate: u32,
    filters: [[BiquadCoefficients; MAX_FILTERS]; 2],
    stages: [usize; 2],
    delay: [usize; 2],
}
impl DeviceProfile {
    pub fn new(filters: [Vec<BiquadCoefficients>; 2], delay: [usize; 2]) -> Result<Self, Error> {
        Self::with_sample_rate(filters, delay, 48000)
    }
    /// Actual caller-owned model coefficients at 44.1 or 48 kHz.
    pub fn with_sample_rate(
        filters: [Vec<BiquadCoefficients>; 2],
        delay: [usize; 2],
        sample_rate: u32,
    ) -> Result<Self, Error> {
        if !matches!(sample_rate, 44100 | 48000)
            || filters
                .iter()
                .any(|f| f.len() > 9 || f.iter().any(|&c| !valid_filter(c, 16.)))
            || delay.iter().any(|&n| n > MAX_DELAY)
        {
            return Err(Error::Profile);
        }
        let stages = filters.each_ref().map(|f| f.len());
        let coefficients = std::array::from_fn(|ear| {
            let mut slots = [[0.; 5]; MAX_FILTERS];
            slots[..stages[ear]].copy_from_slice(&filters[ear]);
            slots
        });
        Ok(Self {
            sample_rate,
            filters: coefficients,
            stages,
            delay,
        })
    }
    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }
    /// BHPXDV01, u32le rate/nL/nR/delayL/delayR, then per-ear a1/a2/b0/b1/b2.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        if bytes.len() < 28 || bytes.len() > MAX_DEVICE_BYTES || &bytes[..8] != b"BHPXDV01" {
            return Err(Error::Profile);
        }
        let word = |i| u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap());
        let n = [word(12) as usize, word(16) as usize];
        if !matches!(word(8), 44100 | 48000)
            || n.iter().any(|&n| n > 9)
            || bytes.len() != 28 + (n[0] + n[1]) * 20
        {
            return Err(Error::Profile);
        }
        let mut pos = 28;
        let filters = std::array::from_fn(|ear| {
            (0..n[ear])
                .map(|_| {
                    let c = std::array::from_fn(|i| f32::from_bits(word(pos + i * 4)));
                    pos += 20;
                    c
                })
                .collect()
        });
        Self::with_sample_rate(filters, [word(20) as usize, word(24) as usize], word(8))
    }
}

/// Six SDK words: master bypass, correction enabled, computed latency (ignored),
/// bypass gain, output gain, input gain. Gains use Q30; input is 1/16..=1.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DeviceControls {
    raw: [u32; 6],
}
impl DeviceControls {
    /// Caller words; the computed-latency slot is ignored by this component.
    pub fn words(&self) -> &[u32; 6] {
        &self.raw
    }
    pub fn from_q30(raw: [u32; 6]) -> Result<Self, Error> {
        if raw[0] > 1
            || raw[1] > 1
            || raw[3] > 1 << 30
            || raw[4] > 1 << 30
            || !(1 << 26..=1 << 30).contains(&raw[5])
        {
            return Err(Error::Profile);
        }
        Ok(Self { raw })
    }
    fn gain(self, i: usize) -> f32 {
        self.raw[i] as f32 * 9.313226e-10
    }
}

/// One stereo output per input frame; no adapter delay. The model's two delays
/// remain part of its acoustic response. Clone/reset cover every filter/ring.
#[derive(Clone, Debug)]
pub struct DeviceProcessor {
    profile: DeviceProfile,
    controls: DeviceControls,
    filters: [[Biquad; MAX_FILTERS]; 2],
    delays: [Box<[f32; MAX_DELAY]>; 2],
    position: [usize; 2],
}
impl DeviceProcessor {
    pub fn sample_rate(&self) -> u32 {
        self.profile.sample_rate()
    }
    pub fn new(profile: DeviceProfile, controls: DeviceControls) -> Self {
        Self {
            filters: std::array::from_fn(|_| std::array::from_fn(|_| Biquad::default())),
            delays: std::array::from_fn(|_| Box::new([0.; MAX_DELAY])),
            profile,
            controls,
            position: [0; 2],
        }
    }
    pub fn controls(&self) -> DeviceControls {
        self.controls
    }
    /// Immediate controls, preserving all filter and delay histories.
    pub fn set_controls(&mut self, controls: DeviceControls) {
        self.controls = controls;
    }
    /// Preserve every filter slot, including inactive ones; clear delay rings.
    /// Profiles must retain the current rate. No allocation occurs here.
    pub fn set_profile(&mut self, profile: DeviceProfile) -> Result<(), Error> {
        if profile.sample_rate() != self.sample_rate() {
            return Err(Error::Profile);
        }
        self.profile = profile;
        for ring in &mut self.delays {
            ring.fill(0.);
        }
        self.position = [0; 2];
        Ok(())
    }
    pub fn reset(&mut self) {
        for filters in &mut self.filters {
            filters.fill(Biquad::default());
        }
        for ring in &mut self.delays {
            ring.fill(0.);
        }
        self.position = [0; 2];
    }
    /// Validate the whole buffer before touching either samples or state.
    pub fn process_in_place(&mut self, pcm: &mut [f32]) -> Result<usize, Error> {
        if pcm.is_empty() || !pcm.len().is_multiple_of(2) || pcm.len() > MAX_INPUT_FRAMES * 2 {
            return Err(Error::Buffer);
        }
        if !bounded(pcm) {
            return Err(Error::Samples);
        }
        self.process_validated(pcm);
        Ok(pcm.len() / 2)
    }
    pub(super) fn process_validated(&mut self, pcm: &mut [f32]) {
        let c = self.controls;
        if c.raw[0] != 0 {
            return;
        }
        if c.raw[1] == 0 {
            for x in pcm {
                *x *= c.gain(3);
            }
            return;
        }
        for frame in pcm.as_chunks_mut::<2>().0.iter_mut() {
            for (ear, x) in frame.iter_mut().enumerate() {
                *x *= c.gain(5);
                let ring = &mut self.delays[ear];
                let delay = self.profile.delay[ear];
                if delay != 0 {
                    std::mem::swap(x, &mut ring[self.position[ear]]);
                    self.position[ear] = (self.position[ear] + 1) % delay;
                }
                for (f, &coeff) in self.filters[ear]
                    .iter_mut()
                    .zip(&self.profile.filters[ear])
                    .take(self.profile.stages[ear])
                {
                    *x = f.sample(*x, coeff);
                }
                *x *= c.gain(4);
            }
        }
        for ear in 0..2 {
            for f in &mut self.filters[ear][..self.profile.stages[ear]] {
                // Inactive slots retain their complete history across model switches.
                f.flush(false);
            }
        }
    }
}
