//! Numerical ports of JIZURA 0.13.0 01_util/05_anim; MIT, see third_party/licenses.
//! Units: translation/blur in em, rotation in radians. Shaping stays in Flutter.
pub(crate) const WIDTH: usize = 7;
/// Main-pass random drawing clock from 09_render.js. Continuous motion and
/// actual lyric/word timing remain separate; the clock is global, not cut-local.
pub(crate) fn random_step(time: f64) -> u32 {
    (time * 24. + 1e-6).floor() as i64 as u32
}
pub(crate) const ENTRANCES: [&str; 39] = [
    "cut",
    "type",
    "pop",
    "drop",
    "spin",
    "stretch",
    "wipe",
    "blur",
    "zoom",
    "flicker",
    "slice",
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
    "shutter",
    "iris",
    "diagWipe",
    "blinds",
    "checker",
];

pub(crate) fn random(a: u32, b: u32, c: u32) -> f64 {
    random5(a, b, c, 0, 0)
}

pub(crate) fn random5(a: u32, b: u32, c: u32, d: u32, e: u32) -> f64 {
    let mut h = 0x9e3779b9 ^ a;
    h = (h ^ (h >> 16)).wrapping_mul(0x85ebca6b);
    h = h.wrapping_add(b.wrapping_add(0x632be5ab).wrapping_mul(0xc2b2ae35));
    h = (h ^ (h >> 13)).wrapping_mul(0xc2b2ae35);
    h = h.wrapping_add(c.wrapping_add(0x5bd1e995).wrapping_mul(0x27d4eb2f));
    h = (h ^ (h >> 15)).wrapping_mul(0x165667b1);
    h = h.wrapping_add(d.wrapping_add(0x1b873593).wrapping_mul(0x85ebca6b));
    h = (h ^ (h >> 16)).wrapping_mul(0x27d4eb2f);
    h = h.wrapping_add(e.wrapping_add(0x68e31da4).wrapping_mul(0x9e3779b1));
    h = (h ^ (h >> 15)).wrapping_mul(0x2c1b3c6d);
    h = (h ^ (h >> 12)).wrapping_mul(0x297a2d39);
    f64::from(h ^ (h >> 15)) / 4294967296.
}

pub(crate) fn morph(p: f64) -> f64 {
    let p = p.clamp(0., 1.);
    if p < 0.5 {
        4. * p.powi(3)
    } else {
        1. - (-2. * p + 2.).powi(3) / 2.
    }
}

fn bounce(mut x: f64) -> f64 {
    let (n, d) = (7.5625, 2.75);
    if x < 1. / d {
        return n * x * x;
    }
    if x < 2. / d {
        x -= 1.5 / d;
        n * x * x + 0.75
    } else if x < 2.5 / d {
        x -= 2.25 / d;
        n * x * x + 0.9375
    } else {
        x -= 2.625 / d;
        n * x * x + 0.984375
    }
}

pub(crate) fn glyph(kind: usize, p: f64, i: usize, n: usize, seed: u32) -> [f64; WIDTH] {
    let p = p.clamp(0., 1.);
    let mut t = [0., 0., 1., 1., 0., 1., 0.];
    let fraction = if n > 1 { i as f64 / (n - 1) as f64 } else { 0. };
    match kind {
        1 => {
            t[5] = f64::from((i as f64) < (p * (n as f64 + 0.999)).floor());
        }
        2 => {
            let q = ((p - fraction * 0.45) / 0.55).clamp(0., 1.);
            t[5] = f64::from(q > 0.);
            t[2] = 1. + 3.6 * (q - 1.).powi(3) + 2.6 * (q - 1.).powi(2);
            t[3] = t[2];
            t[4] = (1. - q).powi(3) * (random(seed, i as u32, 9) * 2. - 1.) * 28_f64.to_radians();
        }
        3 => {
            let delay = if n > 1 {
                random(seed, i as u32, 4) * 0.5
            } else {
                0.
            };
            let q = ((p - delay) / 0.5).clamp(0., 1.);
            t[5] = f64::from(q > 0.);
            t[1] = -(1. - bounce(q)) * 2.4;
            t[2] = 1. - (1. - q) * 0.2;
            t[3] = 1. + (1. - q) * 0.5;
        }
        4 => {
            let q = ((p - fraction * 0.4) / 0.6).clamp(0., 1.);
            let e = if q >= 1. {
                1.
            } else {
                1. - 2_f64.powf(-10. * q)
            };
            t[5] = (q * 3.).min(1.);
            t[2] = 0.15 + 0.85 * e;
            t[3] = t[2];
            t[4] = (1. - e)
                * if random(seed, i as u32, 0) > 0.5 {
                    200_f64.to_radians()
                } else {
                    -200_f64.to_radians()
                };
        }
        _ => {}
    }
    t
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn random_clock_has_24hz_global_boundaries_and_js_integer_wrap() {
        assert_eq!(random_step(0.), 0);
        assert_eq!(random_step(0.0416), 0);
        assert_eq!(random_step(1. / 24.), 1);
        assert_eq!(random_step(3.25 + 0.25), 84);
        assert_eq!(random_step(-1. / 24.), u32::MAX);
    }
    #[test]
    fn matches_executed_upstream_recipe_traces() {
        let cases: serde_json::Value = serde_json::from_str(include_str!(
            "../../../../reference/jizura/motion-fixtures.json"
        ))
        .unwrap();
        for c in cases.as_array().unwrap() {
            let actual = glyph(
                c["kind"].as_u64().unwrap() as usize,
                c["p"].as_f64().unwrap(),
                c["i"].as_u64().unwrap() as usize,
                c["n"].as_u64().unwrap() as usize,
                c["seed"].as_u64().unwrap() as u32,
            );
            for (i, value) in actual.iter().enumerate() {
                // Hidden glyph transforms are intentionally identity in JS;
                // their coordinates are immaterial until alpha is nonzero.
                if c["values"][5] == 0. && i != 5 {
                    continue;
                }
                assert!(
                    (value - c["values"][i].as_f64().unwrap()).abs() < 1e-10,
                    "{c}: {actual:?}"
                );
            }
        }
    }
    #[test]
    fn entrances_settle_and_stagger_without_splitting_unicode() {
        for kind in 0..ENTRANCES.len() {
            for i in 0..6 {
                assert_eq!(glyph(kind, 1., i, 6, 123), [0., 0., 1., 1., 0., 1., 0.]);
                assert!(glyph(kind, 0.25, i, 6, 123).iter().all(|v| v.is_finite()));
            }
        }
        assert_eq!(glyph(2, 0.3, 5, 6, 123)[5], 0.);
        assert!(glyph(2, 0.3, 0, 6, 123)[5] > 0.);
        assert_eq!(morph(0.5), 0.5);
        assert_eq!(morph(1.), 1.);
    }
}
