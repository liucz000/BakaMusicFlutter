//! Stereo balance after MBHL output gain, with a 10 ms ramp at 44.1/48/96 kHz.
use super::super::{Error, MAX_INPUT_FRAMES, bounded};

const RAMP: usize = 480;

/// Signed balance -10..=10: negative attenuates R, positive attenuates L.
/// Before the first process call, changes are immediate. Later changes ramp
/// from the current gains; repeating a target does not restart the ramp.
/// Clone keeps a partial ramp. Reset retains the selected value without a ramp.
#[derive(Clone, Debug)]
pub struct StereoBalance {
    ramp: usize,
    value: i32,
    applied: i32,
    current: [f32; 2],
    target: [f32; 2],
    step: [f32; 2],
    remaining: usize,
    started: bool,
}
impl Default for StereoBalance {
    fn default() -> Self {
        Self {
            ramp: RAMP,
            value: 0,
            applied: 0,
            current: [1.; 2],
            target: [1.; 2],
            step: [0.; 2],
            remaining: 0,
            started: false,
        }
    }
}
impl StereoBalance {
    pub fn new(value: i32) -> Result<Self, Error> {
        Self::with_sample_rate(value, 48000)
    }
    pub fn with_sample_rate(value: i32, sample_rate: u32) -> Result<Self, Error> {
        if !matches!(sample_rate, 44100 | 48000 | 96000) {
            return Err(Error::Profile);
        }
        let gains = gains(value)?;
        Ok(Self {
            ramp: sample_rate as usize / 100,
            value,
            applied: value,
            current: gains,
            target: gains,
            ..Self::default()
        })
    }
    pub fn value(&self) -> i32 {
        self.value
    }
    #[cfg(test)]
    pub(in crate::hpx) fn history_words(&self) -> [u32; 10] {
        [
            self.ramp as u32,
            self.applied as u32,
            self.remaining as u32,
            (1. / self.ramp as f32).to_bits(),
            self.current[0].to_bits(),
            self.current[1].to_bits(),
            self.step[0].to_bits(),
            self.step[1].to_bits(),
            self.target[0].to_bits(),
            self.target[1].to_bits(),
        ]
    }
    pub fn set_balance(&mut self, value: i32) -> Result<(), Error> {
        let target = gains(value)?;
        self.value = value;
        if !self.started {
            self.applied = value;
            self.target = target;
            self.current = target;
        }
        Ok(())
    }
    pub fn reset(&mut self) {
        self.applied = self.value;
        self.target = gains(self.value).unwrap();
        self.current = self.target;
        self.step = [0.; 2];
        self.remaining = 0;
        self.started = false;
    }
    /// Interleaved stereo, 1..=1024 frames; invalid input is transactional.
    /// No delay, clipping, allocation or additional smoothing is introduced.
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
    pub(in crate::hpx) fn process_validated(&mut self, pcm: &mut [f32]) {
        self.started = true;
        if self.applied != self.value {
            self.applied = self.value;
            self.target = gains(self.value).unwrap();
            self.step = std::array::from_fn(|e| {
                (self.target[e] - self.current[e]) * (1. / self.ramp as f32)
            });
            self.remaining = self.ramp;
        }
        let ramp = self.remaining.min(pcm.len() / 2);
        for ear in 0..2 {
            let n = if self.step[ear] != 0. { ramp } else { 0 };
            for frame in pcm[..n * 2].as_chunks_mut::<2>().0.iter_mut() {
                self.current[ear] += self.step[ear];
                frame[ear] *= self.current[ear];
            }
            // The final ramp sample used the accumulated gain; snapping applies
            // only to subsequent samples. Keep the native non-fused ordering.
            if n > 0 && ramp == self.remaining {
                self.current[ear] = self.target[ear];
            }
            if self.current[ear] != 1. {
                for frame in pcm[n * 2..].as_chunks_mut::<2>().0.iter_mut() {
                    frame[ear] *= self.current[ear];
                }
            }
        }
        self.remaining -= ramp;
    }
}

