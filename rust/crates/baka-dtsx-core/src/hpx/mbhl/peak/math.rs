//! Positive-base power on the peak reducer's domain (x >= 1, 0 <= y <= 1).
//! Explicit fused operations reproduce the reference ARM64 runtime rounding.
// Adapted from the fdlibm power reduction (FreeBSD e_powf.c).
// Copyright (C) 1993 by Sun Microsystems, Inc. All rights reserved.
// Developed at SunPro, a Sun Microsystems, Inc. business.
// Permission to use, copy, modify, and distribute this software is freely
// granted, provided that this notice is preserved.
use libm::fmaf as fma;

fn f(bits: u32) -> f32 {
    f32::from_bits(bits)
}
fn high(x: f32) -> f32 {
    f(x.to_bits() & 0xfffff000)
}

/// Positive normal arguments from the profile base and capped envelope.
pub(super) fn logarithm(x: f32) -> f32 {
    if x == 1. {
        return 0.;
    }
    let bits = x.to_bits();
    let mantissa = bits & 0x007fffff;
    let half = (mantissa + 0x4afb0d) & 0x00800000;
    let k = ((bits >> 23) as i32 - 127 + (half >> 23) as i32) as f32;
    let d = f(mantissa | (half ^ 0x3f800000)) - 1.;
    let h = d * 0.5;
    let s = d / (2. + d);
    let hi = high(fma(-h, d, d));
    let z = s * s;
    let w = z * z;
    let a = fma(w, f(0x3e91e9ee), f(0x3f2aaaaa)) * z;
    let b = fma(w, f(0x3e789e26), f(0x3eccce13));
    let r = fma(w, b, a);
    let lo = fma(s, fma(h, d, r), fma(-h, d, d - hi));
    let result = fma(k, f(0x355427db), (lo + hi) * f(0xb804ead9));
    let result = fma(lo, f(0x3ede6000), result);
    let result = fma(hi, f(0x3ede6000), result);
    fma(k, f(0x3e9a2080), result)
}

pub(super) fn power(x: f32, y: f32) -> f32 {
    if y == 0. || x == 1. {
        return 1.;
    }
    if y == 1. {
        return x;
    }
    if y == 0.5 {
        return libm::sqrtf(x);
    }
    let bits = x.to_bits();
    let mut exponent = (bits >> 23) as i32 - 127;
    let mantissa = bits & 0x007fffff;
    let mut normalized = mantissa | 0x3f800000;
    let interval = if mantissa <= 0x1cc471 {
        0
    } else if mantissa < 0x5db3d7 {
        1
    } else {
        exponent += 1;
        normalized -= 0x00800000;
        0
    };
    let ax = f(normalized);
    let bp = [1., 1.5][interval];
    let u = ax - bp;
    let v = 1. / (ax + bp);
    let s = u * v;
    let sh = high(s);
    let th =
        f(((normalized >> 1) & 0xfffff000 | 0x20000000) + 0x00400000 + ((interval as u32) << 21));
    let tl = ax - (th - bp);
    let sl = fma(-sh, tl, fma(-sh, th, u)) * v;
    let square = s * s;
    let polynomial = fma(square, f(0x3e53f142), f(0x3e6c3255));
    let polynomial = fma(polynomial, square, f(0x3e8ba305));
    let polynomial = fma(polynomial, square, f(0x3eaaaaab));
    let polynomial = fma(polynomial, square, f(0x3edb6db7));
    let polynomial = fma(polynomial, square, f(0x3f19999a));
    let r = fma(square * square, polynomial, (sh + s) * sl);
    let th = high(fma(sh, sh, 3.) + r);
    let tl = r - fma(-sh, sh, th - 3.);
    let v = fma(sl, th, tl * s);
    let ph = high(fma(sh, th, v));
    let pl = v - fma(-sh, th, ph);
    let zl = fma(ph, f(0xb8f623c6), pl * f(0x3f76384f)) + [0., f(0x35d1cfdc)][interval];
    let dp = [0., f(0x3f15c000)][interval];
    let log_hi = high((fma(ph, f(0x3f764000), zl) + dp) + exponent as f32);
    let log_lo = zl - fma(-ph, f(0x3f764000), (log_hi - exponent as f32) - dp);
    let yh = high(y);
    let pl = fma(y - yh, log_hi, y * log_lo);
    let mut ph = yh * log_hi;
    let z = pl + ph;
    let bits = z.to_bits();
    let mut n = 0_i32;
    if bits > 0x3f000000 {
        let k = (bits >> 23) as i32 - 127;
        let rounded = bits + (0x00800000 >> (k + 1));
        let k = (rounded >> 23) as i32 - 127;
        let t = f(rounded & !(0x007fffff >> k));
        n = (((rounded & 0x007fffff) | 0x00800000) >> (23 - k)) as i32;
        ph -= t;
    }
    let t = f((pl + ph).to_bits() & 0xffff8000);
    let v = fma(pl - (t - ph), f(0x3f317218), t * f(0x35bfbe8c));
    let z = fma(t, f(0x3f317200), v);
    let w = v - fma(-t, f(0x3f317200), z);
    let square = z * z;
    let polynomial = fma(square, f(0x3331bb4c), f(0xb5ddea0e));
    let polynomial = fma(polynomial, square, f(0x388ab355));
    let polynomial = fma(polynomial, square, f(0xbb360b61));
    let polynomial = fma(polynomial, square, f(0x3e2aaaab));
    let correction = fma(-polynomial, square, z);
    let r = (z * correction) / (correction - 2.) - fma(z, w, w);
    let value = 1. - (r - z);
    f((value.to_bits() as i32 + n * 0x00800000) as u32)
}
