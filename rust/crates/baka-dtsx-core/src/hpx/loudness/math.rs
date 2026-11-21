//! Finite-input noise feature arithmetic from the reference ARM64 runtime.
//! Explicit fused operations are required here; the DSP FFT itself is unfused.
pub(super) fn exponential(mut x: f32) -> f32 {
    // Feature inputs are finite means of logarithms of bounded magnitudes.
    if x > f32::from_bits(0x42b17180) {
        return f32::INFINITY;
    }
    if x < f32::from_bits(0xc2cff1b5) {
        return 0.;
    }
    let absolute = x.abs().to_bits();
    if absolute < 0x39000000 {
        return 1. + x;
    }
    let mut high = x;
    let mut low = 0.;
    let mut k = 0_i32;
    let ln_high = f32::from_bits(0x3f317200);
    let ln_low = f32::from_bits(0x35bfbe8e);
    if absolute > 0x3eb17218 {
        if absolute <= 0x3f851591 {
            k = if x < 0. { -1 } else { 1 };
            high = x - k as f32 * ln_high;
            low = k as f32 * ln_low;
        } else {
            k = libm::fmaf(
                x,
                f32::from_bits(0x3fb8aa3b),
                if x < 0. { -0.5 } else { 0.5 },
            ) as i32;
            high = libm::fmaf(-(k as f32), ln_high, x);
            low = k as f32 * ln_low;
        }
        x = high - low;
    }
    let square = x * x;
    let polynomial = libm::fmaf(
        square,
        f32::from_bits(0xbb355215),
        f32::from_bits(0x3e2aaa8f),
    );
    let c = libm::fmaf(-square, polynomial, x);
    if k == 0 {
        return 1. - ((x * c) / (c - 2.) - x);
    }
    let value = 1. - ((low - (x * c) / (2. - c)) - high);
    if k < -125 {
        (value * f32::from_bits(((k + 227) as u32) << 23)) * f32::from_bits(0x0d800000)
    } else if k == 128 {
        (value + value) * f32::from_bits(0x7f000000)
    } else {
        value * f32::from_bits(((k + 127) as u32) << 23)
    }
}

pub(super) fn logarithm(mut x: f32) -> f32 {
    let mut bits = x.to_bits();
    let mut k = 0_i32;
    if bits < 0x00800000 {
        x *= f32::from_bits(0x4c000000);
        bits = x.to_bits();
        k = -25;
    }
    let mantissa = bits & 0x007fffff;
    let half = (mantissa + 0x4afb20) & 0x00800000;
    k += (bits >> 23) as i32 - 127 + (half >> 23) as i32;
    let f = f32::from_bits(mantissa | (half ^ 0x3f800000)) - 1.;
    let exponent = k as f32;
    let low = f32::from_bits(0x3717f7d1);
    let high = f32::from_bits(0x3f317180);
    if (mantissa + 0x8000) & 0x007fffff < 0xc000 {
        if f == 0. {
            return libm::fmaf(exponent, high, exponent * low);
        }
        let r = (f * f) * libm::fmaf(-f, f32::from_bits(0x3eaaaaab), 0.5);
        if k == 0 {
            return f - r;
        }
        return libm::fmaf(exponent, high, -(libm::fmaf(-exponent, low, r) - f));
    }
    let s = f / (2. + f);
    let z = s * s;
    let w = z * z;
    let a = libm::fmaf(w, f32::from_bits(0x3e91e9ee), f32::from_bits(0x3f2aaaaa)) * z;
    let b = libm::fmaf(w, f32::from_bits(0x3e789e26), f32::from_bits(0x3eccce13));
    let r = libm::fmaf(b, w, a);
    let interval = (mantissa as i32 - 0x30a3d0) | (0x35c288 - mantissa as i32);
    if interval > 0 {
        let h = (f * 0.5) * f;
        if k == 0 {
            return f - libm::fmaf(-(h + r), s, h);
        }
        libm::fmaf(
            exponent,
            high,
            -((h - libm::fmaf(h + r, s, exponent * low)) - f),
        )
    } else {
        if k == 0 {
            return libm::fmaf(-(f - r), s, f);
        }
        libm::fmaf(
            exponent,
            high,
            -(libm::fmaf(f - r, s, -(exponent * low)) - f),
        )
    }
}

pub(super) fn magnitude(x: f32, y: f32) -> f32 {
    let mut a = x.abs().to_bits();
    let mut b = y.abs().to_bits();
    if a < b {
        std::mem::swap(&mut a, &mut b);
    }
    let mut large = f32::from_bits(a);
    let mut small = f32::from_bits(b);
    if a - b > 0x0f000000 {
        return large + small;
    }
    let mut exponent = 0_i32;
    if a > 0x58800000 {
        a -= 0x22000000;
        b -= 0x22000000;
        large = f32::from_bits(a);
        small = f32::from_bits(b);
        exponent += 68;
    }
    if b < 0x26800000 {
        if b < 0x00800000 {
            if b == 0 {
                return large;
            }
            large *= f32::from_bits(0x7e800000);
            small *= f32::from_bits(0x7e800000);
            exponent -= 126;
        } else {
            a += 0x22000000;
            b += 0x22000000;
            large = f32::from_bits(a);
            small = f32::from_bits(b);
            exponent -= 68;
        }
    }
    let difference = large - small;
    let square = if difference > small {
        let hi = f32::from_bits(a & 0xfffff000);
        let correction = (large + hi) * (large - hi);
        libm::fmaf(hi, hi, -libm::fmaf(-small, small, -correction))
    } else {
        let hi = f32::from_bits((a + 0x00800000) & 0xfffff000);
        let lo = libm::fmaf(large, 2., -hi);
        let shi = f32::from_bits(b & 0xfffff000);
        let slo = small - shi;
        let correction = libm::fmaf(hi, slo, lo * small);
        libm::fmaf(hi, shi, -libm::fmaf(-difference, difference, -correction))
    };
    let value = libm::sqrtf(square);
    if exponent == 0 {
        value
    } else {
        value * f32::from_bits((0x3f800000_i32 + exponent * 0x00800000) as u32)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn finite_magnitude_and_positive_log_agree_with_double_reference() {
        for exponent in [-100, -60, -20, -1, 0, 1, 10, 60] {
            for mantissa in [0, 1, 0x3fff, 0x300000, 0x30a3d0, 0x35c288, 0x7fffff] {
                let x = f32::from_bits(((exponent + 127) as u32) * 0x800000 + mantissa);
                assert!((f64::from(logarithm(x)) - f64::from(x).ln()).abs() <= 0.00001);
                for ratio in [0., 0.01, 0.5, 0.999, 1.] {
                    let y = x * ratio;
                    let expected = f64::from(x).hypot(f64::from(y)) as f32;
                    assert!(magnitude(x, y).to_bits().abs_diff(expected.to_bits()) <= 2);
                }
            }
        }
        for i in -1000..800 {
            let x = i as f32 / 10.;
            let expected = f64::from(x).exp() as f32;
            assert!(exponential(x).to_bits().abs_diff(expected.to_bits()) <= 2);
        }
        for bits in [1, 0x007fffff, 0x00800000] {
            let x = f32::from_bits(bits);
            assert!((f64::from(logarithm(x)) - f64::from(x).ln()).abs() < 0.00001);
        }
        assert_eq!(magnitude(0., 0.), 0.);
    }
}
