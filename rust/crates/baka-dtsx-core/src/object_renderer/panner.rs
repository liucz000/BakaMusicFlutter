//! TS 103 584 hull panning, with the QQ SDK's DTS speaker coordinates.
use super::{ObjectRenderError, PointSource, PointSourceControl, SourceNormalization};
use crate::{OutputLayout, Speaker};
mod extended;

const EPS: f64 = 1e-6;
const MAX_POINTS: usize = 20;
type Vector = [f64; 3];

#[derive(Debug, Clone)]
struct HullPoint {
    direction: Vector,
    integration_direction: [f32; 3],
    matrix_direction: [f32; 3],
    elevation: f64,
    fold: [f64; 10],
}

#[derive(Debug, Clone)]
struct Triangle {
    indices: [usize; 3],
    inverse: [Vector; 3],
}

#[derive(Debug, Clone)]
pub(super) struct Panner {
    points: Vec<HullPoint>,
    triangles: Vec<Triangle>,
    integration_facets: Vec<extended::Facet>,
    integration_points: Vec<usize>,
    physical_points: usize,
}

fn direction(azimuth: f64, elevation: f64) -> Vector {
    let (az_sin, az_cos) = azimuth.to_radians().sin_cos();
    let (el_sin, el_cos) = elevation.to_radians().sin_cos();
    [az_sin * el_cos, el_sin, -az_cos * el_cos]
}

fn sdk_degrees(degrees: f32) -> f64 {
    // hull_t_pan first rounds to signed integer millidegrees, ties away from
    // zero, then converts back with single-precision division.
    let scaled = degrees * 1000.;
    let rounded = (scaled + if scaled < 0. { -0.5 } else { 0.5 }) as i32;
    f64::from(rounded as f32 / 1000.)
}

fn dot(a: Vector, b: Vector) -> f64 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

fn cross(a: Vector, b: Vector) -> Vector {
    [
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    ]
}

fn inverse(a: Vector, b: Vector, c: Vector) -> Option<[Vector; 3]> {
    let rows = [cross(b, c), cross(c, a), cross(a, b)];
    let determinant = dot(a, rows[0]);
    (determinant.abs() > EPS).then(|| rows.map(|row| row.map(|v| v / determinant)))
}

