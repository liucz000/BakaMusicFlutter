//! Item-local graphic entrances from JIZURA 0.13.0 11p_enter.js (MIT).
//! Fixed-capacity commands: no frame allocations or executable drawing code.
use crate::realtime_pv_glyph::Geometry;
use crate::realtime_pv_motion as m;

pub(crate) const KEYS: [&str; 5] = ["shutter", "iris", "diagWipe", "blinds", "checker"];
pub(crate) const CAPACITY: usize = 512;
pub(crate) const COMMAND: usize = 12;
pub(crate) const HEADER: usize = 6;
pub(crate) const SIZE: usize = HEADER + CAPACITY * COMMAND * 2;
// Header: path-enabled, clip count, post count, size scale, opacity, reserved.
// Commands: opcode, coordinates[8], alpha, stroke width, reserved.
// Opcodes: 1 rect(x,y,w,h), 2 circle(cx,cy,r), 3 quadrilateral(x1,y1,...).

fn clamp(x: f64) -> f64 {
    x.clamp(0., 1.)
}
fn quart(x: f64) -> f64 {
    1. - (1. - clamp(x)).powi(4)
}
fn quint(x: f64) -> f64 {
    1. - (1. - clamp(x)).powi(5)
}
fn smooth(a: f64, b: f64, x: f64) -> f64 {
    let t = clamp((x - a) / (b - a));
    t * t * (3. - 2. * t)
}
fn order(i: usize, n: usize) -> f64 {
    if n > 1 { i as f64 / (n - 1) as f64 } else { 0. }
}

struct Commands<'a> {
    out: &'a mut [f64],
    overflow: bool,
}
impl Commands<'_> {
    fn push(&mut self, post: bool, op: f64, xy: &[f64], alpha: f64, stroke: f64) {
        let count = if post { 2 } else { 1 };
        let n = self.out[count] as usize;
        if n >= CAPACITY {
            self.overflow = true;
            return;
        }
        let offset = HEADER + (if post { CAPACITY } else { 0 }) * COMMAND + n * COMMAND;
        self.out[offset] = op;
        self.out[offset + 1..offset + 1 + xy.len()].copy_from_slice(xy);
        self.out[offset + 9] = alpha;
        self.out[offset + 10] = stroke;
        self.out[count] += 1.;
    }
}

pub(crate) fn identity(out: &mut [f64]) {
    out[3] = 1.;
    out[4] = 1.;
}

