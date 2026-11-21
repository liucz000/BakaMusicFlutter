//! Scalar Rust implementation of the SDK SIMD real-FFT arithmetic order.
//! 512/1024 real samples use half-size complex transforms, then conjugate pairing.
use super::{BLOCK_FRAMES, FFT_SIZE};

#[derive(Debug, Clone, Copy, Default)]
pub(super) struct Complex {
    pub re: f32,
    pub im: f32,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn real_transform_matches_independent_dft_and_overlap_add() {
        let fft = RealFft::new();
        let mut seed = 491_u32;
        let mut previous = [0.; BLOCK_FRAMES];
        let mut overlap = [0.; BLOCK_FRAMES];
        let mut scratch = [0.; FFT_SIZE];
        let mut spectrum = [Complex::default(); BLOCK_FRAMES + 1];
        let mut output = [0.; BLOCK_FRAMES];
        for _ in 0..4 {
            let input: [f32; FFT_SIZE] = std::array::from_fn(|_| {
                seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                (seed >> 8) as f32 / 16777216. - 0.5
            });
            fft.forward(&input, &mut spectrum, &mut scratch);
            for (k, actual) in spectrum.iter().enumerate() {
                let mut real = 0.;
                let mut imag = 0.;
                for (i, &x) in input.iter().enumerate() {
                    let phase = -2. * std::f64::consts::PI * (k * i) as f64 / FFT_SIZE as f64;
                    real += f64::from(x) * phase.cos();
                    imag += f64::from(x) * phase.sin();
                }
                assert!((real - f64::from(actual.re)).abs() < 0.00001);
                assert!((imag - f64::from(actual.im)).abs() < 0.00001);
            }
            fft.inverse_ola(&spectrum, &mut output, &mut overlap, &mut scratch);
            for i in 0..BLOCK_FRAMES {
                assert!((output[i] - (previous[i] + input[i])).abs() < 0.000001);
            }
            previous.copy_from_slice(&input[BLOCK_FRAMES..]);
        }
    }
    #[test]
    fn noise_transform_matches_independent_dft() {
        let fft = NoiseFft::new();
        let input: [f32; 1024] =
            std::array::from_fn(|i| ((i * 491 + 31) % 997) as f32 / 997. - 0.5);
        let mut out = [Complex::default(); 513];
        fft.forward(&input, &mut out, &mut [0.; 1024]);
        for (k, actual) in out.iter().enumerate() {
            let mut re = 0.;
            let mut im = 0.;
            for (i, &x) in input.iter().enumerate() {
                let angle = -2. * std::f64::consts::PI * (k * i) as f64 / 1024.;
                re += f64::from(x) * angle.cos();
                im += f64::from(x) * angle.sin();
            }
            assert!((re - f64::from(actual.re)).abs() < 0.00002);
            assert!((im - f64::from(actual.im)).abs() < 0.00002);
        }
    }
}
impl Complex {
    pub fn add_product(&mut self, a: Self, b: Self) {
        self.re += a.re * b.re - a.im * b.im;
        // AArch64 fadd combines the products before adding the accumulator.
        // The decompiled C incorrectly reassociates the imaginary expression.
        self.im += a.re * b.im + a.im * b.re;
    }
}

#[derive(Debug)]
pub(super) struct Transform<const HALF: usize, const QUARTER: usize> {
    twiddles: [[f32; 2]; QUARTER],
    post: [[f32; 2]; QUARTER],
    reverse: [usize; HALF],
}
pub(super) type RealFft = Transform<256, 128>;
pub(super) type NoiseFft = Transform<512, 256>;

