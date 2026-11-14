//! Native PCM analysis ported from JIZURA v0.13.0 src/10_audio.js (MIT).
//! PCM remains on the audio thread. Only bounded energy/tempo observations are
//! shared with rendering; pass-through/offload audio is never converted for PV.
#![cfg_attr(not(any(target_os = "android", test)), allow(dead_code))]
use std::collections::VecDeque;
use std::sync::{
    Mutex, OnceLock,
    atomic::{AtomicUsize, Ordering},
};

const RATE: f64 = 50.;
const MAX_FRAMES: usize = 1600;
static OWNERS: AtomicUsize = AtomicUsize::new(0);
static AUDIO: OnceLock<Mutex<Analyzer>> = OnceLock::new();
static LAST: Mutex<(f64, Observation)> = Mutex::new((
    f64::NEG_INFINITY,
    Observation {
        available: false,
        bpm: 0.,
        confidence: 0.,
        energy: 0.,
        pulse: 0.,
        beat: -1,
    },
));
fn audio() -> &'static Mutex<Analyzer> {
    AUDIO.get_or_init(Default::default)
}

#[derive(Clone, Copy, Default, Debug)]
pub(crate) struct Observation {
    pub available: bool,
    pub bpm: f64,
    pub confidence: f64,
    pub energy: f64,
    pub pulse: f64,
    pub beat: i64,
}

#[derive(Clone, Copy)]
struct Envelope {
    time: f64,
    energy: f64,
    flux: f64,
    onset: f64,
}

#[derive(Default)]
pub(crate) struct Analyzer {
    frames: VecDeque<Envelope>,
    rate: usize,
    channels: usize,
    encoding: i32,
    expected: f64,
    partial_start: f64,
    samples: usize,
    sum: f64,
    high: f64,
    prev_hp: f64,
    prev_x: f64,
    processed: usize,
    period: f64,
    phase: f64,
    confidence: f64,
    p95: f64,
}

impl Analyzer {
    fn push(&mut self, x: f64, time: f64) {
        if self.samples == 0 {
            self.partial_start = time;
        }
        self.sum += x * x;
        let hp = 0.92 * (self.prev_hp + x - self.prev_x);
        self.prev_hp = hp;
        self.prev_x = x;
        self.high += hp * hp;
        self.samples += 1;
        let hop = ((self.rate as f64 / RATE).round() as usize).max(1);
        if self.samples < hop {
            return;
        }
        let energy = (self.sum / self.samples as f64).sqrt();
        let flux = (self.high / self.samples as f64).sqrt();
        let count = self.frames.len().min(4);
        let mean = self
            .frames
            .iter()
            .rev()
            .take(count)
            .map(|f| (1e-4 + f.flux).ln())
            .sum::<f64>()
            / count.max(1) as f64;
        let onset = if count == 0 {
            0.
        } else {
            ((1e-4 + flux).ln() - mean).max(0.)
        };
        self.frames.push_back(Envelope {
            time: self.partial_start,
            energy,
            flux,
            onset,
        });
        if self.frames.len() > MAX_FRAMES {
            self.frames.pop_front();
        }
        self.samples = 0;
        self.sum = 0.;
        self.high = 0.;
        self.processed += 1;
        if self.processed.is_multiple_of(25) {
            self.estimate();
        }
    }