fn gains(value: i32) -> Result<[f32; 2], Error> {
    if !(-10..=10).contains(&value) {
        return Err(Error::Profile);
    }
    // cos(k*pi/20), rounded to four decimal places. These are arithmetic
    // attenuation factors, independent of any room or headphone model.
    #[allow(clippy::approx_constant)] // Deliberate four-decimal quantization.
    const ATTENUATION: [f32; 11] = [
        1., 0.9877, 0.9511, 0.8910, 0.8090, 0.7071, 0.5878, 0.4540, 0.3090, 0.1564, 0.,
    ];
    let gain = ATTENUATION[value.unsigned_abs() as usize];
    Ok(if value > 0 { [gain, 1.] } else { [1., gain] })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[ignore = "requires private original-SDK trace via BAKA_HPX_BALANCE_TRACE"]
    fn original_sdk_balance_history() {
        let base = std::env::var("BAKA_HPX_BALANCE_TRACE").unwrap();
        let read = |suffix: &str| -> Vec<u32> {
            let data = std::fs::read(format!("{base}.balance-{suffix}")).unwrap();
            assert!(data.len().is_multiple_of(4));
            data.as_chunks::<4>()
                .0
                .iter()
                .map(|b| u32::from_le_bytes(*b))
                .collect()
        };
        let initial = read("initial");
        let history = read("history");
        let input = read("input");
        let output = read("output");
        assert_eq!(initial.len(), 10);
        assert!(!history.is_empty() && history.len().is_multiple_of(10));
        assert_eq!(input.len(), history.len() / 10 * 64);
        assert_eq!(output.len(), input.len());
        let mut p = StereoBalance::new(initial[1] as i32).unwrap();
        for (i, h) in history.as_chunks::<10>().0.iter().enumerate() {
            p.set_balance(h[1] as i32).unwrap();
            let mut x: Vec<_> = input[i * 64..i * 64 + 64]
                .iter()
                .copied()
                .map(f32::from_bits)
                .collect();
            p.process_in_place(&mut x).unwrap();
            assert_eq!(
                x.iter().map(|x| x.to_bits()).collect::<Vec<_>>(),
                output[i * 64..i * 64 + 64],
                "PCM block {i}"
            );
            let actual = [
                480,
                p.applied as u32,
                p.remaining as u32,
                (1_f32 / 480.).to_bits(),
                p.current[0].to_bits(),
                p.current[1].to_bits(),
                p.step[0].to_bits(),
                p.step[1].to_bits(),
                p.target[0].to_bits(),
                p.target[1].to_bits(),
            ];
            assert_eq!(actual, *h, "history block {i}");
        }
    }

    #[test]
    fn controls_follow_rounded_cosine_and_reject_out_of_range() {
        for value in -10_i32..=10 {
            let expected = ((f64::cos(value.abs() as f64 * std::f64::consts::PI / 20.) * 10000.)
                .round()
                / 10000.) as f32;
            let mut p = StereoBalance::new(value).unwrap();
            let mut x = [1., 1.];
            p.process_in_place(&mut x).unwrap();
            assert_eq!(x[usize::from(value <= 0)], expected);
            assert_eq!(x[usize::from(value > 0)], 1.);
        }
        for value in [i32::MIN, -11, 11, i32::MAX] {
            assert!(StereoBalance::new(value).is_err());
        }
    }

    #[test]
    fn retarget_repeat_clone_reset_and_invalid_input() {
        let mut p = StereoBalance::new(0).unwrap();
        p.process_in_place(&mut [1.; 2]).unwrap();
        p.set_balance(10).unwrap();
        let mut first = [1.; 34];
        p.process_in_place(&mut first).unwrap();
        assert_eq!(first[0], 1. - 1. / 480.);
        let before = p.clone();
        assert_eq!(p.set_balance(11), Err(Error::Profile));
        assert_eq!(p.process_in_place(&mut [0.; 3]), Err(Error::Buffer));
        let mut bad = [1., f32::NAN];
        assert_eq!(p.process_in_place(&mut bad), Err(Error::Samples));
        assert_eq!(bad[0], 1.);
        p.set_balance(10).unwrap();
        let mut clone = before;
        for _ in 0..2 {
            let mut a = [1.; 512];
            let mut b = a;
            p.process_in_place(&mut a).unwrap();
            clone.process_in_place(&mut b).unwrap();
            assert_eq!(a, b);
        }
        assert_eq!(p.current, [0., 1.]);
        p.set_balance(-10).unwrap();
        p.process_in_place(&mut [1.; 34]).unwrap();
        let left = p.current[0];
        p.set_balance(0).unwrap();
        let mut a = [1.; 2];
        p.process_in_place(&mut a).unwrap();
        assert_eq!(a[0], left + (1. - left) * (1. / 480.));
        p.reset();
        let mut a = [1.; 2];
        p.process_in_place(&mut a).unwrap();
        assert_eq!(a, [1., 1.]);
    }

    #[test]
    fn ramp_end_and_chunk_size_are_exact() {
        let mut p = StereoBalance::new(0).unwrap();
        p.process_in_place(&mut [1.; 2]).unwrap();
        p.set_balance(10).unwrap();
        let mut reference = vec![1.; 1024 * 2];
        let mut whole = p.clone();
        whole.process_in_place(&mut reference).unwrap();
        let mut accumulated = 1.;
        for _ in 0..480 {
            accumulated -= 1. / 480.;
        }
        assert_eq!(reference[479 * 2], accumulated);
        assert_eq!(reference[480 * 2], 0.);
        for size in [1, 17, 32, 255, 480, 1024] {
            let mut p = p.clone();
            let mut x = vec![1.; 2048];
            for part in x.chunks_mut(size * 2) {
                p.process_in_place(part).unwrap();
            }
            assert_eq!(x, reference);
        }
    }
}
