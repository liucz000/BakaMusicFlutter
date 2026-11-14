//! Actual core recipes from JIZURA 0.13.0 05_anim.js (MIT).
//! Flutter supplies shaped geometry. No per-frame parsing or JS execution.
use crate::realtime_pv_motion::{self as motion, random5};
use std::f64::consts::TAU;

pub(crate) const HOLDS: [&str; 6] = ["still", "jitter", "drift", "breathe", "wave", "glitchtick"];
pub(crate) const EXITS: [&str; 8] = [
    "cut", "slice", "wipe", "shrink", "blur", "stretch", "scatter", "glitch",
];
pub(crate) const ID: [f64; 7] = [0., 0., 1., 1., 0., 1., 0.];
pub(crate) const ITEM: usize = 13;
pub(crate) const BAND: usize = 27;

pub(crate) fn expo(p: f64) -> f64 {
    let p = p.clamp(0., 1.);
    if p >= 1. {
        1.
    } else {
        1. - 2_f64.powf(-10. * p)
    }
}
fn in_expo(p: f64) -> f64 {
    let p = p.clamp(0., 1.);
    if p <= 0. {
        0.
    } else {
        2_f64.powf(10. * p - 10.)
    }
}
fn io_expo(p: f64) -> f64 {
    let p = p.clamp(0., 1.);
    if p == 0. || p == 1. {
        p
    } else if p < 0.5 {
        2_f64.powf(20. * p - 10.) / 2.
    } else {
        (2. - 2_f64.powf(-20. * p + 10.)) / 2.
    }
}
fn smooth(p: f64) -> f64 {
    let p = p.clamp(0., 1.);
    p * p * (3. - 2. * p)
}
fn signed(seed: u32, b: u32, c: u32, d: u32) -> f64 {
    random5(seed, b, c, d, 0) * 2. - 1.
}

// item: sx, sy, size, alpha, blur px, tracking em, clip kind/progress,
// streak count/dx em/alpha, cursor index, bands count. Band triples = y0,y1,dx.
pub(crate) struct Recipe {
    pub item: [f64; ITEM],
    pub bands: [f64; BAND],
    pub dx: f64, // design px, whole-item drift
}
impl Default for Recipe {
    fn default() -> Self {
        Self {
            item: [1., 1., 1., 1., 0., 0., 0., 0., 0., 0., 0., -1., 0.],
            bands: [0.; BAND],
            dx: 0.,
        }
    }
}

impl Recipe {
    fn bands(&mut self, n: usize, seed: u32, mut dx: impl FnMut(usize) -> f64) {
        let mut cuts = [0.; 10];
        for (i, c) in cuts.iter_mut().enumerate().take(n).skip(1) {
            *c = random5(seed, n as u32, i as u32, 3, 0);
        }
        cuts[n] = 1.;
        cuts[..=n].sort_by(f64::total_cmp);
        self.item[12] = n as f64;
        for i in 0..n {
            self.bands[i * 3..i * 3 + 3].copy_from_slice(&[cuts[i], cuts[i + 1], dx(i)]);
        }
    }

    pub fn entrance(&mut self, key: &str, p: f64, seed: u32, count: usize) {
        let p = p.clamp(0., 1.);
        match key {
            "type" => {
                self.item[11] = if p < 1. {
                    (p * (count as f64 + 0.999)).floor()
                } else {
                    -1.
                }
            }
            "stretch" => {
                let k = 1. - expo(p);
                self.item[0] = 1. + 3.2 * k;
                self.item[8] = 4.;
                self.item[9] = 0.55 * k;
                self.item[10] = 0.3 * k;
            }
            "wipe" => {
                self.item[6] = if seed % 2 == 1 { 1. } else { -1. };
                self.item[7] = io_expo(p);
            }
            "blur" => {
                let e = 1. - (1. - p).powi(3);
                let k = 1. - e;
                self.item[4] = k * 26.;
                self.item[3] = e.powf(0.7);
                self.item[2] = 1. + 0.18 * k;
                self.item[5] = k * 0.5;
            }
            "zoom" => {
                let k = 1. - expo(p);
                self.item[2] = 1. + 0.7 * k;
                self.item[4] = k * 14.;
                self.item[3] = (p * 4.).min(1.);
            }
            "slice" => self.bands(7, seed, |i| {
                (1. - expo(p * 1.2 - 0.05 * i as f64))
                    * if i % 2 == 1 { 1. } else { -1. }
                    * 1600.
                    * 0.9
            }),
            _ => {}
        }
    }