    fn estimate(&mut self) {
        let mut energy: Vec<_> = self.frames.iter().map(|f| f.energy).collect();
        energy.sort_by(f64::total_cmp);
        self.p95 = energy
            .get(energy.len() * 95 / 100)
            .copied()
            .unwrap_or(1.)
            .max(1e-8);
        if self.frames.len() < 200 {
            return;
        }
        let onset: Vec<_> = self.frames.iter().map(|f| f.onset).collect();
        let total: f64 = onset.iter().map(|v| v * v).sum();
        if total < 1e-6 {
            self.period = 0.;
            self.confidence = 0.;
            return;
        }
        let lo = (RATE * 60. / 180.).round() as usize;
        let hi = (RATE * 60. / 70.).round() as usize;
        let mut scores = [0.; 48];
        let mut best = 0.;
        let mut lag = 0;
        for current in lo..=hi {
            let sum: f64 = (current..onset.len())
                .map(|i| onset[i] * onset[i - current])
                .sum();
            let bpm = 60. * RATE / current as f64;
            let weight = (-0.5 * ((bpm / 125.).log2() / 0.7).powi(2)).exp();
            scores[current] = sum * weight;
            if scores[current] > best {
                best = scores[current];
                lag = current;
            }
        }
        if lag == 0 {
            return;
        }
        self.confidence = (best / total).clamp(0., 1.);
        if self.confidence < 0.25 {
            self.period = 0.;
            return;
        }
        let (a, b, c) = (scores[lag - 1], scores[lag], scores[lag + 1]);
        let divisor = a - 2. * b + c;
        let lag_f = lag as f64
            + if divisor.abs() < 1e-9 {
                0.
            } else {
                (0.5 * (a - c) / divisor).clamp(-0.5, 0.5)
            };
        let mut phase = 0.;
        let mut phase_score = -1.;
        for half in 0..(lag_f * 2.).ceil() as usize {
            let mut score = 0.;
            let mut t = half as f64 / 2.;
            while (t.round() as usize) < onset.len() {
                score += onset[t.round() as usize];
                t += lag_f;
            }
            if score > phase_score {
                phase_score = score;
                phase = half as f64 / 2.;
            }
        }
        self.period = lag_f / RATE * 1_000_000.;
        self.phase = self.frames.front().map_or(0., |f| f.time) + phase / RATE * 1_000_000.;
        // Window eviction must not restart the beat number every 32 seconds.
        self.phase = self.phase.rem_euclid(self.period);
    }

