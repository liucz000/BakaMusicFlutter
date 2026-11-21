//! Coherent spherical source integration. Clip a source against each hull
//! facet, integrate the direction vector over that intersection, then pan the
//! integral. This is analytic integration, not a grid of sampled point sources.
use super::{HullPoint, MAX_POINTS, Panner, sdk_degrees};
use crate::object_renderer::{
    ExtendedSource, ExtendedSourceControl, ObjectRenderError, PointSource, PointSourceControl,
    SourceNormalization,
};
mod acos;

const EPS: f32 = 1e-6;
type Vector = [f32; 3];

#[derive(Debug, Clone)]
pub(super) struct Facet {
    indices: [usize; 3],
    points: [Vector; 3],
    inverse: [Vector; 3],
}

impl Facet {
    pub(super) fn new(indices: [usize; 3], points: &[HullPoint]) -> Self {
        let [a, b, c] = indices.map(|i| points[i].integration_direction);
        let [ma, mb, mc] = indices.map(|i| points[i].matrix_direction);
        let rows = [cross(mb, mc), cross(mc, ma), cross(ma, mb)];
        let [da, db, dc] = [ma, mb, mc].map(|v| v.map(f64::from));
        // The six determinant products accumulate in f64, then narrow to f32;
        // the cofactors and division use f32. The reference's generated hull
        // coefficients retain seven significant decimal digits.
        let determinant = (((da[2] * db[0] * dc[1]
            + (da[1] * db[2] * dc[0] + da[0] * db[1] * dc[2]))
            - da[2] * db[1] * dc[0])
            - da[1] * db[0] * dc[2])
            - da[0] * db[2] * dc[1];
        let determinant = determinant as f32;
        Self {
            indices,
            points: [a, b, c],
            inverse: rows.map(|row| row.map(|x| rounded_coefficient(f64::from(x / determinant)))),
        }
    }
}

fn rounded_coefficient(x: f64) -> f32 {
    if x.abs() < 1e-12 {
        return 0.;
    }
    let scale = 10_f64.powi(6 - x.abs().log10().floor() as i32);
    ((x * scale).round() / scale) as f32
}

// Public speaker directions are rounded before conversion to the f32 lattice
// used for epsilon clipping; matrices/facets/sphere gains are generated.
pub(super) fn layout_direction(az: f64, el: f64) -> Vector {
    super::direction(az, el).map(|x| ((x * 1e7).round() / 1e7) as f32)
}

pub(super) fn matrix_direction(az: f64, el: f64) -> Vector {
    let (sa, ca) = sin_cos(radians(az as f32));
    let (se, ce) = sin_cos(radians(el as f32));
    [ce * sa, se, -ce * ca]
}

fn dot(a: Vector, b: Vector) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

fn cross(a: Vector, b: Vector) -> Vector {
    [
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    ]
}

fn radians(degrees: f32) -> f32 {
    degrees * (std::f32::consts::PI / 180.)
}

fn sin_cos(radians: f32) -> (f32, f32) {
    (libm::sinf(radians), libm::cosf(radians))
}

fn length(v: Vector) -> f32 {
    let scale = v.into_iter().map(f32::abs).fold(0., f32::max);
    if scale == 0. {
        0.
    } else {
        scale * dot(v.map(|x| x / scale), v.map(|x| x / scale)).sqrt()
    }
}

fn unit(v: Vector) -> Vector {
    let scale = v.into_iter().map(f32::abs).fold(0., f32::max);
    if scale == 0. {
        return v;
    }
    let v = v.map(|x| x / scale);
    let n = dot(v, v).sqrt();
    v.map(|x| x / n)
}

