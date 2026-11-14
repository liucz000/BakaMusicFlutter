//! Geometry-dependent glyph recipes from JIZURA 0.13.0 11p_enter{,B}.js (MIT).
//! Shaped geometry arrives once from Flutter; motion remains native Rust.
use crate::realtime_pv_motion as m;
use std::f64::consts::{PI, TAU};
pub(crate) const WIDTH: usize = 14;
// Shared ARGB palette contract: background, foreground, accent. Flutter paints
// these same values, so native color mixing cannot drift from the scene.
pub(crate) const PALETTES: [[u32; 3]; 4] = [
    [0xff060607, 0xfff5eeea, 0xfff5a50c],
    [0xffece9e3, 0xff1b2350, 0xffc2185b],
    [0xfff4d21f, 0xff141414, 0xffe0231c],
    [0xff150509, 0xffff9db6, 0xffff3d6e],
];
pub(crate) const KEYS: [&str; 23] = [
    "riseMask",
    "dropMask",
    "slideL",
    "slideR",
    "domino",
    "bounceBig",
    "squashDrop",
    "rubber",
    "skewIn",
    "blurStagger",
    "fadeStagger",
    "waveIn",
    "spiralIn",
    "magnet",
    "springIn",
    "rollIn",
    "rockSettle",
    "stopMotion",
    "flipX",
    "flipY",
    "fold",
    "randomOrder",
    "cylinder",
];

