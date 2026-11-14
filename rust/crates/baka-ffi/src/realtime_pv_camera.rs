//! Camera ports: 05b_registry.js and 11p_bgcamB.js, JIZURA 0.13.0 (MIT).
use crate::realtime_pv_motion as m;
use std::f64::consts::{PI, TAU};
pub(crate) const CAMERAS: [&str; 13] = [
    "push",
    "orbitDrift",
    "barrelRoll",
    "pendulumSway",
    "focusIn",
    "rackFocus",
    "earthquake",
    "floatNoise",
    "vertigo",
    "tiltDown",
    "spiralIn",
    "snapPan",
    "jelly",
];

#[derive(Default, serde::Deserialize, Debug)]
#[serde(default)]
struct Params {
    dir: f64,
    a0: f64,
    sp: f64,
    a: f64,
    d: f64,
    per: f64,
    side: f64,
    b: f64,
    at: f64,
    f: f64,
}
struct Rng(u32);
impl Rng {
    fn next(&mut self) -> f64 {
        self.0 = self.0.wrapping_add(0x6d2b79f5);
        let mut t = (self.0 ^ (self.0 >> 15)).wrapping_mul(self.0 | 1);
        t ^= t.wrapping_add((t ^ (t >> 7)).wrapping_mul(t | 61));
        f64::from(t ^ (t >> 14)) / 4294967296.
    }
    fn range(&mut self, a: f64, b: f64) -> f64 {
        a + (b - a) * self.next()
    }
    fn side(&mut self) -> f64 {
        if self.next() < 0.5 { 1. } else { -1. }
    }
}
// Preserve upstream's literal 6.28: replacing it with TAU changes seeded plans.
#[allow(clippy::approx_constant)]
fn plan(key: &str, seed: u32) -> Params {
    let mut r = Rng(seed);
    let mut p = Params::default();
    match key {
        "orbitDrift" => {
            p.dir = r.side();
            p.a0 = r.range(0., 6.28);
            p.sp = r.range(1.1, 1.6);
        }
        "barrelRoll" => {
            p.dir = r.side();
            p.a = r.range(70., 110.);
            p.d = r.range(0.42, 0.55);
        }
        "pendulumSway" => {
            p.a = r.range(1.8, 2.6);
            p.per = r.range(2., 3.);
            p.side = r.side();
        }
        "focusIn" => {
            p.d = r.range(0.5, 0.8);
            p.b = r.range(10., 15.);
        }
        "rackFocus" => {
            p.b = r.range(5., 8.);
            p.at = r.range(0.6, 0.7);
        }
        "earthquake" => {
            p.per = r.range(0.55, 0.8);
            p.a = r.range(0.85, 1.1);
        }
        "floatNoise" => p.f = r.range(0.8, 1.2),
        "vertigo" => {
            p.dir = r.side();
            p.a = r.range(0.05, 0.07);
        }
        "tiltDown" => p.a = r.range(0.024, 0.032),
        "spiralIn" => {
            p.dir = r.side();
            p.a0 = r.range(0., 6.28);
            p.d = r.range(0.9, 1.3);
        }
        "snapPan" => {
            p.dir = r.side();
            p.a = r.range(0.024, 0.032);
            p.at = r.range(0.45, 0.6);
        }
        "jelly" => {
            p.a = r.range(0.045, 0.065);
            p.f = r.range(18., 24.);
        }
        _ => {}
    }
    p
}
fn cubic(x: f64) -> f64 {
    1. - (1. - x.clamp(0., 1.)).powi(3)
}
fn sine(x: f64) -> f64 {
    -(PI * x.clamp(0., 1.)).cos() / 2. + 0.5
}
fn back(x: f64) -> f64 {
    let x = x.clamp(0., 1.);
    1. + 2.3 * (x - 1.).powi(3) + 1.3 * (x - 1.).powi(2)
}
fn noise(x: f64, seed: u32) -> f64 {
    let i = x.floor();
    let f = x - i;
    let u = f * f * (3. - 2. * f);
    let a = m::random(seed, i as i64 as u32, 0) * 2. - 1.;
    let b = m::random(seed, (i as i64 + 1) as u32, 0) * 2. - 1.;
    a + (b - a) * u
}
fn rs(seed: u32, b: u32, c: u32) -> f64 {
    m::random(seed, b, c) * 2. - 1.
}
#[derive(Clone, Copy)]
pub(crate) struct Beat {
    pub len: f64,
    pub since: f64,
}