    pub fn hold(&mut self, key: &str, time: f64, duration: f64, amt: f64, seed: u32) {
        match key {
            "drift" => {
                let u = time / duration.max(0.3);
                let dir = if seed % 2 == 1 { 1. } else { -1. };
                self.dx = dir * (u - 0.5) * 1600. * 0.035 * 0.7;
                self.item[2] *= 1. + 0.05 * u * 0.7;
            }
            "breathe" => {
                self.item[2] *= 1. + 0.035 * (time * TAU * 0.9).sin() * amt;
                self.item[5] += 0.03 * (time * TAU * 0.6).sin() * amt;
            }
            "glitchtick" => {
                let step = (time * 60.).floor() as u32;
                if motion::random(seed, step, 77) < 0.22 * 0.5 * amt + 0.02 {
                    self.bands(6, seed, |i| {
                        if random5(seed, step, i as u32, 5, 0) < 0.6 {
                            signed(seed, step, i as u32, 6) * 138. * 0.35
                        } else {
                            0.
                        }
                    });
                }
            }
            _ => {}
        }
    }

    pub fn exit(&mut self, key: &str, p: f64, time: f64, seed: u32) {
        let p = p.clamp(0., 1.);
        match key {
            "slice" => self.bands(7, seed, |i| {
                in_expo(p)
                    * if i % 2 == 1 { -1. } else { 1. }
                    * 1600.
                    * 1.1
                    * (0.6 + 0.4 * motion::random(seed, i as u32, 41))
            }),
            "wipe" => {
                self.item[6] = 2.;
                self.item[7] = io_expo(p);
            }
            "shrink" => {
                let e = p.powi(3);
                self.item[2] *= 1. - e * 0.96;
                self.item[3] *= 1. - e * e;
                self.item[5] -= e * 0.2;
            }
            "blur" => {
                let e = p * p;
                self.item[4] += e * 30.;
                self.item[3] *= 1. - e;
                self.item[2] *= 1. + e * 0.2;
            }
            "stretch" => {
                let e = in_expo(p);
                self.item[0] *= 1. + 5. * e;
                self.item[1] *= 1. - 0.4 * e;
                self.item[3] *= 1. - smooth((p - 0.7) / 0.3);
                self.item[8] = 3.;
                self.item[9] = -0.8 * e;
                self.item[10] = 0.25 * e;
            }
            "glitch" => {
                let step = (time * 60.).floor() as u32;
                let amp = 138. * (0.3 + p * 2.2);
                self.bands(9, seed, |i| {
                    if random5(seed, step, i as u32, 61, 0) < 0.75 {
                        signed(seed, step, i as u32, 62) * amp
                    } else {
                        0.
                    }
                });
                if p > 0.55 {
                    self.item[3] *= if motion::random(seed, step, 63) < 0.5 {
                        0.15
                    } else {
                        1.
                    } * (1. - smooth((p - 0.8) / 0.2));
                }
            }
            _ => {}
        }
    }
}