#[derive(Clone, Copy)]
pub(crate) struct Style {
    pub font: f64,
    pub width: f64,
    pub colors: [u32; 3],
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Glyph {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
    pub line: usize,
    pub column: usize,
    pub count: usize,
    pub fs: f64,
    pub rotated: bool,
}
impl Default for Glyph {
    fn default() -> Self {
        Self {
            x: 0.,
            y: 0.,
            w: 1.,
            h: 1.,
            line: 0,
            column: 0,
            count: 1,
            fs: 1.,
            rotated: false,
        }
    }
}
#[derive(Default)]
pub(crate) struct Geometry {
    pub font: f64,
    pub pixels: [f64; 2],
    pub width: f64,
    pub height: f64,
    pub glyphs: Vec<Glyph>,
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn shaped_glyph_recipes_match_executed_upstream() {
        let cases: serde_json::Value = serde_json::from_str(include_str!(
            "../../../../reference/jizura/glyph-fixtures.json"
        ))
        .unwrap();
        for c in cases.as_array().unwrap() {
            let font = c["font"].as_f64().unwrap();
            let values: Vec<_> = c["g"]
                .as_array()
                .unwrap()
                .iter()
                .map(|v| v.as_f64().unwrap())
                .collect();
            let mut input = vec![font, c["width"].as_f64().unwrap(), font * 2.6];
            input.extend_from_slice(&values);
            let geo = Geometry::parse(&input, 1).unwrap();
            let key = c["key"].as_str().unwrap();
            let p = c["p"].as_f64().unwrap();
            let seed = c["seed"].as_u64().unwrap() as u32;
            let i = c["i"].as_u64().unwrap() as usize;
            let n = c["n"].as_u64().unwrap() as usize;
            let palette = c["palette"].as_u64().unwrap_or(0) as usize;
            let actual = entrance(
                key,
                p,
                i,
                n,
                seed,
                geo.glyphs[0],
                Style {
                    font,
                    width: geo.width,
                    colors: PALETTES[palette],
                },
            );
            for (j, value) in actual.iter().enumerate() {
                if c["values"][5] == 0. && j != 5 {
                    continue;
                }
                let expected = c["values"][j].as_f64().unwrap();
                assert!(
                    (value - expected).abs() < 1e-9,
                    "{key}: p={p} font={font} seed={seed} i={i}/{n} [{j}]:{value} != {expected}"
                );
            }
        }
    }
    #[test]
    fn geometry_validation_keeps_shape_metadata_and_rejects_nonfinite_ranges() {
        let mut v = vec![100., 320., 150., -40., 12., 80., 100., 0., 1., 3., 1., 0.];
        let g = Geometry::parse(&v, 1).unwrap();
        assert_eq!(g.glyphs[0].column, 1);
        assert_eq!(g.glyphs[0].count, 3);
        assert_eq!(g.glyphs[0].line, 0);
        assert_eq!(g.glyphs[0].fs, 1.);
        assert_eq!(g.width, 3.2);
        assert_eq!(g.height, 1.5);
        assert_eq!(g.pixels, [320., 150.]);
        assert_eq!(g.glyphs[0].w, 0.8);
        for i in 0..v.len() {
            let old = v[i];
            v[i] = f64::NAN;
            assert!(Geometry::parse(&v, 1).is_none());
            v[i] = old;
        }
        assert!(Geometry::parse(&v, 2).is_none());
        v[11] = 2.;
        assert!(Geometry::parse(&v, 1).is_none());
    }
}
impl Geometry {
    pub fn parse(values: &[f64], expected: usize) -> Option<Self> {
        if values.len() != 3 + expected * 9
            || expected > 256
            || values
                .iter()
                .any(|v| !v.is_finite() || v.abs() > 1_000_000.)
        {
            return None;
        }
        let font = values[0];
        if !(0.1..=10000.).contains(&font) || values[1] < 0. || values[2] < 0. {
            return None;
        }
        let mut glyphs = Vec::with_capacity(expected);
        for g in values[3..].as_chunks::<9>().0 {
            if g[2] < 0.
                || g[3] < 0.
                || g[4..7]
                    .iter()
                    .any(|v| v.fract() != 0. || *v < 0. || *v > 256.)
                || g[7] <= 0.
                || g[7] > 10.
                || (g[8] != 0. && g[8] != 1.)
            {
                return None;
            }
            let glyph = Glyph {
                x: g[0] / font,
                y: g[1] / font,
                w: g[2] / font,
                h: g[3] / font,
                line: g[4] as usize,
                column: g[5] as usize,
                count: g[6] as usize,
                fs: g[7],
                rotated: g[8] == 1.,
            };
            if glyph.line >= 256
                || glyph.count == 0
                || glyph.column >= glyph.count
                || glyph.fs <= 0.
                || glyph.fs > 10.
            {
                return None;
            }
            glyphs.push(glyph);
        }
        let geometry = Self {
            font,
            pixels: [values[1], values[2]],
            width: values[1] / font,
            height: values[2] / font,
            glyphs,
        };
        if !geometry.width.is_finite() || !geometry.height.is_finite() {
            return None;
        }
        Some(geometry)
    }
}

pub(crate) fn identity() -> [f64; WIDTH] {
    [
        0., 0., 1., 1., 0., 1., 0., 0., -1e9, 1e9, -1e9, 1e9, -1., 0.,
    ]
}
pub(crate) fn widen(base: [f64; 7]) -> [f64; WIDTH] {
    let mut out = identity();
    out[..7].copy_from_slice(&base);
    out
}
fn clamp(x: f64) -> f64 {
    x.clamp(0., 1.)
}
fn cubic(x: f64) -> f64 {
    1. - (1. - clamp(x)).powi(3)
}
fn quint(x: f64) -> f64 {
    1. - (1. - clamp(x)).powi(5)
}
fn back(x: f64, s: f64) -> f64 {
    let x = clamp(x) - 1.;
    1. + (s + 1.) * x.powi(3) + s * x * x
}
fn spring(t: f64, k: f64, f: f64) -> f64 {
    let t = clamp(t);
    (-k * t).exp() * (f * PI * t).cos() * (1. - t.powi(3))
}
fn mix(a: u32, b: u32, t: f64) -> f64 {
    let mut color = 0xff000000u32;
    for shift in [0, 8, 16] {
        let x = ((a >> shift) & 255) as f64;
        let y = ((b >> shift) & 255) as f64;
        color |= ((x + (y - x) * clamp(t)).round() as u32) << shift;
    }
    color as f64
}
fn order(i: usize, n: usize) -> f64 {
    if n > 1 { i as f64 / (n - 1) as f64 } else { 0. }
}
fn stagger(p: f64, i: usize, n: usize, spread: f64) -> f64 {
    clamp((p - spread * order(i, n)) / (1. - spread))
}
fn direction(seed: u32, salt: u32) -> f64 {
    if m::random(seed, salt, 5) < 0.5 {
        -1.
    } else {
        1.
    }
}
fn masked(out: &mut [f64; WIDTH], g: Glyph, fx: f64, fy: f64) {
    out[0] = fx * g.w;
    out[1] = fy * g.h;
    if g.rotated {
        out[5] = clamp(1. - fx.abs().max(fy.abs()) * 1.4);
        return;
    }
    out[8] = if fx != 0. { -0.62 - fx } else { -2. - fx };
    out[9] = if fx != 0. { 0.62 - fx } else { 2. - fx };
    out[10] = if fy != 0. { -0.66 - fy } else { -2. };
    out[11] = if fy != 0. { 0.66 - fy } else { 2. };
}

pub(crate) fn entrance(
    key: &str,
    p: f64,
    i: usize,
    n: usize,
    seed: u32,
    g: Glyph,
    style: Style,
) -> [f64; WIDTH] {
    let Style {
        font,
        width,
        colors,
    } = style;
    let p = clamp(p);
    let mut out = identity();
    let spread = match key {
        "slideL" => 0.5,
        "domino" | "blurStagger" => 0.55,
        "bounceBig" => 0.35,
        "squashDrop" | "rubber" | "rockSettle" => 0.4,
        "fold" => 0.5,
        "fadeStagger" => 0.62,
        "spiralIn" => 0.15,
        _ => 0.45,
    };
    let q = if key == "flipY" {
        let center = if n > 1 {
            ((i as f64 - (n - 1) as f64 / 2.) / ((n - 1) as f64 / 2.)).abs()
        } else {
            0.
        };
        clamp((p - 0.4 * center) / 0.6)
    } else if key == "randomOrder" {
        clamp((p - m::random(seed, i as u32, 61) * 0.62) / 0.38)
    } else if key == "rollIn" {
        let k = if direction(seed, 43) < 0. {
            1. - order(i, n)
        } else {
            order(i, n)
        };
        // ordRL(0, 1) is zero in the source, just like ordLR.
        clamp((p - 0.22 * if n > 1 { k } else { 0. }) / 0.78)
    } else if key == "stopMotion" {
        let k = m::random(seed, i as u32, 81) * 0.5 + order(i, n) * 0.5;
        clamp((p - 0.45 * k) / 0.55)
    } else {
        stagger(p, i, n, spread)
    };
    if !matches!(key, "waveIn" | "magnet" | "cylinder") {
        if q <= 0. {
            out[5] = 0.;
            return out;
        }
        if q >= 1. {
            return out;
        }
    }
    match key {
        "cylinder" => {
            let radius = 0.6_f64.max(width / 2.) / 1.2;
            let phi = direction(seed, 61) * (1. - (1. - (1. - p).powi(4))) * 2.4;
            let u = clamp((p - 0.5) / 0.5);
            let flat = u * u * (3. - 2. * u);
            let th = g.x / radius + phi;
            let cu = th.cos();
            if cu <= 0.04 && flat < 0.5 {
                out[5] = 0.;
                return out;
            }
            out[0] = radius * th.sin() + (g.x - radius * th.sin()) * flat - g.x;
            out[2] = cu.max(0.04) + (1. - cu.max(0.04)) * flat;
            out[5] = clamp(p * 6.) * (clamp(cu * 1.6) + (1. - clamp(cu * 1.6)) * flat);
            out[12] = mix(
                colors[1],
                colors[0],
                (1. - (clamp(cu) + (1. - clamp(cu)) * flat)) * 0.6,
            );
        }
        "flipX" => {
            let pop = back(q / 0.22, 1.6);
            let angle = ((1. - back((q - 0.22) / 0.78, 1.25)) * 180.).to_radians();
            let c = angle.cos();
            let shade = angle.sin().abs();
            if c < 0. {
                out[13] = 0x25a0 as f64;
                out[2] = (-c).max(0.04) * 1.02 * pop;
                out[3] = 1.02 * pop;
                out[12] = mix(colors[2], colors[0], shade * 0.35);
                out[5] = clamp(q * 8.);
            } else {
                out[2] = c.max(0.04);
                out[12] = mix(colors[1], colors[0], (shade * 0.5).min(0.5));
            }
        }
        "flipY" => {
            let angle = (1. - (1. - (1. - q).powi(4))) * 270. * PI / 180.;
            let c = angle.cos();
            out[3] = if c.abs() < 0.04 {
                if c < 0. { -0.04 } else { 0.04 }
            } else {
                c
            };
            out[5] = clamp(q * 3.);
            out[12] = mix(
                colors[1],
                colors[0],
                (angle.sin().abs() * 0.6 + if c < 0. { 0.2 } else { 0. }).min(0.75),
            );
        }
        "fold" => {
            out[3] = back(q, 1.6).max(0.02);
            out[1] = if i % 2 == 1 { 1. } else { -1. } * (1. - out[3]) * g.h / 2.;
            out[5] = clamp(q * 4.);
            out[12] = mix(colors[1], colors[0], clamp(1. - out[3]) * 0.6);
        }
        "randomOrder" => {
            out[2] = 1.45 - 0.45 * quint(q);
            out[3] = out[2];
            out[5] = clamp(q * 6.);
            if q < 0.42 {
                out[12] = colors[2] as f64;
            }
        }
        "springIn" => {
            let f = spring(q, 4.2, 3.);
            let v = (spring(q + 0.01, 4.2, 3.) - f) / 0.01;
            out[3] = 1. + (v.abs() * 0.075).min(0.5);
            out[2] = 1. / out[3].sqrt();
            out[1] = f * 1.7;
            out[5] = clamp(q * 6.);
        }
        "rollIn" => {
            // The product uses the same 0.7 motion amount as its other ports.
            let off = direction(seed, 43) * 2.3 * (0.75 + 0.4 * 0.7) * (1. - back(q, 1.25));
            let radius = (4. / font).max(g.w.min(g.h) * 0.5);
            out[0] = off;
            out[4] = -off / radius;
            out[2] = 0.72 + 0.28 * cubic(q);
            out[3] = out[2];
            out[5] = clamp(q * 5.);
        }
        "rockSettle" => {
            let th0 = if m::random(seed, i as u32, 45) < 0.5 {
                -1.
            } else {
                1.
            } * (16. + 10. * m::random(seed, i as u32, 46));
            let (th, dy) = if q < 0.3 {
                let t = q / 0.3;
                (th0, -(1. - t * t) * g.h * 2.)
            } else {
                let t = (q - 0.3) / 0.7;
                (
                    th0 * (1. - t).powf(1.5) * (PI * (1.4 * t + 1.9 * t * t)).cos(),
                    0.,
                )
            };
            let r = th.to_radians();
            let cx = if th >= 0. { g.w / 2. } else { -g.w / 2. };
            let cy = g.h / 2.;
            out[0] = cx - (cx * r.cos() - cy * r.sin());
            out[1] = dy + cy - (cx * r.sin() + cy * r.cos());
            out[4] = r;
            out[5] = clamp(q * 8.);
        }
        "stopMotion" => {
            let k = (q * 5.).floor().min(4.) as u32;
            if k >= 4 {
                return out;
            }
            let f = 1. - cubic(k as f64 / 4.);
            let angle = m::random(seed, i as u32, 82) * TAU;
            let d = 0.7 + 0.5 * m::random(seed, i as u32, 83);
            let rs = |salt| m::random5(seed, i as u32, k, salt, 0) * 2. - 1.;
            out[0] = angle.cos() * d * f + rs(84) * 0.05;
            out[1] = angle.sin() * d * f + rs(85) * 0.05;
            out[4] = (rs(86) * 22. * f + (m::random(seed, i as u32, 87) * 2. - 1.) * 6. * f)
                .to_radians();
            out[2] = 1. + rs(88) * 0.14 * f;
            out[3] = out[2];
        }
        "riseMask" => masked(&mut out, g, 0., 1.15 * (1. - quint(q))),
        "dropMask" => masked(&mut out, g, 0., -1.15 * (1. - back(q, 1.35))),
        "slideL" => {
            out[0] = -(1. - quint(q)) * 0.85;
            out[5] = clamp(q * 1.6).powf(1.6);
        }
        "slideR" => masked(&mut out, g, 1.2 * (1. - quint(q)), 0.),
        "domino" => {
            let angle = ((1. - back(q, 1.5)) * 90.).to_radians();
            let (vx, vy) = (-g.w / 2., -g.h / 2.);
            out[0] = angle.cos() * vx - angle.sin() * vy - vx;
            out[1] = angle.sin() * vx + angle.cos() * vy - vy;
            out[4] = angle;
            out[5] = clamp(q * 4.);
        }
        "bounceBig" => {
            let (y, rot) = if q < 0.5 {
                let s = q / 0.5;
                (
                    7.666 * s * s - 9.266 * s + 1.6,
                    (m::random(seed, i as u32, 21) * 2. - 1.) * 28. * (PI * s).sin(),
                )
            } else if q < 0.76 {
                let s = (q - 0.5) / 0.26;
                (-0.24 * 4. * s * (1. - s), 0.)
            } else if q < 0.9 {
                let s = (q - 0.76) / 0.14;
                (-0.06 * 4. * s * (1. - s), 0.)
            } else {
                (0., 0.)
            };
            let impact =
                (-((q - 0.5) / 0.035).powi(2)).exp() + 0.6 * (-((q - 0.76) / 0.03).powi(2)).exp();
            out[3] = 1. - 0.3 * impact;
            out[2] = 1. + 0.24 * impact;
            out[1] = y * g.h + (1. - out[3]) * g.h / 2.;
            out[4] = rot.to_radians();
            out[5] = clamp(q * 7.);
        }
        "squashDrop" => {
            let (dy, sy) = if q < 0.22 {
                let t = q / 0.22;
                (-(1. - t * t) * g.h * 1.7, 1. + 0.4 * t)
            } else {
                let t = (q - 0.22) / 0.78;
                (0., 1. - 0.58 * (-3. * t).exp() * (t * 6.2).cos() * (1. - t))
            };
            out[1] = dy + (1. - sy) * g.h / 2.;
            out[3] = sy;
            out[2] = 1. / sy.powf(0.8);
            out[5] = clamp(q * 10.);
        }
        "rubber" => {
            let f = (1. - q).powi(2) * (q * 3.5 * PI).cos();
            out[2] = (1. - f).max(0.03);
            out[3] = (1. + (1. - out[2]) * 0.45).clamp(0.72, 1.45);
            out[5] = clamp(q * 6.);
        }
        "skewIn" => {
            let dir = direction(seed, 23);
            let sk = (dir * 60. * (1. - back(q, 1.6)))
                .clamp(-66., 66.)
                .to_radians();
            out[7] = sk;
            out[0] = -sk.tan() * g.h / 2. + dir * (1. - quint(q)) * 0.7;
            out[5] = clamp(q * 3.);
        }
        "blurStagger" => {
            let e = cubic(q);
            out[6] = (42. / font).min(0.14) * (1. - e);
            out[5] = e.powf(0.6);
            out[2] = 1. + 0.35 * (1. - e);
            out[3] = out[2];
            out[1] = -(1. - e) * 0.16;
        }
        "fadeStagger" => {
            out[5] = -(PI * q).cos() / 2. + 0.5;
            out[1] = (1. - cubic(q)) * 0.07;
        }
        "waveIn" => {
            let damp = (1. - p).powf(1.6);
            let a = clamp(p * 2.4 - order(i, n) * 1.3);
            out[5] = a;
            if a > 0. {
                let ph = p * 3.6 * PI - i as f64 * 0.8;
                out[1] = -ph.sin() * 0.66 * damp;
                out[4] = (ph.cos() * 13. * damp).to_radians();
            }
        }
        "spiralIn" => {
            let e = cubic(q);
            let k = 1. - e;
            let dir = direction(seed, 29);
            let angle = (dir * k * 200.).to_radians();
            let r = 1. + 0.7 * k;
            let th = m::random(seed, i as u32, 31) * TAU + angle;
            out[0] = (angle.cos() * g.x - angle.sin() * g.y) * r + th.cos() * k - g.x;
            out[1] = (angle.sin() * g.x + angle.cos() * g.y) * r + th.sin() * k - g.y;
            out[4] = (dir * k * 320.).to_radians();
            out[2] = 0.45 + 0.55 * e;
            out[3] = out[2];
            out[5] = clamp(q * 5.);
        }
        "magnet" => {
            let d = if n > 1 {
                m::random(seed, i as u32, 81) * 0.3
            } else {
                0.
            };
            let u = clamp((p - d) / 0.7);
            if u <= 0. {
                out[5] = 0.;
                return out;
            }
            if u >= 1. {
                return out;
            }
            let angle = m::random(seed, i as u32, 82) * TAU;
            let dist = 1.3 + 1.5 * m::random(seed, i as u32, 83);
            let rot0 = (m::random(seed, i as u32, 84) * 2. - 1.) * 55.;
            let (f, a) = if u < 0.36 {
                (1. - 0.16 * cubic(u / 0.36), 0.5 * clamp(u * 8.))
            } else if u < 0.6 {
                let t = (u - 0.36) / 0.24;
                (0.84 * (1. - t.powi(3)), 0.5 + 0.5 * clamp(t * 3.))
            } else {
                let t = (u - 0.6) / 0.4;
                (-0.1 * (t * TAU).sin() * (1. - t), 1.)
            };
            out[0] = angle.cos() * dist * f;
            out[1] = angle.sin() * dist * f;
            out[4] = (rot0 * f).to_radians();
            out[2] = 1. + 0.14 * (-((u - 0.6) / 0.05).powi(2)).exp();
            out[3] = out[2];
            out[5] = a;
        }
        _ => {}
    }
    out
}
