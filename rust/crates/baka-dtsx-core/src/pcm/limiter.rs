//! Fixed 48 kHz linked look-ahead limiter. Every history belongs to one instance.

const LOOKAHEAD: usize = 32;
const ATTACK: f32 = f32::from_bits(0x3e4093c4);
const RELEASE_FAST: f32 = f32::from_bits(0x39da6800);
const RELEASE_SLOW: f32 = f32::from_bits(0x395a7000);

#[derive(Debug, Clone)]
pub(super) struct Limiter<const N: usize = 2> {
    delay: [[f32; LOOKAHEAD]; N],
    envelope: [f32; LOOKAHEAD],
    sum: f32,
    last_peak: f32,
}

impl<const N: usize> Default for Limiter<N> {
    fn default() -> Self {
        Self {
            delay: [[0.; LOOKAHEAD]; N],
            envelope: [0.; LOOKAHEAD],
            sum: 0.,
            last_peak: 0.,
        }
    }
}

impl<const N: usize> Limiter<N> {
    #[cfg(feature = "seek-research")]
    #[allow(dead_code)] // Also compiled standalone by inspect_pcm_limiter.
    pub(super) fn same_state(&self, other: &Self) -> bool {
        fn values<const N: usize>(state: &Limiter<N>) -> impl Iterator<Item = &f32> {
            let Limiter {
                delay,
                envelope,
                sum,
                last_peak,
            } = state;
            delay
                .iter()
                .flatten()
                .chain(envelope)
                .chain([sum, last_peak])
        }
        values(self)
            .zip(values(other))
            .all(|(a, b)| a.to_bits() == b.to_bits())
    }
    /// History advancement for certified reconstruction. The envelope recurrence and rounding
    /// order match process(); gain/output arithmetic cannot affect history.
    #[cfg(feature = "seek-research")]
    #[allow(dead_code)] // Also compiled standalone by inspect_pcm_limiter.
    pub(super) fn advance_peaks(&mut self, peaks: &[f32; 32], tail: &[[f32; 32]; N]) {
        // Validate once per packet, not once per sample. Integer bit ordering
        // excludes negative zero, negative values and nonfinite inputs too.
        // Envelope history always comes from Q23 truncation (or initial +0).
        let bounded = peaks
            .iter()
            .chain([&self.last_peak, &self.envelope[LOOKAHEAD - 1]])
            .all(|value| value.to_bits() <= 128.0_f32.to_bits());
        if bounded {
            self.advance_scaled(peaks, tail);
        } else {
            self.advance_unscaled(peaks, tail);
        }
    }

    #[cfg(feature = "seek-research")]
    fn advance_scaled(&mut self, peaks: &[f32; 32], tail: &[[f32; 32]; N]) {
        // Keep the recurrence in Q23-scaled f32, removing scale/cast/unscale
        // from its dependency chain. Power-of-two scaling preserves rounding;
        // multiply each target by its coefficient BEFORE scaling to preserve
        // even subnormal target products. Nonzero history is >= 2^-23.
        // Inputs/history <=128 leave ample headroom below i32 saturation at
        // 256. Over 1024 convex updates, f32 rounding cannot consume that margin.
        // Only the recurrence is scaled: sum updates keep their original f32
        // units/order, and delay, envelope, last_peak retain the original layout.
        const SCALE: f32 = 8_388_608.0;
        const INVERSE: f32 = 1.0 / SCALE;
        let mut previous = self.envelope[LOOKAHEAD - 1] * SCALE;
        for &peak in peaks {
            let target = peak.max(self.last_peak);
            self.last_peak = peak;
            let attack = (target * ATTACK) * SCALE;
            let fast = (target * RELEASE_FAST) * SCALE;
            let slow = (target * RELEASE_SLOW) * SCALE;
            let target = target * SCALE;
            for slot in 0..LOOKAHEAD {
                let (weighted, decay) =
                    if target > previous + previous || target > previous.max(0.85 * SCALE) {
                        (attack, 1.0 - ATTACK)
                    } else if target > previous * 1.414 {
                        (fast, 1.0 - RELEASE_FAST)
                    } else {
                        (slow, 1.0 - RELEASE_SLOW)
                    };
                previous = (weighted + previous * decay).trunc();
                let next = previous * INVERSE;
                self.sum += next - self.envelope[slot];
                self.envelope[slot] = next;
            }
        }
        self.delay = *tail;
    }

    #[cfg(feature = "seek-research")]
    fn advance_unscaled(&mut self, peaks: &[f32; 32], tail: &[[f32; 32]; N]) {
        let mut previous = self.envelope[LOOKAHEAD - 1];
        for &peak in peaks {
            let target = peak.max(self.last_peak);
            self.last_peak = peak;
            for slot in 0..LOOKAHEAD {
                let coefficient = if target > previous + previous || target > previous.max(0.85) {
                    ATTACK
                } else if target > previous * 1.414 {
                    RELEASE_FAST
                } else {
                    RELEASE_SLOW
                };
                let filtered = target * coefficient + previous * (1.0 - coefficient);
                let next = (filtered * 8_388_608.0) as i32 as f32 * (1.0 / 8_388_608.0);
                self.sum += next - self.envelope[slot];
                self.envelope[slot] = next;
                previous = next;
            }
        }
        self.delay = *tail;
    }

    pub(super) fn process(&mut self, input: &[[f32; 256]; N], output: &mut [[f32; 256]; N]) {
        let mut previous = self.envelope[LOOKAHEAD - 1];
        for start in (0..256).step_by(LOOKAHEAD) {
            let peak = input
                .iter()
                .flat_map(|p| &p[start..start + LOOKAHEAD])
                .fold(0.0_f32, |a, &b| a.max(b.abs()));
            let target = peak.max(self.last_peak);
            self.last_peak = peak;
            for slot in 0..LOOKAHEAD {
                let coefficient = if target > previous + previous || target > previous.max(0.85) {
                    ATTACK
                } else if target > previous * 1.414 {
                    RELEASE_FAST
                } else {
                    RELEASE_SLOW
                };
                // Separate f32 products/addition, then signed Q23 truncation.
                let filtered = target * coefficient + previous * (1.0 - coefficient);
                let next = (filtered * 8_388_608.0) as i32 as f32 * (1.0 / 8_388_608.0);
                self.sum += next - self.envelope[slot];
                self.envelope[slot] = next;
                previous = next;
                let average = (self.sum / LOOKAHEAD as f32).max(1e-10);
                let gain = if average <= 0.85 {
                    1.0
                } else if average < 1.05 {
                    (1.0 / average) * 0.425 + 0.5
                } else if average < 1.25 {
                    (1.0 / average) * 0.6875 + 0.25
                } else {
                    1.0 / average
                };
                let index = start + slot;
                for channel in 0..N {
                    let delayed = if index < LOOKAHEAD {
                        self.delay[channel][index]
                    } else {
                        input[channel][index - LOOKAHEAD]
                    };
                    output[channel][index] = (delayed * gain).clamp(-1.0, 1.0);
                }
            }
        }
        for (history, plane) in self.delay.iter_mut().zip(input) {
            history.copy_from_slice(&plane[256 - LOOKAHEAD..]);
        }
    }
}

#[cfg(all(test, feature = "seek-research"))]
#[path = "limiter_tests.rs"]
mod tests;