impl Panner {
    pub(super) fn new(layout: OutputLayout) -> Self {
        use Speaker::*;
        let mut points = Vec::with_capacity(MAX_POINTS);
        for (index, speaker) in layout.speakers().iter().enumerate() {
            let (az, el) = match speaker {
                L => (-30., 0.),
                R => (30., 0.),
                C => (0., 0.),
                Ls => (-110., 0.),
                Rs => (110., 0.),
                Lh => (-45., 45.),
                Rh => (45., 45.),
                Lhr => (-135., 45.),
                Rhr => (135., 45.),
                Lfe1 => continue,
                _ => unreachable!("fixed output layout"),
            };
            let mut fold = [0.; 10];
            fold[index] = 1.;
            points.push(HullPoint {
                direction: direction(az, el),
                integration_direction: extended::layout_direction(az, el),
                matrix_direction: extended::matrix_direction(az, el),
                elevation: el,
                fold,
            });
        }
        let physical_points = points.len();
        let mut add = |az, el, entries: &[(usize, f64)]| {
            let mut fold = [0.; 10];
            for &(index, gain) in entries {
                fold[index] = gain;
            }
            points.push(HullPoint {
                direction: direction(az, el),
                integration_direction: extended::layout_direction(az, el),
                matrix_direction: extended::matrix_direction(az, el),
                elevation: el,
                fold,
            });
        };
        if layout == OutputLayout::Stereo {
            // Tables 5/6/56. The repeated RightLargest label in table 6 is a
            // typographical ambiguity; the SDK confirms the symmetric mapping.
            add(-135., 0., &[(0, 1.)]);
            add(135., 0., &[(1, 1.)]);
        }
        for el in [-45., 45.] {
            if el > 0. && layout == OutputLayout::Surround514 {
                continue;
            }
            add(-45., el, &[(0, 1.)]);
            add(45., el, &[(1, 1.)]);
            if layout == OutputLayout::Stereo {
                add(-135., el, &[(0, 1.)]);
                add(135., el, &[(1, 1.)]);
            } else {
                // Tables 34 and 60: -0.4576 dB / -10 dB. SDK's linear
                // coefficients are rounded to four decimal places.
                add(-135., el, &[(4, 0.9487), (5, 0.3162)]);
                add(135., el, &[(4, 0.3162), (5, 0.9487)]);
            }
        }
        let mut triangles = Vec::new();
        for i in 0..points.len() {
            for j in i + 1..points.len() {
                for k in j + 1..points.len() {
                    let indices = [i, j, k];
                    let elevations = indices.map(|n| points[n].elevation);
                    let upper = elevations.iter().all(|e| *e >= 0.);
                    let lower = elevations.iter().all(|e| *e <= 0.);
                    if !upper && !lower {
                        continue;
                    }
                    let Some(inverse) = inverse(
                        points[i].direction,
                        points[j].direction,
                        points[k].direction,
                    ) else {
                        continue;
                    };
                    let is_facet = points
                        .iter()
                        .filter(|p| (upper && p.elevation >= 0.) || (lower && p.elevation <= 0.))
                        .all(|p| {
                            inverse
                                .iter()
                                .map(|row| dot(*row, p.direction))
                                .sum::<f64>()
                                <= 1. + EPS
                        });
                    if is_facet {
                        triangles.push(Triangle { indices, inverse });
                    }
                }
            }
        }
        // SDK hull traversal orders equator (center first), upper and lower
        // vertices. Keep the point panner's established facet ordering intact.
        let mut point_order: Vec<_> = (0..points.len()).collect();
        point_order.sort_by_key(|&i| {
            let p = &points[i];
            let layer = if p.elevation == 0. {
                0
            } else if p.elevation > 0. {
                1
            } else {
                2
            };
            (
                layer,
                if p.elevation == 0. && p.direction[0] == 0. {
                    0
                } else {
                    i + 1
                },
            )
        });
        let mut ranks = [0; MAX_POINTS];
        for (rank, index) in point_order.iter().copied().enumerate() {
            ranks[index] = rank;
        }
        let mut integration_order: Vec<_> = triangles.iter().map(|t| t.indices).collect();
        for indices in &mut integration_order {
            indices.sort_by_key(|&i| ranks[i]);
        }
        integration_order.sort_by_key(|indices| indices.map(|i| ranks[i]));
        for indices in &mut integration_order {
            let [a, b, c] = indices.map(|i| points[i].direction);
            if dot(cross(a, b), c) < 0. {
                indices.reverse();
            }
        }
        let integration_facets = integration_order
            .into_iter()
            .map(|indices| extended::Facet::new(indices, &points))
            .collect();
        Self {
            points,
            triangles,
            integration_facets,
            integration_points: point_order,
            physical_points,
        }
    }

    pub(super) fn pan(&self, point: PointSource) -> Result<[f32; 10], ObjectRenderError> {
        self.pan_controlled(point.into())
    }