pub(crate) fn frame(key: &str, p: f64, seed: u32, g: &Geometry, out: &mut [f64]) {
    identity(out);
    if !KEYS.contains(&key) || g.font < 0.1 || g.width <= 0. || g.height <= 0. {
        return;
    }
    let p = clamp(p);
    let size = g.font;
    // Preserve supplied pixel extents exactly. Em -> pixel round trips can
    // change ceil-based strip/grid counts at integer boundaries.
    let [w, h] = g.pixels;
    out[0] = 1.;
    let mut c = Commands {
        out,
        overflow: false,
    };
    match key {
        "shutter" => {
            let grow = quint(p / 0.32);
            let t = clamp((p - 0.18) / 0.82);
            let open = if t < 0.5 {
                8. * t.powi(4)
            } else {
                1. - (-2. * t + 2.).powi(4) / 2.
            };
            let margin = size * 0.2;
            let hh = (h / 2. + margin) * open;
            if open <= 0. {
                c.push(false, 1., &[0., 0., 0., 0.], 1., 0.);
            } else {
                c.push(
                    false,
                    1.,
                    &[-w / 2. - margin, -hh, w + margin * 2., hh * 2.],
                    1.,
                    0.,
                );
            }
            let alpha = 1. - smooth(0.6, 0.9, p);
            if alpha > 0. {
                let thick = 2_f64.max(size * 0.03);
                let length = (w + margin * 2.) * grow;
                c.push(
                    true,
                    1.,
                    &[-length / 2., -hh - thick / 2., length, thick],
                    alpha,
                    0.,
                );
                if open > 0. {
                    c.push(
                        true,
                        1.,
                        &[-length / 2., hh - thick / 2., length, thick],
                        alpha,
                        0.,
                    );
                }
            }
        }
        "iris" => {
            let e = quart(p);
            let scale = 1.14 + (1. - 1.14) * e;
            c.out[3] = scale;
            // Commands are in rest space; the painter applies size scaling to
            // both glyphs and graphics, including the minimum pixel stroke.
            let radius = (w.hypot(h) / 2. + size * 0.25) * e;
            c.push(false, 2., &[0., 0., (0.01 / scale).max(radius)], 1., 0.);
            let alpha = 1. - smooth(0.3, 0.8, p);
            if alpha > 0. {
                c.push(
                    true,
                    2.,
                    &[0., 0., radius],
                    alpha,
                    (2. / scale).max(size * 0.03),
                );
            }
        }
        "diagWipe" => {
            let e_l = quart(p / 0.5);
            let t = clamp((p - 0.18) / 0.74);
            let e_t = if t < 0.5 {
                4. * t.powi(3)
            } else {
                1. - (-2. * t + 2.).powi(3) / 2.
            };
            let hv = h / 2. + size * 0.16;
            let half = w / 2. + size * 0.16 + 0.5 * hv;
            let leading = -half + 2. * half * e_l;
            let trailing = -half + 2. * half * e_t;
            let big = w + size * 4.;
            let dir = if m::random(seed, 17, 5) < 0.5 {
                -1.
            } else {
                1.
            };
            let polygon = |a: f64, b: f64| {
                [
                    dir * (a - 0.5 * hv),
                    -hv,
                    dir * (b - 0.5 * hv),
                    -hv,
                    dir * (b + 0.5 * hv),
                    hv,
                    dir * (a + 0.5 * hv),
                    hv,
                ]
            };
            c.push(false, 3., &polygon(-big, trailing), 1., 0.);
            if leading - trailing >= 0.5 {
                c.push(true, 3., &polygon(trailing, leading), 1., 0.);
            }
        }
        "blinds" => {
            let margin = size * 0.2;
            let y0 = -h / 2. - margin;
            let y1 = h / 2. + margin;
            let pitch = (size * 0.2).max((y1 - y0) / 40.);
            let n = ((y1 - y0) / pitch).ceil().max(1.) as usize;
            for i in 0..n {
                let e = quart((p - 0.55 * order(i, n)) / 0.45);
                if e <= 0. {
                    continue;
                }
                let center = y0 + (i as f64 + 0.5) * pitch;
                let half = pitch * 0.5 * e + 0.4;
                c.push(
                    false,
                    1.,
                    &[-w / 2. - margin, center - half, w + margin * 2., half * 2.],
                    1.,
                    0.,
                );
            }
            if c.out[1] == 0. {
                c.push(false, 1., &[0., 0., 0., 0.], 1., 0.);
            }
        }
        "checker" => {
            let width = w + size * 0.3;
            let height = h + size * 0.3;
            let mut cell = size * 0.34;
            while width / cell * (height / cell) > 320. {
                cell *= 1.25;
            }
            let nx = (width / cell).ceil() as usize;
            let ny = (height / cell).ceil() as usize;
            // Real shaped lyric boxes fit the budget. Extreme external aspect
            // ratios fall back as a whole, never to a truncated checker grid.
            if nx.checked_mul(ny).is_none_or(|n| n > CAPACITY) {
                c.overflow = true;
            } else {
                let ox = -(nx as f64) * cell / 2.;
                let oy = -(ny as f64) * cell / 2.;
                for iy in 0..ny {
                    for ix in 0..nx {
                        let d = ((ix + iy) & 1) as f64 * 0.25
                            + order(ix, nx) * 0.3
                            + m::random5(seed, ix as u32, iy as u32, 7, 0) * 0.08;
                        let u = clamp((p - d) / 0.22);
                        if u <= 0. {
                            continue;
                        }
                        let x = ox + (ix as f64 + 0.5) * cell;
                        let y = oy + (iy as f64 + 0.5) * cell;
                        let half = cell * 0.5 * quart(u) + 0.5;
                        c.push(
                            false,
                            1.,
                            &[x - half, y - half, half * 2., half * 2.],
                            1.,
                            0.,
                        );
                        if u < 0.75 {
                            let half =
                                cell * 0.5 * (1. - clamp(u / 0.75).powi(3)) * (u * 6.).min(1.);
                            if half > 0.5 {
                                c.push(
                                    true,
                                    1.,
                                    &[x - half, y - half, half * 2., half * 2.],
                                    0.9,
                                    0.,
                                );
                            }
                        }
                    }
                }
                if c.out[1] == 0. {
                    c.push(false, 1., &[0., 0., 0., 0.], 1., 0.);
                }
            }
        }
        _ => {}
    }
    if c.overflow {
        c.out.fill(0.);
        identity(c.out);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn commands_match_executed_upstream_clip_and_post_hooks() {
        let cases: serde_json::Value = serde_json::from_str(include_str!(
            "../../../../reference/jizura/graphics-fixtures.json"
        ))
        .unwrap();
        for case in cases.as_array().unwrap() {
            let font = case["font"].as_f64().unwrap();
            let g = Geometry::parse(
                &[
                    font,
                    case["width"].as_f64().unwrap(),
                    case["height"].as_f64().unwrap(),
                ],
                0,
            )
            .unwrap();
            let mut out = vec![0.; SIZE];
            frame(
                case["key"].as_str().unwrap(),
                case["p"].as_f64().unwrap(),
                case["seed"].as_u64().unwrap() as u32,
                &g,
                &mut out,
            );
            let expected = case["header"].as_array().unwrap();
            for (i, x) in expected.iter().enumerate() {
                assert!(
                    (out[i] - x.as_f64().unwrap()).abs() < 1e-8,
                    "header {case} [{i}]"
                );
            }
            for (post, field) in [(false, "clip"), (true, "post")] {
                for (i, command) in case[field].as_array().unwrap().iter().enumerate() {
                    let offset = HEADER + (if post { CAPACITY } else { 0 }) * COMMAND + i * COMMAND;
                    for (j, x) in command.as_array().unwrap().iter().enumerate() {
                        assert!(
                            (out[offset + j] - x.as_f64().unwrap()).abs() < 1e-8,
                            "{} p={} font={} width={} height={} {field}[{i}][{j}]: {} != {x}",
                            case["key"],
                            case["p"],
                            font,
                            case["width"],
                            case["height"],
                            out[offset + j]
                        );
                    }
                }
            }
        }
    }
    #[test]
    fn graphics_are_bounded_and_seek_stateless_with_degenerate_geometry() {
        for (width, height) in [(0., 0.), (1e7, 1e-4), (1e3, 3.), (12., 3.)] {
            let g = Geometry {
                font: 138.,
                pixels: [width * 138., height * 138.],
                width,
                height,
                glyphs: Vec::new(),
            };
            for key in KEYS {
                let mut first = vec![0.; SIZE];
                frame(key, 0.35, u32::MAX, &g, &mut first);
                assert!(first.iter().all(|x| x.is_finite()));
                assert!(first[1] <= CAPACITY as f64 && first[2] <= CAPACITY as f64);
                let mut second = vec![0.; SIZE];
                frame(key, 0.95, u32::MAX, &g, &mut second);
                second.fill(0.);
                frame(key, 0.35, u32::MAX, &g, &mut second);
                assert_eq!(first, second);
            }
        }
    }
}