    fn at(&self, time: f64) -> Observation {
        if !time.is_finite() || self.frames.is_empty() {
            return Observation::default();
        }
        let mut lo = 0;
        let mut hi = self.frames.len();
        while lo < hi {
            let mid = (lo + hi) / 2;
            if self.frames[mid].time <= time {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if lo == 0 {
            return Observation::default();
        }
        let f = self.frames[lo - 1];
        if time - f.time > 250_000. {
            return Observation::default();
        }
        let beat = if self.period > 0. {
            ((time - self.phase) / self.period).floor() as i64
        } else {
            -1
        };
        let pulse = if beat >= 0 {
            (-((time - self.phase) % self.period) / 1_000_000. * 16.).exp()
        } else {
            (f.onset / 3.).min(1.) * (-(time - f.time) / 1_000_000. * 16.).exp()
        };
        Observation {
            available: true,
            bpm: if self.period > 0. {
                60_000_000. / self.period
            } else {
                0.
            },
            confidence: self.confidence,
            energy: (f.energy / self.p95.max(1e-8)).clamp(0., 1.),
            pulse,
            beat,
        }
    }

    pub(crate) fn feed(
        &mut self,
        bytes: &[u8],
        rate: usize,
        channels: usize,
        encoding: i32,
        time: f64,
    ) {
        let width = match encoding {
            2 => 2,
            3 => 1,
            4 | 805306368 => 4,
            536870912 => 3,
            _ => return,
        };
        if !(8000..=384000).contains(&rate)
            || !(1..=32).contains(&channels)
            || !time.is_finite()
            || time < 0.
        {
            return;
        }
        if self.rate != rate
            || self.channels != channels
            || self.encoding != encoding
            || (time - self.expected).abs() > 100_000.
        {
            *self = Self {
                rate,
                channels,
                encoding,
                ..Self::default()
            };
        }
        let stride = width * channels;
        let count = bytes.len() / stride;
        for (i, frame) in bytes.chunks_exact(stride).enumerate() {
            let mut mono = 0.;
            for sample in frame.chunks_exact(width) {
                let x = match encoding {
                    2 => i16::from_le_bytes([sample[0], sample[1]]) as f64 / 32768.,
                    3 => (sample[0] as f64 - 128.) / 128.,
                    4 => f32::from_le_bytes(sample.try_into().unwrap_or([0; 4])) as f64,
                    536870912 => {
                        ((i32::from_le_bytes([0, sample[0], sample[1], sample[2]])) >> 8) as f64
                            / 8388608.
                    }
                    _ => {
                        i32::from_le_bytes(sample.try_into().unwrap_or([0; 4])) as f64 / 2147483648.
                    }
                };
                mono += if x.is_finite() { x.clamp(-1., 1.) } else { 0. };
            }
            self.push(
                mono / channels as f64,
                time + i as f64 / rate as f64 * 1_000_000.,
            );
        }
        self.expected = time + count as f64 / rate as f64 * 1_000_000.;
    }
}

#[cfg(target_os = "android")]
pub(crate) fn feed(bytes: &[u8], rate: usize, channels: usize, encoding: i32, time: f64) {
    if OWNERS.load(Ordering::Relaxed) == 0 {
        return;
    }
    if let Ok(mut analyzer) = audio().try_lock() {
        analyzer.feed(bytes, rate, channels, encoding, time);
    }
}
pub(crate) fn reset() {
    if let Ok(mut a) = audio().try_lock() {
        *a = Analyzer::default();
    }
    if let Ok(mut last) = LAST.try_lock() {
        *last = (f64::NEG_INFINITY, Observation::default());
    }
}
pub(crate) fn observe(time: f64) -> Observation {
    if let Ok(a) = audio().try_lock() {
        let result = a.at(time);
        if let Ok(mut last) = LAST.try_lock() {
            *last = (time, result);
        }
        result
    } else {
        // Analysis may briefly own the PCM lock. Keep a recent rendered
        // observation rather than flashing back to the lyric-only layout.
        LAST.try_lock()
            .ok()
            .filter(|last| (time - last.0).abs() < 100_000.)
            .map_or_else(Observation::default, |last| last.1)
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn baka_pv_audio_acquire() {
    if OWNERS.fetch_add(1, Ordering::Relaxed) == 0 {
        reset();
    }
}
#[unsafe(no_mangle)]
pub extern "C" fn baka_pv_audio_release() {
    let _ = OWNERS.try_update(Ordering::Relaxed, Ordering::Relaxed, |n| n.checked_sub(1));
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn float_pcm_is_finite_and_format_or_seek_changes_reset_history() {
        let mut a = Analyzer::default();
        let bytes: Vec<_> = [f32::NAN, f32::INFINITY, 0.5, -0.5]
            .into_iter()
            .cycle()
            .take(9600)
            .flat_map(f32::to_le_bytes)
            .collect();
        a.feed(&bytes, 48000, 2, 4, 0.);
        let o = a.at(80_000.);
        assert!(o.available && o.energy.is_finite() && o.pulse.is_finite());
        a.feed(&[0; 1920], 48000, 1, 2, 5_000_000.);
        assert!(!a.at(80_000.).available);
        assert_eq!(a.at(5_000_000.).bpm, 0.);
        let before = a.frames.len();
        a.feed(&[0; 256], 48000, 0, 2, 5_020_000.);
        a.feed(&[0; 256], 48000, 1, 99, 5_020_000.);
        assert_eq!(a.frames.len(), before);
    }
    #[test]
    fn actual_pcm_detects_120_bpm_and_silence_has_no_fake_tempo() {
        let mut a = Analyzer::default();
        let samples: Vec<u8> = (0..48000 * 12)
            .flat_map(|i| {
                let x = if i % 24000 < 480 {
                    ((i as f32 * 0.2).sin() * 24000.) as i16
                } else {
                    0
                };
                x.to_le_bytes()
            })
            .collect();
        for (i, chunk) in samples.chunks(9600).enumerate() {
            a.feed(chunk, 48000, 1, 2, i as f64 * 100_000.);
        }
        let status = a.at(11_900_000.);
        assert!(status.available);
        assert!((status.bpm - 120.).abs() < 3., "{status:?}");
        assert!(status.confidence > 0.5);
        assert!(!a.at(20_000_000.).available);
        a.feed(&vec![0; 48000 * 2 * 5], 48000, 1, 2, 40_000_000.);
        assert_eq!(a.at(44_900_000.).bpm, 0.);
    }
}