impl<const HALF: usize, const QUARTER: usize> Transform<HALF, QUARTER> {
    pub(super) fn new() -> Self {
        let twiddles = std::array::from_fn(|k| {
            if k == 0 {
                [1., 0.]
            } else if k == HALF / 4 {
                [0., -1.]
            } else {
                let angle = ((k as f64 * std::f64::consts::PI) / HALF as f64) * (-2.);
                [libm::cos(angle) as f32, libm::sin(angle) as f32]
            }
        });
        let post = std::array::from_fn(|k| {
            let angle = (k as f64 * std::f64::consts::PI) / HALF as f64;
            [-(libm::sin(angle) as f32), -(libm::cos(angle) as f32)]
        });
        Self {
            twiddles,
            post,
            reverse: std::array::from_fn(|i| i.reverse_bits() >> (usize::BITS - HALF.ilog2())),
        }
    }
    fn full(&self, input: &[f32], out: &mut [f32]) {
        for (i, &j) in self.reverse.iter().enumerate() {
            out[i] = input.get(j * 2).copied().unwrap_or(0.);
            out[HALF + i] = input.get(j * 2 + 1).copied().unwrap_or(0.);
        }
        // Stage one has no multiplies. SIMD packs stages one/two differently,
        // but the same pairs, twiddles and separate arithmetic reach stage three.
        for base in (0..HALF).step_by(2) {
            for offset in [0, HALF] {
                let a = out[offset + base];
                let b = out[offset + base + 1];
                out[offset + base] = a + b;
                out[offset + base + 1] = a - b;
            }
        }
        let mut width = 4;
        while width <= HALF {
            let half = width / 2;
            for base in (0..HALF).step_by(width) {
                for k in 0..half {
                    let [c, s] = self.twiddles[k * HALF / width];
                    let a = base + k;
                    let b = a + half;
                    let real = c * out[b] - s * out[HALF + b];
                    let imag = s * out[b] + c * out[HALF + b];
                    let ar = out[a];
                    let ai = out[HALF + a];
                    out[a] = ar + real;
                    out[b] = ar - real;
                    out[HALF + a] = ai + imag;
                    out[HALF + b] = ai - imag;
                }
            }
            width *= 2;
        }
        let real = out[0];
        let imag = out[HALF];
        out[0] = real + imag;
        out[HALF] = real - imag;
        for k in 1..QUARTER {
            let j = HALF - k;
            let [a, b] = self.post[k];
            let sum = out[k] + out[j];
            let difference = out[k] - out[j];
            let im_difference = out[HALF + k] - out[HALF + j];
            let im_sum = out[HALF + k] + out[HALF + j];
            let tr = a * difference - b * im_sum;
            let ti = b * difference + a * im_sum;
            out[k] = (sum + tr) * 0.5;
            out[HALF + k] = (im_difference + ti) * 0.5;
            out[j] = (sum - tr) * 0.5;
            out[HALF + j] = (ti - im_difference) * 0.5;
        }
        out[HALF + QUARTER] = -out[HALF + QUARTER];
    }
    pub(super) fn forward(&self, input: &[f32], out: &mut [Complex], scratch: &mut [f32]) {
        debug_assert!(input.len() <= HALF * 2);
        self.full(input, scratch);
        out[0] = Complex {
            re: scratch[0],
            im: 0.,
        };
        out[HALF] = Complex {
            re: scratch[HALF],
            im: 0.,
        };
        for k in 1..HALF {
            out[k] = Complex {
                re: scratch[k],
                im: scratch[HALF + k],
            };
        }
    }
}
impl RealFft {
    pub(super) fn inverse_ola(
        &self,
        input: &[Complex],
        out: &mut [f32; BLOCK_FRAMES],
        overlap: &mut [f32; BLOCK_FRAMES],
        scratch: &mut [f32; FFT_SIZE],
    ) {
        let mut time = [0.; 512];
        time[0] = input[0].re;
        time[256] = input[256].re;
        for k in 1..256 {
            time[k] = input[k].re - input[k].im;
            time[512 - k] = input[k].re + input[k].im;
        }
        self.full(&time, scratch);
        out[0] = (overlap[0] + scratch[0]) / 512.;
        overlap[0] = scratch[256];
        for k in 1..128 {
            let a = scratch[k];
            let b = -scratch[256 + k];
            let c = scratch[256 - k];
            let d = -scratch[512 - k];
            out[k] = (b + (a + overlap[k])) / 512.;
            overlap[k] = c - d;
            out[256 - k] = (d + (c + overlap[256 - k])) / 512.;
            overlap[256 - k] = a - b;
        }
        let a = scratch[128];
        let b = -scratch[384];
        out[128] = (overlap[128] + (a + b)) / 512.;
        overlap[128] = a - b;
    }
}
