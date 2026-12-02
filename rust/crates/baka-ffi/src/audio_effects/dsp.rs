//! RBJ filters and a streaming, K-weighted gated loudness controller. The latter
//! is a momentary listening aid, not an integrated EBU R128 certification meter.
use super::{Band, Filter, Preferences};
use std::f64::consts::PI;
#[derive(Clone, Copy, Debug)]
struct Coeff {
    b: [f64; 3],
    a: [f64; 2],
}
impl Coeff {
    fn new(band: &Band, rate: u32) -> Self {
        let w = 2. * PI * band.frequency_hz.min(rate as f64 * 0.49) / rate as f64;
        let (c, s) = (w.cos(), w.sin());
        let alpha = s / (2. * band.q);
        let a = 10f64.powf(band.gain_db / 40.);
        let sq = 2. * a.sqrt() * alpha;
        let (b0, b1, b2, a0, a1, a2) = match band.r#type {
            Filter::Peaking => (
                1. + alpha * a,
                -2. * c,
                1. - alpha * a,
                1. + alpha / a,
                -2. * c,
                1. - alpha / a,
            ),
            Filter::LowPass => (
                (1. - c) / 2.,
                1. - c,
                (1. - c) / 2.,
                1. + alpha,
                -2. * c,
                1. - alpha,
            ),
            Filter::HighPass => (
                (1. + c) / 2.,
                -(1. + c),
                (1. + c) / 2.,
                1. + alpha,
                -2. * c,
                1. - alpha,
            ),
            Filter::LowShelf => (
                a * ((a + 1.) - (a - 1.) * c + sq),
                2. * a * ((a - 1.) - (a + 1.) * c),
                a * ((a + 1.) - (a - 1.) * c - sq),
                (a + 1.) + (a - 1.) * c + sq,
                -2. * ((a - 1.) + (a + 1.) * c),
                (a + 1.) + (a - 1.) * c - sq,
            ),
            Filter::HighShelf => (
                a * ((a + 1.) + (a - 1.) * c + sq),
                -2. * a * ((a - 1.) + (a + 1.) * c),
                a * ((a + 1.) + (a - 1.) * c - sq),
                (a + 1.) - (a - 1.) * c + sq,
                2. * ((a - 1.) - (a + 1.) * c),
                (a + 1.) - (a - 1.) * c - sq,
            ),
        };
        Self {
            b: [b0 / a0, b1 / a0, b2 / a0],
            a: [a1 / a0, a2 / a0],
        }
    }
    #[cfg(any(target_os = "android", test))]
    fn run(self, x: f64, z: &mut [f64; 2]) -> f64 {
        let y = self.b[0] * x + z[0];
        z[0] = self.b[1] * x - self.a[0] * y + z[1];
        z[1] = self.b[2] * x - self.a[1] * y;
        y
    }
    fn db(self, hz: f64, rate: u32) -> f64 {
        let w = 2. * PI * hz / rate as f64;
        let magnitude = |v: &[f64]| {
            let (re, im) = v.iter().enumerate().fold((0., 0.), |(re, im), (i, k)| {
                (re + k * (w * i as f64).cos(), im - k * (w * i as f64).sin())
            });
            re * re + im * im
        };
        10. * (magnitude(&self.b) / magnitude(&[1., self.a[0], self.a[1]]))
            .max(1e-20)
            .log10()
    }
}
pub(super) fn response(p: &Preferences, rate: u32) -> Vec<[f64; 2]> {
    (0..=200)
        .map(|i| {
            let hz = 20. * ((rate as f64 * 0.49).min(20000.) / 20.).powf(i as f64 / 200.);
            let db = if p.equalizer_enabled {
                p.preamp_db
                    + p.postamp_db
                    + p.bands
                        .iter()
                        .filter(|b| b.enabled)
                        .map(|b| Coeff::new(b, rate).db(hz, rate))
                        .sum::<f64>()
            } else {
                0.
            };
            [hz, db]
        })
        .collect()
}
#[cfg(any(target_os = "android", test))]
struct Delay {
    data: Vec<f64>,
    pos: usize,
}
#[cfg(any(target_os = "android", test))]
impl Delay {
    fn new(size: usize) -> Self {
        Self {
            data: vec![0.; size.max(1)],
            pos: 0,
        }
    }
    fn tick(&mut self, x: f64, feedback: f64) -> f64 {
        let y = self.data[self.pos];
        self.data[self.pos] = (x + y * feedback).clamp(-8., 8.);
        self.pos = (self.pos + 1) % self.data.len();
        y
    }
}
#[cfg(any(target_os = "android", test))]
pub(super) struct Session {
    rate: u32,
    channels: usize,
    prefs: Preferences,
    filters: Vec<Coeff>,
    states: Vec<Vec<[f64; 2]>>,
    hall: Vec<Vec<Delay>>,
    reverb: Vec<Delay>,
    k: [Coeff; 2],
    ks: Vec<[[f64; 2]; 2]>,
    energy: f64,
    reference_energy: f64,
    gain: f64,
    compressor: f64,
    limiter_gain: f64,
    transition: f64,
    previous: Vec<f64>,
}
#[cfg(any(target_os = "android", test))]
impl Session {
    pub fn new(rate: u32, channels: usize, prefs: Preferences) -> Result<Self, String> {
        if !(8000..=384000).contains(&rate) || !(1..=16).contains(&channels) {
            return Err("audio_effects_unsupported_format".into());
        }
        let band = |kind, hz, gain, q| Band {
            r#type: kind,
            frequency_hz: hz,
            gain_db: gain,
            q,
            enabled: true,
        };
        let mut s = Self {
            rate,
            channels,
            prefs: prefs.clone(),
            filters: vec![],
            states: vec![],
            hall: (0..channels)
                .map(|ch| {
                    [0.0297, 0.0371, 0.0411, 0.0437]
                        .into_iter()
                        .map(|sec| Delay::new((rate as f64 * (sec + ch as f64 * 0.00031)) as usize))
                        .collect()
                })
                .collect(),
            reverb: (0..channels)
                .map(|ch| Delay::new((rate as f64 * (0.071 + ch as f64 * 0.0017)) as usize))
                .collect(),
            k: [
                Coeff::new(&band(Filter::HighShelf, 1681.974, 4., 0.707), rate),
                Coeff::new(&band(Filter::HighPass, 38.135, 0., 0.5003), rate),
            ],
            ks: vec![[[0.; 2]; 2]; channels],
            energy: 0.,
            reference_energy: 0.,
            gain: 1.,
            compressor: 1.,
            limiter_gain: 1.,
            transition: 1.,
            previous: vec![0.; channels],
        };
        s.configure(prefs);
        Ok(s)
    }
    fn configure(&mut self, p: Preferences) {
        if self.prefs.hall_enabled != p.hall_enabled {
            for delays in &mut self.hall {
                for delay in delays {
                    delay.data.fill(0.);
                    delay.pos = 0;
                }
            }
        }
        if self.prefs.reverb_enabled != p.reverb_enabled {
            for delay in &mut self.reverb {
                delay.data.fill(0.);
                delay.pos = 0;
            }
        }
        if self.prefs.loudness_enabled != p.loudness_enabled {
            self.energy = 0.;
            self.reference_energy = 0.;
            self.gain = 1.;
            self.ks.fill([[0.; 2]; 2]);
        }
        if self.prefs.compressor_enabled != p.compressor_enabled {
            self.compressor = 1.;
        }
        self.filters = p
            .bands
            .iter()
            .filter(|b| b.enabled)
            .map(|b| Coeff::new(b, self.rate))
            .collect();
        self.states = vec![vec![[0.; 2]; self.filters.len()]; self.channels];
        self.prefs = p;
    }
    pub fn process(&mut self, samples: &mut [f32], p: &Preferences) {
        if self.prefs != *p {
            self.configure(p.clone());
            self.transition = 0.;
        }
        if !p.enabled() {
            self.limiter_gain = 1.;
            if let Some(last) = samples.chunks_exact(self.channels).last() {
                for (previous, sample) in self.previous.iter_mut().zip(last) {
                    *previous = *sample as f64;
                }
            }
            return;
        }
        let pre = 10f64.powf(p.preamp_db / 20.);
        let post = 10f64.powf(p.postamp_db / 20.);
        let makeup = 10f64.powf(5. / 20.);
        let energy_alpha = 1. - (-1. / (self.rate as f64 * 0.4)).exp();
        let smooth = 1. - (-1. / (self.rate as f64 * 0.5)).exp();
        let limiter_ceiling = 10f64.powf(-1. / 20.);
        let limiter_release = 1. - (-1. / (self.rate as f64 * 0.08)).exp();
        for frame in samples.chunks_exact_mut(self.channels) {
            for (ch, x) in frame.iter_mut().enumerate() {
                let original = *x as f64;
                let mut y = original;
                if p.equalizer_enabled {
                    y *= pre;
                    for (i, c) in self.filters.iter().enumerate() {
                        y = c.run(y, &mut self.states[ch][i]);
                    }
                    y *= post;
                }
                if p.hall_enabled {
                    let wet = self.hall[ch]
                        .iter_mut()
                        .map(|d| d.tick(y * 0.25, 0.25 + p.room_size * 0.7))
                        .sum::<f64>();
                    y = y * (1. - p.wet_mix) + wet * p.wet_mix;
                }
                if p.reverb_enabled {
                    y = y * 0.8 + self.reverb[ch].tick(y, 0.62) * 0.2;
                }
                *x = if y.is_finite() { y as f32 } else { 0. };
            }

            if p.compressor_enabled {
                let peak = frame.iter().map(|v| v.abs() as f64).fold(0., f64::max);
                let db = 20. * peak.max(1e-12).log10();
                let cg = if db > -15. {
                    10f64.powf(((-15. + (db + 15.) / 3.) - db) / 20.)
                } else {
                    1.
                };
                let ca = 1.
                    - (-1. / (self.rate as f64 * if cg < self.compressor { 0.020 } else { 0.200 }))
                        .exp();
                self.compressor += (cg - self.compressor) * ca;
                {
                    for x in frame.iter_mut() {
                        *x = (*x as f64 * self.compressor * makeup) as f32;
                    }
                }
            }
            if p.loudness_enabled {
                let mut power = 0.;
                for (ch, x) in frame.iter().enumerate() {
                    let v = self.k[0].run(*x as f64, &mut self.ks[ch][0]);
                    let v = self.k[1].run(v, &mut self.ks[ch][1]);
                    power += v * v;
                }
                self.energy += (power - self.energy) * energy_alpha;
                let lufs = -0.691 + 10. * self.energy.max(1e-15).log10();
                if lufs > -70. {
                    self.reference_energy +=
                        (self.energy - self.reference_energy) * (energy_alpha * 0.1);
                }
                let relative = -0.691 + 10. * self.reference_energy.max(1e-15).log10() - 10.;
                let wanted = if lufs > -70. && lufs > relative {
                    10f64.powf(((p.target_lufs as f64 - lufs).clamp(-24., 12.)) / 20.)
                } else {
                    1.
                };
                self.gain += (wanted - self.gain) * smooth;
            }
            self.transition = (self.transition + 1. / (self.rate as f64 * 0.01)).min(1.);
            let mut peak = 0_f64;
            for (ch, x) in frame.iter_mut().enumerate() {
                let mut y = *x as f64;
                y *= if p.loudness_enabled { self.gain } else { 1. };
                if !y.is_finite() {
                    y = 0.;
                }
                y = self.previous[ch] * (1. - self.transition) + y * self.transition;
                *x = y as f32;
                peak = peak.max(y.abs());
            }
            let target_limiter_gain = if peak > limiter_ceiling {
                limiter_ceiling / peak
            } else {
                1.
            };
            if target_limiter_gain < self.limiter_gain {
                self.limiter_gain = target_limiter_gain;
            } else {
                self.limiter_gain += (target_limiter_gain - self.limiter_gain) * limiter_release;
            }
            for (ch, x) in frame.iter_mut().enumerate() {
                let y = (*x as f64 * self.limiter_gain).clamp(-1., 1.);
                self.previous[ch] = y;
                *x = y as f32;
            }
        }
    }
}