    pub(super) fn pan_controlled(
        &self,
        control: PointSourceControl,
    ) -> Result<[f32; 10], ObjectRenderError> {
        control.validate()?;
        let point = control.point;
        let position = direction(sdk_degrees(point.azimuth), sdk_degrees(point.elevation));
        let gains = self.fold(self.pan_vector(position)?, control.normalization)?;
        if control.snap_tolerance_degrees == 0. {
            return Ok(gains);
        }
        // The SDK snaps after panning. It uses raw f32 input angles and a
        // squared Cartesian threshold, not quantized angles or angular distance.
        let position =
            extended::matrix_direction(f64::from(point.azimuth), f64::from(point.elevation));
        let radians = control.snap_tolerance_degrees * (std::f32::consts::PI / 180.);
        let threshold = radians * radians * 0.25;
        let mut closest = f32::INFINITY;
        let mut selected = None;
        // Physical speakers follow SDK order (center before left/right). Equal
        // distances retain the first candidate. Virtual vertices cannot snap.
        for &index in &self.integration_points {
            if index >= self.physical_points {
                continue;
            }
            let speaker = &self.points[index];
            let d: [f32; 3] = std::array::from_fn(|i| position[i] - speaker.matrix_direction[i]);
            let distance = d[0] * d[0] + d[1] * d[1] + d[2] * d[2];
            if distance <= threshold && distance < closest {
                closest = distance;
                selected = Some(speaker);
            }
        }
        Ok(selected.map_or(gains, |p| p.fold.map(|g| g as f32)))
    }

    fn pan_vector(&self, position: Vector) -> Result<[f64; MAX_POINTS], ObjectRenderError> {
        let mut hull = [0.; MAX_POINTS];
        let mut significant = [0_u32; MAX_POINTS];
        let mut panned = [0_u32; MAX_POINTS];
        let mut count = 0;
        for triangle in &self.triangles {
            let g = triangle.inverse.map(|row| dot(row, position));
            if g.iter().any(|v| *v < -EPS) {
                continue;
            }
            let g = g.map(|v| v.max(0.));
            let [a, b, c] = triangle.indices;
            let edges = [(a, b), (a, c), (b, c)];
            if g.iter().filter(|v| **v > EPS).count() == 2 {
                let edge = if g[0] > EPS && g[1] > EPS {
                    (a, b)
                } else if g[0] > EPS && g[2] > EPS {
                    (a, c)
                } else {
                    (b, c)
                };
                if panned[edge.0] & (1 << edge.1) != 0 {
                    continue;
                }
                significant[edge.0] |= 1 << edge.1;
            }
            if edges
                .iter()
                .any(|&(a, b)| significant[a] & panned[a] & (1 << b) != 0)
            {
                continue;
            }
            for (a, b) in edges {
                panned[a] |= 1 << b;
            }
            for (index, gain) in triangle.indices.into_iter().zip(g) {
                hull[index] += gain;
            }
            count += 1;
        }
        if count == 0 {
            return Err(ObjectRenderError::UncoveredDirection);
        }
        Ok(hull.map(|g| g / f64::from(count)))
    }

    fn fold(
        &self,
        hull: [f64; MAX_POINTS],
        normalization: SourceNormalization,
    ) -> Result<[f32; 10], ObjectRenderError> {
        let mut gains = [0.; 10];
        for (index, p) in self.points.iter().enumerate() {
            for (gain, fold) in gains.iter_mut().zip(p.fold) {
                *gain += hull[index] * fold;
            }
        }
        if normalization == SourceNormalization::Amplitude {
            return Ok(self.normalize_amplitude(gains.map(|g| g as f32)));
        }
        // The common triplet-count factor cancels in the power normalization.
        let magnitude = gains.iter().map(|g| g * g).sum::<f64>().sqrt();
        if magnitude == 0. {
            return Ok(gains.map(|g| g as f32));
        }
        // The SDK normalizes the complete folded vector, then clamps negative
        // gains. Complementary extended shapes can therefore have power < 1.
        Ok(gains.map(|g| (g / magnitude).clamp(0., 1.) as f32))
    }

    fn normalize_amplitude(&self, mut gains: [f32; 10]) -> [f32; 10] {
        let mut sum = 0.;
        for &index in &self.integration_points {
            if index < self.physical_points {
                let channel = self.points[index]
                    .fold
                    .iter()
                    .position(|g| *g == 1.)
                    .unwrap();
                sum += gains[channel];
            }
        }
        if sum != 0. {
            for gain in &mut gains {
                *gain /= sum;
            }
        }
        gains.map(|g| g.clamp(0., 1.))
    }
}
