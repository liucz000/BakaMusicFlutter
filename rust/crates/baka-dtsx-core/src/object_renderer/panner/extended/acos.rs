//! fdlibm float arccosine with the pinned ARM64 libm's explicit fused steps.
//! A one-ulp angle difference matters when narrow polygon edges cancel.
// Origin: FreeBSD msun e_acosf.c, also retained in libm 0.2.16.
// Conversion to float by Ian Lance Taylor, Cygnus Support, ian@cygnus.com.
// Copyright (C) 1993 by Sun Microsystems, Inc. All rights reserved.
// Developed at SunPro, a Sun Microsystems, Inc. business.
// Permission to use, copy, modify, and distribute this software is freely
// granted, provided that this notice is preserved.
use libm::fmaf as fma;

const PI_HI: f32 = f32::from_bits(0x40490fda);
const PIO2_HI: f32 = f32::from_bits(0x3fc90fda);
const PIO2_LO: f32 = f32::from_bits(0x33a22168);

fn ratio(z: f32) -> f32 {
    let inner = fma(z, -8.656_363e-3, -4.274_342_2e-2);
    let p = fma(inner, z, 1.666_658_7e-1) * z;
    let q = fma(z, -7.066_296_3e-1, 1.);
    p / q
}

pub(super) fn acosf(x: f32) -> f32 {
    let bits = x.to_bits();
    let absolute = bits & 0x7fffffff;
    let negative = bits >> 31 != 0;
    if absolute >= 0x3f800000 {
        return if absolute != 0x3f800000 {
            f32::NAN
        } else if negative {
            fma(PIO2_LO, 2., PI_HI)
        } else {
            0.
        };
    }
    if absolute < 0x3f000000 {
        if absolute <= 0x32800000 {
            return PIO2_HI + PIO2_LO;
        }
        return PIO2_HI - (x - fma(-x, ratio(x * x), PIO2_LO));
    }
    if negative {
        let z = (1. + x) * 0.5;
        let s = z.sqrt();
        let w = fma(ratio(z), s, -PIO2_LO);
        return fma(-(s + w), 2., PI_HI);
    }
    let z = (1. - x) * 0.5;
    let s = z.sqrt();
    let high = f32::from_bits(s.to_bits() & 0xfffff000);
    let correction = fma(-high, high, z) / (s + high);
    2. * (high + fma(ratio(z), s, correction))
}

#[cfg(test)]
mod tests {
    use super::acosf;

    #[test]
    fn split_intervals_endpoints_and_monotonicity_match_double_reference() {
        let mut inputs: Vec<_> = (0..=4096).map(|i| i as f32 / 4096.).collect();
        for center in [0_u32, 1, 0x32800000, 0x3f000000, 0x3f800000] {
            for bits in center.saturating_sub(2)..=(center + 2).min(0x3f800000) {
                inputs.push(f32::from_bits(bits));
            }
        }
        inputs.sort_by(f32::total_cmp);
        let mut previous = f32::INFINITY;
        for x in inputs {
            for signed in [x, -x] {
                let actual = acosf(signed);
                let expected = f64::from(signed).acos() as f32;
                assert!(actual.is_finite());
                assert!(actual.to_bits().abs_diff(expected.to_bits()) <= 2);
            }
            let actual = acosf(x);
            assert!(actual <= previous);
            previous = actual;
        }
        assert_eq!(acosf(1.), 0.);
        assert_eq!(acosf(-1.), std::f32::consts::PI);
        assert_eq!(acosf(0.), std::f32::consts::FRAC_PI_2);
        assert_eq!(acosf(-0.), std::f32::consts::FRAC_PI_2);
    }
}
