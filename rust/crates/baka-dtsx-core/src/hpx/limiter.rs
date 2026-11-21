//! SDK-compatible 32-frame stereo limiter, including center protection.
//! Ballistics are caller-supplied at 44.1/48/96 kHz. Not a multiband crossover stage.
use super::{Error, MAX_INPUT_FRAMES, bounded};

#[cfg(test)]
mod tests;

pub const LIMITER_BYTES: usize = 84;
pub const RATE_LIMITER_BYTES: usize = 88;
const SUBFRAME: usize = 32;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LimiterProfile {
    raw: [u32; 17],
    hold: usize,
    auxiliary_hold: usize,
    sample_rate: u32,
}
impl LimiterProfile {
    /// SDK words: enabled, boost, bypass gain, threshold, slow offset, delay
    /// blocks, three threshold/attack/release triplets, center enabled/level.
    /// Non-flag/count words are IEEE f32 bits, not Q30.
    pub fn new(raw: [u32; 17], hold: usize) -> Result<Self, Error> {
        Self::with_sample_rate(raw, hold, 37, 48000)
    }
    /// Explicit rate and initial auxiliary-envelope hold. Coefficients must
    /// already be designed for this rate; this does not retune them.
    pub fn with_sample_rate(
        raw: [u32; 17],
        hold: usize,
        auxiliary_hold: usize,
        sample_rate: u32,
    ) -> Result<Self, Error> {
        let f = |i| f32::from_bits(raw[i]);
        if !matches!(sample_rate, 44100 | 48000 | 96000)
            || !(1..=150).contains(&auxiliary_hold)
            || raw[0] > 1
            || raw[15] > 1
            || !(1..=16).contains(&raw[5])
            || !(1..=150).contains(&hold)
            || [1, 2, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 16]
                .iter()
                .any(|&i| !f(i).is_finite())
            || !(0.0..=256.0).contains(&f(1))
            || !(0.0..=16.0).contains(&f(2))
            || !(0.00001..=1.0).contains(&f(3))
            || !(0.0..=16.0).contains(&f(4))
            || !(0.0..=16.0).contains(&f(16))
            || (6..15).any(|i| !(0.0..=1.0).contains(&f(i)))
        {
            return Err(Error::Profile);
        }
        Ok(Self {
            raw,
            hold,
            auxiliary_hold,
            sample_rate,
        })
    }
    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }
    /// Legacy BHPXLM01 (84 bytes, 48 kHz); BHPXLM02 (88 bytes) adds an
    /// explicit auxiliary hold after rate/hold, followed by 17 SDK words.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        let legacy = bytes.len() == LIMITER_BYTES && &bytes[..8] == b"BHPXLM01";
        let rate_aware = bytes.len() == RATE_LIMITER_BYTES && &bytes[..8] == b"BHPXLM02";
        if !legacy && !rate_aware {
            return Err(Error::Profile);
        }
        let word = |i| u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap());
        if legacy && word(8) != 48000 {
            return Err(Error::Profile);
        }
        Self::with_sample_rate(
            std::array::from_fn(|i| word(if legacy { 16 + i * 4 } else { 20 + i * 4 })),
            word(12) as usize,
            if legacy { 37 } else { word(16) as usize },
            word(8),
        )
    }
    fn f(&self, i: usize) -> f32 {
        f32::from_bits(self.raw[i])
    }
    pub(super) fn copy_center_from(&mut self, other: &Self) {
        self.raw[15..].copy_from_slice(&other.raw[15..]);
    }
    pub(super) fn runtime_compatible(&self, other: &Self) -> bool {
        self.sample_rate == other.sample_rate
            && self.raw[5] == other.raw[5]
            && self.auxiliary_hold == other.auxiliary_hold
    }
}

#[derive(Clone, Debug)]
struct Envelope {
    ring: [f32; 150],
    position: usize,
    hold: usize,
    adaptive: usize,
}
impl Envelope {
    fn new(hold: usize) -> Self {
        Self {
            ring: [0.; 150],
            position: 0,
            hold,
            adaptive: 0,
        }
    }
    fn peek(&self, n: usize) -> f32 {
        let mut peak = 0.0_f32;
        let mut pos = self.position;
        for _ in 0..n.min(self.hold) {
            pos = if pos == 0 { self.hold - 1 } else { pos - 1 };
            peak = peak.max(self.ring[pos]);
        }
        peak
    }
    fn process(&mut self, peak: f32) -> f32 {
        self.ring[self.position] = peak;
        self.position = if self.position + 1 < self.hold {
            self.position + 1
        } else {
            0
        };
        let mut sum = 0.;
        // After a dynamic hold shrink the old position may lie outside the
        // new window. The SDK still considers this block's peak in its maximum.
        let mut max = peak;
        for &x in &self.ring[..self.hold] {
            sum += x;
            max = max.max(x);
        }
        let weighted = max * self.hold as f32;
        if weighted > sum * 3. {
            self.adaptive = 2;
        } else if weighted > sum * 2.75 {
            self.adaptive = 4;
        } else if weighted > sum * 2.5 {
            self.adaptive = 8;
        }
        if self.adaptive > 0 {
            self.adaptive = self.adaptive.min(self.hold);
            let peak = self.peek(self.adaptive);
            self.adaptive += 1;
            if self.adaptive >= self.hold {
                self.adaptive = 0;
            }
            peak
        } else {
            max
        }
    }
}