// R_y(-azimuth) R_x(elevation) R_z(rotation), in the SDK's x/y/-z frame.
fn rotate(v: Vector, az: f32, el: f32, rotation: f32) -> Vector {
    let (s, c) = sin_cos(radians(-az));
    let yaw = [[c, 0., s], [0., 1., 0.], [-s, 0., c]];
    let (s, c) = sin_cos(radians(el));
    let pitch = [[1., 0., 0.], [0., c, -s], [0., s, c]];
    let (s, c) = sin_cos(radians(rotation));
    let roll = [[c, -s, 0.], [s, c, 0.], [0., 0., 1.]];
    let multiply = |a: [Vector; 3], b: [Vector; 3]| {
        std::array::from_fn(|i| {
            std::array::from_fn(|j| {
                // Each matrix product promotes f32 operands, accumulates in
                // f64, then stores f32. Applying the finished matrix to a
                // direction uses f32 instead.
                super::dot(
                    a[i].map(f64::from),
                    [b[0][j], b[1][j], b[2][j]].map(f64::from),
                ) as f32
            })
        })
    };
    multiply(multiply(yaw, pitch), roll).map(|row| dot(row, v))
}

#[derive(Clone, Copy)]
struct Polygon {
    vertices: [Vector; 16],
    count: usize,
}

impl Polygon {
    fn new(vertices: &[Vector]) -> Self {
        let mut result = Self {
            vertices: [[0.; 3]; 16],
            count: vertices.len(),
        };
        result.vertices[..vertices.len()].copy_from_slice(vertices);
        result
    }

    fn push(&mut self, v: Vector) -> Result<(), ObjectRenderError> {
        let slot = self
            .vertices
            .get_mut(self.count)
            .ok_or(ObjectRenderError::Capacity)?;
        *slot = v;
        self.count += 1;
        Ok(())
    }

    fn clip(self, normal: Vector, line: bool) -> Result<Self, ObjectRenderError> {
        let mut out = Self::new(&[]);
        for i in 0..self.count {
            let a = self.vertices[i];
            let b = self.vertices[(i + 1) % self.count];
            let a_in = dot(normal, a) >= -EPS;
            let b_in = dot(normal, b) >= -EPS;
            let edge = cross(a, b);
            if a_in {
                out.push(a)?;
            }
            // A line segment has no closing edge; polygons do.
            if a_in != b_in && (!line || i + 1 < self.count) {
                let intersection = if a_in {
                    cross(edge, normal)
                } else {
                    cross(normal, edge)
                };
                out.push(intersection)?;
            }
        }
        Ok(out)
    }

    fn integral(mut self, line: bool) -> Option<Vector> {
        if self.count < if line { 2 } else { 3 } {
            return None;
        }
        for p in &mut self.vertices[..self.count] {
            *p = unit(*p);
            *p = unit(*p);
        }
        if line {
            let [a, b] = [self.vertices[0], self.vertices[1]];
            let cosine = dot(a, b).clamp(-1., 1.);
            let weight = ((1. - cosine) / (1. + cosine)).max(0.).sqrt();
            return Some(std::array::from_fn(|i| (a[i] + b[i]) * weight));
        }
        let mut result = [0.; 3];
        for i in 0..self.count {
            let a = self.vertices[i];
            let b = self.vertices[(i + 1) % self.count];
            let angle = acos::acosf(dot(a, b).clamp(-1., 1.));
            let x = angle / std::f32::consts::PI;
            let sinc = if x == 0. {
                1.
            } else {
                let radians = x * std::f32::consts::PI;
                libm::sinf(radians) / radians
            };
            for (dest, x) in result.iter_mut().zip(cross(a, b)) {
                *dest += x / sinc;
            }
        }
        Some(result.map(|x| x / 2.))
    }
}

impl Panner {
    fn fold_extended(
        &self,
        hull: [f32; MAX_POINTS],
        normalization: SourceNormalization,
    ) -> [f32; 10] {
        let mut gains = [0.; 10];
        for &index in &self.integration_points {
            for (gain, fold) in gains.iter_mut().zip(self.points[index].fold) {
                *gain += hull[index] * fold as f32;
            }
        }
        if normalization == SourceNormalization::Amplitude {
            return self.normalize_amplitude(gains);
        }
        let mut power = 0.;
        for &index in &self.integration_points {
            if index < self.physical_points {
                let channel = self.points[index]
                    .fold
                    .iter()
                    .position(|g| *g == 1.)
                    .unwrap();
                power += gains[channel] * gains[channel];
            }
        }
        let magnitude = power.sqrt();
        if magnitude != 0. {
            for gain in &mut gains {
                *gain /= magnitude;
            }
        }
        gains.map(|g| g.clamp(0., 1.))
    }

