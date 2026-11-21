//! Gain-dependent low/high shelf pair; retain separate ARM64 operations.
use super::super::reverb::{Biquad, BiquadCoefficients};

#[derive(Debug, Clone)]
pub(super) struct Shelf {
    sample_rate: u32,
    pub(super) db: f32,
    pub(super) coefficients: [BiquadCoefficients; 2],
    filters: [[Biquad; 2]; 10],
}
impl Default for Shelf {
    fn default() -> Self {
        Self::with_sample_rate(48000)
    }
}
impl Shelf {
    pub(super) fn with_sample_rate(sample_rate: u32) -> Self {
        Self {
            sample_rate,
            db: 0.,
            coefficients: coefficients(0., sample_rate),
            filters: Default::default(),
        }
    }
}
impl Shelf {
    pub(super) fn process(&mut self, pcm: &mut [f32], channels: usize, gain_db: f32, shaping: u32) {
        let scale = 1. / ((1. - shaping as f32 / 32767.) * 60. + 20.);
        let db = (gain_db * scale).clamp(-1., 1.) * -6.;
        if db != self.db {
            self.db = db;
            self.coefficients = coefficients(db, self.sample_rate);
        }
        for frame in pcm.chunks_exact_mut(channels) {
            for (ch, x) in frame.iter_mut().enumerate() {
                *x = self.filters[ch][0].sample(*x, self.coefficients[0]);
                *x = self.filters[ch][1].sample(*x, self.coefficients[1]);
            }
        }
        for f in self.filters[..channels].iter_mut().flatten() {
            f.flush(true);
        }
    }
}

fn coefficients(db: f32, sample_rate: u32) -> [BiquadCoefficients; 2] {
    // Native rounded bilinear-transform constants (500 Hz and 4 kHz).
    let (low, high) = if sample_rate == 44100 {
        (0x3d11f4ff, 0x3e95fa07)
    } else {
        (0x3d0616d3, 0x3e8930a3)
    };
    let low = f32::from_bits(low);
    let high = f32::from_bits(high);
    let lo2 = low * low;
    let hi2 = high * high;
    let loq = low * std::f32::consts::SQRT_2;
    let hiq = high * std::f32::consts::SQRT_2;
    let x = (db / 20.) * std::f32::consts::LOG2_10;
    let fraction = x - libm::floorf(x);
    let gain = f32::from_bits(
        (((x + 127.) + (fraction - fraction * fraction) * -0.33971) * 8388608.) as u32,
    );
    let gain = if db < 0. { 1. / gain } else { gain };
    let root = libm::sqrtf(gain);
    let l = root * loq;
    let h = root * hiq;
    if db <= 0. {
        let high_norm = 1. / ((h + hi2) + gain);
        let g = gain * lo2;
        let low_norm = 1. / ((l + g) + 1.);
        [
            [
                (g - 1. + (g - 1.)) * low_norm,
                ((1. - l) + g) * low_norm,
                low_norm * ((loq + lo2) + 1.),
                low_norm * ((lo2 - 1.) + (lo2 - 1.)),
                low_norm * ((1. - loq) + lo2),
            ],
            [
                ((hi2 - gain) + (hi2 - gain)) * high_norm,
                high_norm * ((gain - h) + hi2),
                high_norm * ((hi2 + hiq) + 1.),
                high_norm * ((hi2 - 1.) + (hi2 - 1.)),
                high_norm * ((1. - hiq) + hi2),
            ],
        ]
    } else {
        let high_norm = 1. / ((hiq + hi2) + 1.);
        let low_norm = 1. / ((loq + lo2) + 1.);
        let g = gain * lo2;
        [
            [
                low_norm * ((lo2 - 1.) + (lo2 - 1.)),
                ((1. - loq) + lo2) * low_norm,
                low_norm * ((l + lo2) + 1.),
                ((g - 1.) + (g - 1.)) * low_norm,
                ((1. - l) + g) * low_norm,
            ],
            [
                ((hi2 - 1.) + (hi2 - 1.)) * high_norm,
                ((1. - hiq) + hi2) * high_norm,
                high_norm * (gain + (h + hi2)),
                high_norm * ((hi2 - gain) + (hi2 - gain)),
                ((gain - h) + hi2) * high_norm,
            ],
        ]
    }
}