#[derive(Clone, Debug)]
pub struct LimiterProcessor {
    profile: LimiterProfile,
    envelopes: [Envelope; 4],
    smooth: [[f32; 3]; 2],
    previous: [f32; 2],
    boost: f32,
    delay: Vec<[f32; 2]>,
    position: usize,
}
impl LimiterProcessor {
    pub fn new(profile: LimiterProfile) -> Self {
        Self {
            envelopes: std::array::from_fn(|i| {
                Envelope::new(if i == 3 {
                    // The legacy constructor retains its original 48 kHz hold.
                    // Rate-aware callers supply the observed initialization;
                    // center processing sets its lookahead hold when used.
                    profile.auxiliary_hold
                } else {
                    profile.hold
                })
            }),
            smooth: [[1.; 3]; 2],
            previous: [1.; 2],
            boost: if profile.raw[0] == 0 {
                profile.f(2)
            } else {
                profile.f(1)
            },
            delay: vec![[0.; 2]; profile.raw[5] as usize * SUBFRAME],
            position: 0,
            profile,
        }
    }
    pub fn reset(&mut self) {
        for e in &mut self.envelopes {
            e.ring.fill(0.);
            e.position = 0;
            e.adaptive = 0;
        }
        self.envelopes[3].hold = self.profile.auxiliary_hold;
        self.smooth = [[1.; 3]; 2];
        self.previous = [1.; 2];
        self.boost = if self.profile.raw[0] == 0 {
            self.profile.f(2)
        } else {
            self.profile.f(1)
        };
        self.delay.fill([0.; 2]);
        self.position = 0;
    }
    pub fn latency_frames(&self) -> usize {
        if self.profile.raw[0] != 0 {
            self.delay.len()
        } else {
            0
        }
    }
    pub fn sample_rate(&self) -> u32 {
        self.profile.sample_rate
    }
    #[cfg(test)]
    pub(in crate::hpx) fn envelope_digest(&self) -> u64 {
        self.envelopes
            .iter()
            .flat_map(|e| {
                [e.position as u32, e.hold as u32, e.adaptive as u32]
                    .into_iter()
                    .chain(e.ring.map(f32::to_bits))
            })
            .fold(14695981039346656037_u64, |hash, word| {
                (hash ^ u64::from(word)).wrapping_mul(1099511628211)
            })
    }
    // MBHL's public control refresh reinitializes each active band's boost,
    // even when only stereo balance changed. Envelope/delay history survives.
    pub(super) fn refresh_band_boost(&mut self) {
        self.boost = self.profile.f(1);
    }
    // MBHL control updates replace coefficients and holds, not the envelope,
    // smoothing or PCM rings. The caller first checks every limiter's extent.
    pub(super) fn set_runtime_profile(&mut self, profile: LimiterProfile, refresh_boost: bool) {
        debug_assert!(self.profile.runtime_compatible(&profile));
        for envelope in &mut self.envelopes[..3] {
            envelope.hold = profile.hold;
        }
        self.profile = profile;
        if refresh_boost {
            self.refresh_band_boost();
        }
    }
    #[cfg(test)]
    pub(in crate::hpx) fn boost_bits(&self) -> u32 {
        self.boost.to_bits()
    }
    pub(super) fn allows_peak_reduction(&self) -> bool {
        self.profile.f(3) >= 1.
    }
    pub(super) fn set_peak_hold(&mut self, mode: u32) {
        let selector = [20, 50, 80, 120, 150, 180][mode as usize];
        let hold = (self.profile.sample_rate as usize / SUBFRAME / 2 / selector).clamp(1, 150);
        self.profile.hold = hold;
        // Do not reset the ring, write position, or adaptive lookback.
        for e in &mut self.envelopes[..3] {
            e.hold = hold;
        }
    }
    /// Requires a multiple of 32 frames. Caller supplies explicit tail silence.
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
        for chunk in pcm.as_chunks_mut::<64>().0.iter_mut() {
            if self.profile.raw[0] == 0 {
                let next = self.boost * 0.9672161 + self.profile.f(2) * 0.0327839;
                let step = (next - self.boost) * (1. / 32.);
                let mut gain = self.boost;
                for pair in chunk.as_chunks_mut::<2>().0.iter_mut() {
                    pair[0] *= gain;
                    pair[1] *= gain;
                    gain += step;
                }
                self.boost = next;
                continue;
            }
            let boost = self.profile.f(1) * 0.0327839 + self.boost * 0.9672161;
            let mut block = [[0.; 2]; 32];
            let center = self.profile.raw[15] != 0;
            for (dst, src) in block.iter_mut().zip(chunk.as_chunks::<2>().0.iter()) {
                *dst = if center {
                    [src[0] * 0.5 + src[1] * 0.5, src[0] * 0.5 - src[1] * 0.5]
                } else {
                    [src[0], src[1]]
                };
            }
            let attenuation = if center {
                self.center_gains(&block, boost)
            } else {
                self.shared_gains(&block, boost)
            };
            let mut gains = std::array::from_fn::<_, 2, _>(|e| boost * self.previous[e]);
            let steps = std::array::from_fn::<_, 2, _>(|e| {
                (boost * attenuation[e] - self.previous[e] * self.boost) * (1. / 32.)
            });
            for (src, out) in block.iter().zip(chunk.as_chunks_mut::<2>().0.iter_mut()) {
                let delayed = self.delay[self.position];
                self.delay[self.position] = *src;
                self.position = (self.position + 1) % self.delay.len();
                let a = delayed[0] * gains[0];
                let b = delayed[1] * gains[1];
                out[0] = (if center { a + b } else { a }).clamp(-1., 1.);
                out[1] = (if center { a - b } else { b }).clamp(-1., 1.);
                for e in 0..2 {
                    gains[e] += steps[e];
                }
            }
            self.previous = attenuation;
            self.boost = boost;
        }
    }
    fn smooth(&mut self, ear: usize, kind: usize, target: f32) {
        let i = 6 + kind * 3;
        let previous = self.smooth[ear][kind];
        let coefficient = self
            .profile
            .f(i + if self.profile.f(i) * previous > target {
                1
            } else {
                2
            });
        self.smooth[ear][kind] = target * coefficient + previous * (1. - coefficient);
    }
    fn shared_gains(&mut self, block: &[[f32; 2]; 32], boost: f32) -> [f32; 2] {
        let peak = block.iter().flatten().fold(0.0_f32, |a, &b| a.max(b.abs()));
        let level = (self.envelopes[0].process(peak) * boost).max(3.051851e-5);
        let gain = self.profile.f(3) / level;
        self.smooth(0, 1, gain.min(1.));
        self.smooth(0, 2, (gain * self.profile.f(4)).min(1.));
        let peek = self.envelopes[0].peek(self.profile.raw[5] as usize + 1);
        self.smooth(0, 0, 1. / (boost * peek).max(1.));
        [self.smooth[0].iter().copied().fold(1., f32::min); 2]
    }
    fn center_gains(&mut self, block: &[[f32; 2]; 32], boost: f32) -> [f32; 2] {
        let levels = std::array::from_fn::<_, 2, _>(|e| {
            let peak = block.iter().fold(0.0_f32, |a, b| a.max(b[e].abs()));
            (self.envelopes[e + 1].process(peak) * boost).max(3.051851e-5)
        });
        let m = self.profile.f(3) / levels[0];
        let s = self.profile.f(3) / levels[1];
        let side = m.min(s).min(1.);
        let mid = if (levels[1] - levels[0]).abs() <= 7e-6 {
            side
        } else {
            m.min((s * self.profile.f(16)).min(1.))
        };
        let peak = remix_peak(block, mid.min(1.), side);
        let extra = (self.profile.f(3)
            / (boost * self.envelopes[0].process(peak)).max(3.051851e-5))
        .min(1.);
        for (e, gain) in [mid * extra, side * extra].into_iter().enumerate() {
            self.smooth(e, 1, gain.min(1.));
            self.smooth(e, 2, (gain * self.profile.f(4)).min(1.));
        }
        let n = self.profile.raw[5] as usize + 1;
        let m = 1. / (boost * self.envelopes[1].peek(n)).max(1.);
        let s = 1. / (boost * self.envelopes[2].peek(n)).max(1.);
        let side = m.min(s);
        let mid = m.min((self.profile.f(16) * s).min(1.));
        let peak = remix_peak(block, mid.min(1.), side.min(1.));
        self.envelopes[3].hold = n;
        let extra = 1. / (boost * self.envelopes[3].process(peak)).max(1.);
        self.smooth(0, 0, mid * extra);
        self.smooth(1, 0, side * extra);
        std::array::from_fn(|e| self.smooth[e].iter().copied().fold(1., f32::min))
    }
}
fn remix_peak(block: &[[f32; 2]; 32], mid: f32, side: f32) -> f32 {
    block.iter().fold(0.0_f32, |peak, x| {
        let m = mid * x[0];
        let s = side * x[1];
        peak.max((m + s).abs()).max((m - s).abs())
    })
}