    fn pan_integral(&self, position: Vector) -> Result<[f32; MAX_POINTS], ObjectRenderError> {
        if position.iter().any(|x| !x.is_finite()) {
            return Err(ObjectRenderError::UncoveredDirection);
        }
        // The SDK's integration helper weights triplet edges by one half and
        // averages all containing facets. Its caller applies that weight again.
        // The isolated point path uses a separate significant-edge dedup rule.
        let mut out = [0.; MAX_POINTS];
        let mut weight = 0.;
        for triangle in &self.integration_facets {
            let gains = triangle.inverse.map(|row| dot(row, position));
            if gains.iter().any(|g| *g < -EPS) {
                continue;
            }
            let w = if gains.iter().filter(|g| **g > EPS).count() == 2 {
                0.5
            } else {
                1.
            };
            weight += w;
            for (index, gain) in triangle.indices.into_iter().zip(gains) {
                out[index] += gain * w;
            }
        }
        if weight == 0. {
            return Err(ObjectRenderError::UncoveredDirection);
        }
        let divisor = f32::max(weight, 1.);
        Ok(out.map(|g| g / divisor / divisor))
    }

    fn integrate(
        &self,
        shape: Polygon,
        line: bool,
    ) -> Result<[f32; MAX_POINTS], ObjectRenderError> {
        let mut hull = [0.; MAX_POINTS];
        for triangle in &self.integration_facets {
            let [a, b, c] = triangle.points;
            let mut intersection = shape;
            for normal in [cross(a, b), cross(b, c), cross(c, a)] {
                intersection = intersection.clip(normal, line)?;
            }
            if line && intersection.count == 1 {
                return Err(ObjectRenderError::UncoveredDirection);
            }
            if let Some(integral) = intersection.integral(line) {
                if !line && length(integral) > 1. + EPS {
                    break;
                }
                // Exact tangencies may leave a zero-area polygon.
                if integral == [0.; 3] {
                    continue;
                }
                let gains = self.pan_integral(integral)?;
                for (dest, gain) in hull.iter_mut().zip(gains) {
                    *dest += gain;
                }
            }
        }
        Ok(hull)
    }

    fn rectangle(
        &self,
        width: f32,
        height: f32,
        az: f32,
        el: f32,
        rot: f32,
    ) -> Result<[f32; MAX_POINTS], ObjectRenderError> {
        let (sw, cw) = sin_cos(radians(width) / 2.);
        let (sh, ch) = sin_cos(radians(height) / 2.);
        let v = unit([ch * sw, sh * cw, -ch * cw]);
        let points = [
            [v[0], v[1], v[2]],
            [v[0], -v[1], v[2]],
            [-v[0], -v[1], v[2]],
            [-v[0], v[1], v[2]],
        ]
        .map(|p| rotate(p, az, el, rot));
        self.integrate(Polygon::new(&points), false)
    }

    fn short_line(
        &self,
        width: f32,
        az: f32,
        el: f32,
        rot: f32,
    ) -> Result<[f32; MAX_POINTS], ObjectRenderError> {
        let (s, c) = sin_cos(radians(width) / 2.);
        let points = [[-s, 0., -c], [s, 0., -c]].map(|p| rotate(p, az, el, rot));
        self.integrate(Polygon::new(&points), true)
    }

    fn line(
        &self,
        width: f32,
        az: f32,
        el: f32,
        rot: f32,
    ) -> Result<[f32; MAX_POINTS], ObjectRenderError> {
        if width < 180. {
            return self.short_line(width, az, el, rot);
        }
        // SDK avoids antipodal endpoints by using two 179-degree arcs.
        let front = self.short_line(179., az, el, rot)?;
        let back = self.short_line(179., az + 180., -el, rot)?;
        let omitted = if width < 360. {
            self.short_line(360. - width, az + 180., -el, rot)?
        } else {
            [0.; MAX_POINTS]
        };
        Ok(std::array::from_fn(|i| front[i] + back[i] - omitted[i]))
    }