// x/y design pixels, radians, scale, sx/sy, skew radians, blur pixels.
pub(crate) fn camera(
    kind: usize,
    seed: u32,
    t: f64,
    dur: f64,
    beat: Option<Beat>,
    step: u32,
) -> [f64; 8] {
    let key = CAMERAS[kind];
    get(key, &plan(key, seed), seed, t, dur, beat, step)
}
fn get(
    key: &str,
    p: &Params,
    seed: u32,
    t: f64,
    dur: f64,
    beat: Option<Beat>,
    step: u32,
) -> [f64; 8] {
    let mut o = [0., 0., 0., 1., 1., 1., 0., 0.];
    let k = 0.875;
    let u = (t / dur.max(0.3)).clamp(0., 1.);
    let since = |per: f64| {
        beat.filter(|b| b.len > 0.15)
            .map_or(t.rem_euclid(per), |b| b.since)
    };
    match key {
        "push" => o[3] = 1. + 0.03 * 0.7 * u,
        "orbitDrift" => {
            let th = p.a0 + p.dir * t * p.sp;
            let r = cubic(t / 0.7);
            o[0] = th.cos() * 1600. * 0.016 * k * r;
            o[1] = th.sin() * 900. * 0.02 * k * r;
            o[2] = (th.sin() * 0.9 * k * r * p.dir).to_radians();
            o[3] = 1.02;
        }
        "barrelRoll" => {
            let q = (t / p.d).clamp(0., 1.);
            if q < 1. {
                o[2] = (p.dir * p.a * k * (1. - back(q))).to_radians();
                o[3] = 1. - 0.12 * k * (PI * (q * 1.25).min(1.)).sin();
                o[7] = 9. * k * (1. - q * 2.2).clamp(0., 1.);
            }
        }
        "pendulumSway" => {
            let damp = 0.75 + 0.25 * (-t * 0.6).exp();
            let phi = (p.a * k * p.side * (t / p.per * TAU).cos() * damp).to_radians();
            o[0] = -1600. * 0.62 * phi.sin();
            o[1] = -1600. * 0.62 * (1. - phi.cos());
            o[2] = phi;
            o[3] = 1.02;
        }
        "focusIn" => {
            let q = cubic(t / p.d);
            o[7] = (1. - q) * p.b * k;
            o[3] = 1. + 0.03 * (1. - q) + 0.012 * k * u;
        }
        "rackFocus" => {
            let st = (dur * p.at).max(dur - 0.9);
            let q = sine((t - st) / (dur - st).max(0.2));
            o[7] = q * p.b * k;
            o[3] = 1.01 - 0.02 * q * k;
            o[1] = 900. * 0.004 * q;
        }
        "earthquake" => {
            let hit = (-since(p.per) * 7.).exp();
            let amp = k * p.a * (0.14 + hit);
            o[0] = rs(seed, step, 11) * 1600. * 0.005 * amp;
            o[1] = rs(seed, step, 12) * 900. * 0.014 * amp;
            o[2] = (rs(seed, step, 13) * 0.45 * amp).to_radians();
            o[3] = 1.02 + 0.012 * hit * k * p.a;
            o[7] = 1.5 * hit * k * p.a;
        }
        "floatNoise" => {
            let t = t * p.f;
            let sd = seed.wrapping_add(7);
            o[0] = noise(t * 0.6, sd) * 1600. * 0.02 * k;
            o[1] = (noise(t * 0.5 + 5., sd.wrapping_add(1)) * 0.7 + 0.3 * (t * 1.3).sin())
                * 900.
                * 0.024
                * k;
            o[2] = (noise(t * 0.3 + 9., sd.wrapping_add(2)) * 1.3 * k).to_radians();
            o[3] = 1.025 + 0.012 * (t * 0.8).sin();
        }
        "vertigo" => {
            let z = sine(u);
            let w = (t * 2.3).sin();
            o[3] = 1. + p.a * k * z;
            o[4] = 1. + 0.03 * k * z * w;
            o[5] = 1. - 0.026 * k * z * w;
            o[6] = (2.2 * k * z * (t * 1.7).sin() * p.dir).to_radians();
            o[2] = (0.8 * k * z * (t * 1.1 + 1.).sin() * p.dir).to_radians();
        }
        "tiltDown" => {
            let q = cubic(u);
            o[1] = 900. * p.a * k * (1.2 - 1.6 * q);
            o[3] = 1.035 - 0.02 * q;
        }
        "spiralIn" => {
            let e = cubic(t / p.d);
            let r = 1. - e;
            let th = p.a0 + p.dir * e * TAU * 0.8;
            o[0] = th.cos() * 1600. * 0.03 * k * r;
            o[1] = th.sin() * 900. * 0.035 * k * r;
            o[2] = (-p.dir * 7. * k * r).to_radians();
            o[3] = 1. - 0.08 * k * r + 0.015 * k * u;
        }
        "snapPan" => {
            let a = 1600. * p.a * k * p.dir;
            let drift = 1600. * 0.005 * k * p.dir * (u - 0.5);
            if dur < 1.1 {
                o[0] = a * 0.5 * (1. - 2. * u);
                o[3] = 1.02;
            } else {
                let dt = t - dur * p.at;
                let q = m::morph(dt / 0.16);
                let bell = if dt > 0. && dt < 0.16 {
                    (PI * dt / 0.16).sin()
                } else {
                    0.
                };
                o[0] = a * (1. - 2. * q) - drift;
                o[3] = 1.02 + 0.015 * bell;
                o[6] = (-p.dir * 5. * k * bell).to_radians();
                o[7] = 14. * k * bell;
            }
        }
        "jelly" => {
            let mut w = (-t * 5.).exp() * (t * p.f).cos();
            if beat.is_some_and(|b| b.len > 0.2) && t > 0.6 {
                let s = since(0.6);
                w += 0.45 * (-s * 7.).exp() * (s * p.f).cos();
            }
            let a = p.a * k;
            o[4] = 1. + a * w;
            o[5] = 1. - a * w * 0.9;
            o[1] = 900. * 0.008 * k * w;
            o[3] = 1.01;
        }
        _ => {}
    }
    o
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn cameras_and_seeded_plans_match_upstream() {
        let cases: serde_json::Value = serde_json::from_str(include_str!(
            "../../../../reference/jizura/camera-fixtures.json"
        ))
        .unwrap();
        for c in cases.as_array().unwrap() {
            let key = c["key"].as_str().unwrap();
            let kind = CAMERAS.iter().position(|k| *k == key).unwrap();
            let seed = c["seed"].as_u64().unwrap() as u32;
            let t = c["time"].as_f64().unwrap();
            let dur = c["duration"].as_f64().unwrap();
            let beat = if c["beat"].is_null() {
                None
            } else {
                Some(Beat {
                    len: 0.5,
                    since: 0.12,
                })
            };
            let actual = camera(
                kind,
                seed,
                t,
                dur,
                beat,
                m::random_step(t + c["start"].as_f64().unwrap_or(0.)),
            );
            for (i, v) in actual.iter().enumerate() {
                assert!(
                    (v - c["values"][i].as_f64().unwrap()).abs() < 1e-9,
                    "{key} seed={seed} t={t} d={dur} [{i}] {v} != {}",
                    c["values"][i]
                );
            }
        }
    }
}
