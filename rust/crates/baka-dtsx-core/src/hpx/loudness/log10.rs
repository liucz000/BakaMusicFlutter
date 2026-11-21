//! Positive finite log10 with the reference ARM64 runtime's fused rounding.
//! Adapted from FreeBSD e_log10f.c (also used by libm); the DSP stays unfused.
// Copyright (C) 1993 by Sun Microsystems, Inc. All rights reserved.
// Developed at SunPro, a Sun Microsystems, Inc. business.
// Permission to use, copy, modify, and distribute this software is freely
// granted, provided that this notice is preserved.
use libm::fmaf as fma;

pub(super) fn positive(mut x: f32) -> f32 {
    debug_assert!(x.is_finite() && x > 0.);
    let mut bits = x.to_bits();
    let mut k = 0;
    if bits < 0x00800000 {
        x *= f32::from_bits(0x4c000000);
        bits = x.to_bits();
        k = -25;
    }
    if x == 1. {
        return 0.;
    }
    let mantissa = bits & 0x007fffff;
    let half = (mantissa + 0x4afb0d) & 0x00800000;
    k += (bits >> 23) as i32 - 127 + (half >> 23) as i32;
    let f = f32::from_bits(mantissa | (half ^ 0x3f800000)) - 1.;
    let h = f * 0.5;
    let s = f / (f + 2.);
    let hi = f32::from_bits(fma(-h, f, f).to_bits() & 0xfffff000);
    let z = s * s;
    let w = z * z;
    let a = fma(w, f32::from_bits(0x3e91e9ee), f32::from_bits(0x3f2aaaaa)) * z;
    let b = fma(w, f32::from_bits(0x3e789e26), f32::from_bits(0x3eccce13));
    let r = fma(h, f, fma(w, b, a));
    let lo = fma(s, r, fma(-h, f, f - hi));
    let exponent = k as f32;
    let result = (lo + hi) * f32::from_bits(0xb804ead9);
    let result = fma(exponent, f32::from_bits(0x355427db), result);
    let result = fma(lo, f32::from_bits(0x3ede6000), result);
    let result = fma(hi, f32::from_bits(0x3ede6000), result);
    fma(exponent, f32::from_bits(0x3e9a2080), result)
}