    pub(in crate::object_renderer) fn pan_extended(
        &self,
        source: ExtendedSource,
    ) -> Result<[f32; 10], ObjectRenderError> {
        self.pan_extended_controlled(source.into())
    }

    pub(in crate::object_renderer) fn pan_extended_controlled(
        &self,
        control: ExtendedSourceControl,
    ) -> Result<[f32; 10], ObjectRenderError> {
        let source = control.source;
        source.validate()?;
        let az = sdk_degrees(source.azimuth) as f32;
        let el = sdk_degrees(source.elevation) as f32;
        let rot = sdk_degrees(source.rotation) as f32;
        let adjust = |degrees| {
            let value = sdk_degrees(degrees) as f32;
            if (179. ..=180.).contains(&value) {
                179.
            } else if (180. ..=181.).contains(&value) {
                181.
            } else {
                value
            }
        };
        let mut width = adjust(source.width);
        let mut height = adjust(source.height);
        if width > 180. && height > 0. && height < 180. {
            width = 179.;
        }
        if height > 180. && width > 0. && width < 180. {
            height = 179.;
        }
        if width == 0. && height == 0. {
            return self.pan_controlled(PointSourceControl {
                point: PointSource {
                    azimuth: source.azimuth,
                    elevation: source.elevation,
                    gain: source.gain,
                },
                snap_tolerance_degrees: 0.,
                normalization: control.normalization,
            });
        }
        let hull = if height == 0. {
            self.line(width, az, el, rot)?
        } else if width == 0. {
            self.line(height, az, el, rot + 90.)?
        } else if width < 180. && height < 180. {
            self.rectangle(width, height, az, el, rot)?
        } else {
            // Integral of the complete hull. The opposite rectangle is cut out
            // for sources wider AND taller than a hemisphere.
            // The SDK's built-in sphere table is generated by two opposing
            // 179-degree rectangles (its generic initialization uses 180,
            // subsequently clamped to 179). Generate it from geometry here.
            let front = self.rectangle(179., 179., 0., 0., 0.)?;
            let back = self.rectangle(179., 179., 180., 0., 0.)?;
            let mut all = std::array::from_fn(|i| front[i] + back[i]);
            if width < 360. && height < 360. {
                let cut = self.rectangle(360. - width, 360. - height, az + 180., el, rot)?;
                for (dest, x) in all.iter_mut().zip(cut) {
                    *dest -= x;
                }
            }
            all
        };
        Ok(self.fold_extended(hull, control.normalization))
    }
}

#[cfg(test)]
#[test]
fn generated_facets_invert_public_directions_and_reuse_bounded_geometry() {
    use crate::OutputLayout;
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround514,
    ] {
        let p = Panner::new(layout);
        assert!(p.points.len() <= MAX_POINTS);
        assert_eq!(
            p.integration_facets.len(),
            if layout == OutputLayout::Stereo {
                32
            } else {
                30
            }
        );
        for facet in &p.integration_facets {
            for (i, &index) in facet.indices.iter().enumerate() {
                for (j, &row) in facet.inverse.iter().enumerate() {
                    let actual = dot(row, p.points[index].matrix_direction);
                    assert!((actual - if i == j { 1. } else { 0. }).abs() < 3e-6);
                }
            }
        }
        let addresses = (
            p.points.as_ptr(),
            p.integration_facets.as_ptr(),
            p.integration_points.as_ptr(),
        );
        for width in [0., 0.001, 5., 179., 180., 181., 240., 360.] {
            p.pan_extended(ExtendedSource {
                azimuth: 0.,
                elevation: 0.,
                width,
                height: 30.,
                rotation: 0.,
                gain: 1.,
            })
            .unwrap();
        }
        assert_eq!(
            addresses,
            (
                p.points.as_ptr(),
                p.integration_facets.as_ptr(),
                p.integration_points.as_ptr()
            )
        );
    }
}