pub(crate) fn entrance_glyph(
    kind: usize,
    p: f64,
    time: f64,
    i: usize,
    n: usize,
    seed: u32,
) -> [f64; 7] {
    if kind == 9 {
        let mut t = ID;
        t[5] = f64::from(
            p >= 1. || motion::random(seed, (time * 60.).floor() as u32, i as u32) < p * 1.25,
        );
        t
    } else {
        motion::glyph(kind, p, i, n, seed)
    }
}
pub(crate) fn hold_glyph(key: &str, time: f64, amt: f64, i: usize, seed: u32) -> [f64; 7] {
    let mut t = ID;
    match key {
        "jitter" => {
            let a = 0.025 * amt * 0.7;
            if a * 138. >= 0.2 {
                let step = (time * 60.).floor() as u32;
                t[0] = signed(seed, step, i as u32, 1) * a;
                t[1] = signed(seed, step, i as u32, 2) * a;
                t[4] = (signed(seed, step, i as u32, 3) * 4. * amt).to_radians();
            }
        }
        "wave" => {
            let q = time * 7. + i as f64 * 0.75;
            t[1] = q.sin() * 0.07 * amt;
            t[4] = (q.cos() * 5. * amt).to_radians();
        }
        _ => {}
    }
    t
}
pub(crate) fn exit_glyph(key: &str, p: f64, i: usize, seed: u32) -> [f64; 7] {
    let mut t = ID;
    if key == "scatter" {
        let q = ((p - motion::random(seed, i as u32, 51) * 0.35) / 0.65).clamp(0., 1.);
        let e = q.powi(3);
        let angle = motion::random(seed, i as u32, 52) * TAU;
        t[0] = angle.cos() * 1600. / 138. * 0.7 * e;
        t[1] = angle.sin() * 1600. / 138. * 0.45 * e;
        t[2] = 1. + e * 0.8;
        t[3] = t[2];
        t[4] = ((motion::random(seed, i as u32, 53) * 2. - 1.) * 540. * e).to_radians();
        t[5] = 1. - q * q;
    }
    t
}
pub(crate) fn combine(a: &mut [f64; 7], b: [f64; 7]) {
    a[0] += b[0];
    a[1] += b[1];
    a[2] *= b[2];
    a[3] *= b[3];
    a[4] += b[4];
    a[5] *= b[5];
    a[6] += b[6];
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn core_recipes_match_actual_jizura_execution() {
        let cases: serde_json::Value = serde_json::from_str(include_str!(
            "../../../../reference/jizura/core-recipe-fixtures.json"
        ))
        .unwrap();
        for c in cases.as_array().unwrap() {
            let group = c["group"].as_str().unwrap();
            let key = c["key"].as_str().unwrap();
            let seed = c["seed"].as_u64().unwrap() as u32;
            let p = c["p"].as_f64().unwrap();
            let time = c["time"].as_f64().unwrap();
            let amt = c["amt"].as_f64().unwrap();
            let i = c["i"].as_u64().unwrap() as usize;
            let n = c["n"].as_u64().unwrap() as usize;
            let mut recipe = Recipe::default();
            let glyph = match group {
                "enter" => {
                    recipe.entrance(key, p, seed, n);
                    entrance_glyph(
                        motion::ENTRANCES.iter().position(|k| *k == key).unwrap(),
                        p,
                        time,
                        i,
                        n,
                        seed,
                    )
                }
                "hold" => {
                    recipe.hold(key, time, 4., amt, seed);
                    hold_glyph(key, time, amt, i, seed)
                }
                _ => {
                    recipe.exit(key, p, time, seed);
                    exit_glyph(key, p, i, seed)
                }
            };
            for (field, actual) in [
                ("item", recipe.item.as_slice()),
                ("bands", recipe.bands.as_slice()),
                ("glyph", glyph.as_slice()),
            ] {
                for (j, value) in actual.iter().enumerate() {
                    if field == "glyph" && c["glyph"][5] == 0. && j != 5 {
                        continue;
                    }
                    let expected = c[field][j].as_f64().unwrap();
                    assert!(
                        (value - expected).abs() < 1e-9,
                        "{group}:{key} p={p} t={time} seed={seed} i={i} {field}[{j}]: {value} != {expected}"
                    );
                }
            }
            assert!((recipe.dx - c["dx"].as_f64().unwrap()).abs() < 1e-9);
        }
    }
}
