//! Signed Android FFT mapping and display-clock visualizer motion.
//! Cone coefficients follow the reference renderer; artwork analyzer/motion is
//! adapted from RawS Music (Copyright 2024–2026 RawSMusic Contributors, Apache-2.0).
use std::panic::{AssertUnwindSafe, catch_unwind};

const BANDS: usize = 64;
const COVER_BANDS: usize = 112;
const MAX_PARTICLES: usize = 4096;
const PEAK_OFFSET: usize = 2 + COVER_BANDS + BANDS + MAX_PARTICLES * 4;
const OUTPUT_SIZE: usize = PEAK_OFFSET + BANDS;

#[derive(Clone)]
struct Particle {
    x: f32,
    y: f32,
    vx: f32,
    vy: f32,
    radius: f32,
    life: f32,
    initial_life: f32,
}
struct Motion {
    style: u32,
    levels: [f32; COVER_BANDS],
    targets: [f32; COVER_BANDS],
    analyzer: [f32; COVER_BANDS],
    displacement: [f32; BANDS],
    velocity: [f32; BANDS],
    pending: f32,
    capture_seconds: f32,
    particles: Vec<Particle>,
    random: u64,
    peaks: [f32; BANDS],
    peak_height: f32,
    peak_hold: f32,
    captured: bool,
    displayed: bool,
}
impl Default for Motion {
    fn default() -> Self {
        Self {
            style: 0,
            levels: [0.; COVER_BANDS],
            targets: [0.; COVER_BANDS],
            analyzer: [0.; COVER_BANDS],
            displacement: [0.; BANDS],
            velocity: [0.; BANDS],
            pending: 0.,
            capture_seconds: 0.,
            particles: Vec::with_capacity(MAX_PARTICLES),
            random: 0xbaa5_7519_c47a_3d91,
            peaks: [0.; BANDS],
            peak_height: 0.,
            peak_hold: 0.,
            captured: false,
            displayed: false,
        }
    }
}
fn magnitude(fft: &[u8], bin: usize) -> f32 {
    (fft[bin * 2] as i8 as f32).hypot(fft[bin * 2 + 1] as i8 as f32)
}
fn cone_targets(fft: &[u8]) -> [f32; BANDS] {
    let mut raw = [0_f32; BANDS];
    let bins = fft.len() / 2;
    if bins < 2 {
        return raw;
    }
    let mut start = 1;
    for (i, value) in raw.iter_mut().enumerate() {
        let end = (((i + 1) as f64 / 64. * ((bins - 1) as f64).ln()).exp() as usize)
            .max(start)
            .min(bins - 1);
        let mut peak = 0_f32;
        for bin in start..=end {
            peak = peak.max(magnitude(fft, bin));
        }
        *value = (peak / 180.).clamp(0., 1.);
        start = end + 1;
    }
    std::array::from_fn(|i| {
        let mut sum = 0.;
        let mut weight = 0.;
        for (j, w) in [0.1, 0.2, 0.4, 0.2, 0.1].iter().enumerate() {
            let k = i as isize + j as isize - 2;
            if (0..64).contains(&k) {
                sum += raw[k as usize] * w;
                weight += w;
            }
        }
        sum / weight
    })
}
fn centered_targets(fft: &[u8], rate: f32) -> [f32; BANDS] {
    let bins = fft.len() / 2;
    if bins < 2 {
        return [0.; BANDS];
    }
    std::array::from_fn(|i| {
        let distance = (((2. * i as f32 - 63.).abs() - 1.) / 62.).clamp(0., 1.);
        let bin = ((distance * (bins - 2) as f32) as usize).clamp(1, bins - 1);
        let freq = bin as f32 * rate / fft.len() as f32;
        (magnitude(fft, bin) / 128. * (1. + 11. * (freq / 20000.).clamp(0., 1.).powf(0.8)) * 5.)
            .clamp(0., 1.)
    })
}
fn cover_targets(fft: &[u8], rate: f32) -> [f32; COVER_BANDS] {
    let bins = fft.len() / 2;
    if bins < 2 {
        return [0.; COVER_BANDS];
    }
    let ratio = (20000_f32.min(rate * 0.49)).max(50.) / 25.;
    std::array::from_fn(|i| {
        let high_t = (i + 1) as f32 / COVER_BANDS as f32;
        let low = ((25. * ratio.powf(i as f32 / COVER_BANDS as f32) * fft.len() as f32 / rate)
            .floor() as usize)
            .clamp(1, bins - 1);
        let high = ((25. * ratio.powf(high_t) * fft.len() as f32 / rate).ceil() as usize)
            .clamp(low, bins - 1);
        let mut peak = 0_f32;
        let mut energy = 0.;
        for bin in low..=high {
            let m = magnitude(fft, bin) / 128.;
            peak = peak.max(m);
            energy += m * m;
        }
        let m = peak * 0.68 + (energy / (high - low + 1) as f32).sqrt() * 0.32;
        if m <= 0. {
            return 0.;
        }
        (((20. * m.log10() + 9. * high_t + 42.) / 36.)
            .clamp(0., 1.)
            .powf(1.45)
            * (1.06 - 0.16 * high_t))
            .clamp(0., 1.)
    })
}
impl Motion {
    fn rand(&mut self) -> f32 {
        self.random ^= self.random << 13;
        self.random ^= self.random >> 7;
        self.random ^= self.random << 17;
        (self.random >> 40) as f32 / 16777216.
    }
    fn update(
        &mut self,
        fft: &[u8],
        rate: i32,
        style: u32,
        seconds: f32,
        width: f32,
        height: f32,
        playing: bool,
        capture: bool,
    ) {
        if self.style != style {
            *self = Self::default();
            self.style = style;
        }
        let dt = if seconds.is_finite() {
            seconds.clamp(0., 0.1)
        } else {
            0.
        };
        let rate = if rate > 0 { rate as f32 } else { 44100. };
        self.capture_seconds += if seconds.is_finite() {
            seconds.clamp(0., 0.5)
        } else {
            0.
        };
        if capture {
            if style == 2 {
                let bins = fft.len() / 2;
                let capture_ms = if self.captured {
                    (self.capture_seconds * 1000.).clamp(1., 500.)
                } else {
                    66.
                };
                let mut raw = [0_f32; BANDS];
                let mut start = 1;
                if bins >= 2 {
                    for (i, value) in raw.iter_mut().enumerate() {
                        if start >= bins {
                            break;
                        }
                        let end = (((i + 1) as f64 / 64. * ((bins - 1) as f64).ln()).exp()
                            as usize)
                            .max(start)
                            .min(bins - 1);
                        let peak = (start..=end)
                            .map(|bin| magnitude(fft, bin))
                            .fold(0_f32, f32::max);
                        if peak > 0. {
                            let db =
                                20. * (peak / 180.).log10() + (start as f32).log2().clamp(0., 6.);
                            *value = ((db + 30.) / 30.).clamp(0., 1.);
                        }
                        start = end + 1;
                    }
                }
                for (i, value) in raw.iter_mut().enumerate() {
                    let decayed = self.analyzer[i] * (-capture_ms / 1000.).exp();
                    self.analyzer[i] = value.max(decayed);
                    *value = ((*value - decayed).max(0.) * 0.6 + *value * 0.7).clamp(0., 1.);
                }
                self.peak_hold = raw
                    .iter()
                    .copied()
                    .fold(0_f32, f32::max)
                    .max(self.peak_hold * (-capture_ms / 3000.).exp());
                if self.peak_hold > 0.45 {
                    let gain = (0.85 / self.peak_hold).clamp(1., 1.6);
                    for value in &mut raw {
                        *value = (*value * gain).clamp(0., 1.);
                    }
                }
                for i in 0..BANDS {
                    let mut sum = 0.;
                    let mut weight = 0.;
                    for (j, w) in [0.1, 0.2, 0.4, 0.2, 0.1].iter().enumerate() {
                        let k = i as isize + j as isize - 2;
                        if (0..64).contains(&k) {
                            sum += raw[k as usize] * w;
                            weight += w;
                        }
                    }
                    self.targets[i] = sum / weight;
                }
            } else if style == 9 {
                let raw = cover_targets(fft, rate);
                let dt = self.capture_seconds.clamp(0.008, 0.050);
                for (a, t) in self.analyzer.iter_mut().zip(raw) {
                    *a = if t > *a {
                        t.min(*a + 20. * dt)
                    } else {
                        t.max(*a - 4.5 * dt)
                    };
                }
                for i in 0..COVER_BANDS {
                    self.targets[i] = self.analyzer[i] * 0.78
                        + self.analyzer[i.saturating_sub(1)] * 0.11
                        + self.analyzer[(i + 1).min(COVER_BANDS - 1)] * 0.11;
                }
            } else if style == 4 {
                let bins = fft.len() / 2;
                for i in 0..BANDS {
                    if bins <= 2 {
                        self.targets[i] = 0.06;
                        continue;
                    }
                    let start = ((1. + (bins - 2) as f32 * (i as f32 / 64.).powi(2)) as usize)
                        .clamp(1, bins - 1);
                    let end = ((1. + (bins - 2) as f32 * ((i + 1) as f32 / 64.).powi(2)) as usize)
                        .clamp(start, bins - 1);
                    let peak = (start..=end)
                        .map(|bin| magnitude(fft, bin))
                        .fold(0_f32, f32::max);
                    let shaped = 0.06
                        + ((20. * peak.max(1.).log10() - 16.) / 36.)
                            .clamp(0., 1.)
                            .sqrt()
                            * 0.94;
                    let old = if self.targets[i] == 0. {
                        0.06
                    } else {
                        self.targets[i]
                    };
                    self.targets[i] = if shaped > old {
                        old * 0.42 + shaped * 0.58
                    } else {
                        old * 0.84 + shaped * 0.16
                    };
                }
            } else {
                let raw = if (5..=8).contains(&style) {
                    cone_targets(fft)
                } else {
                    centered_targets(fft, rate)
                };
                self.targets[..BANDS].copy_from_slice(&raw);
            }
            self.capture_seconds = 0.;
            self.captured = true;
        }
        if style == 9 {
            let dt = dt.clamp(1. / 240., 1. / 20.);
            for i in 0..COVER_BANDS {
                let target = if playing { self.targets[i] } else { 0. };
                let speed = if target > self.levels[i] {
                    62.
                } else if playing {
                    28.
                } else {
                    8.
                };
                self.levels[i] += (target - self.levels[i]) * (1. - (-dt * speed).exp());
            }
        } else if !playing {
            self.levels.fill(0.);
            self.particles.clear();
            self.displacement.fill(0.);
            self.velocity.fill(0.);
            self.pending = 0.;
        } else if (5..=8).contains(&style) {
            if width <= 0. || height <= 0. || !width.is_finite() || !height.is_finite() {
                return;
            }
            self.pending += dt;
            while self.pending >= 1. / 60. {
                self.pending -= 1. / 60.;
                let mut bursts = [0.; BANDS];
                for (i, burst) in bursts.iter_mut().enumerate() {
                    let delta = self.targets[i] - self.levels[i];
                    *burst = if delta > 0.02 { delta } else { 0. };
                    self.levels[i] = if (delta * height).abs() > 0.5 {
                        self.levels[i] + 0.1 * delta
                    } else {
                        self.targets[i]
                    };
                }
                if style == 5 {
                    for (i, burst) in bursts.into_iter().enumerate() {
                        if burst <= 0.02 || self.rand() >= (burst * 3. + 0.2).min(0.8) {
                            continue;
                        }
                        let strength = (burst / 0.4).clamp(0.05, 1.);
                        let launch = (0.6 * 2. * 0.85 * height * strength).sqrt();
                        for _ in 0..((6. * strength) as usize).clamp(1, 4) {
                            if self.particles.len() >= MAX_PARTICLES {
                                break;
                            }
                            let life = launch * 2. / 0.6 + 20. + (self.rand() * 15.).floor();
                            let p = Particle {
                                x: (i as f32 + 0.5) * width / 64.,
                                y: height,
                                vx: (self.rand() - 0.5) * 8. * strength,
                                vy: -(self.rand() * 0.4 + 0.8) * launch,
                                radius: strength * 2. + self.rand() * 2. + 1.5,
                                life,
                                initial_life: life,
                            };
                            self.particles.push(p);
                        }
                    }
                    self.particles.retain_mut(|p| {
                        p.x += p.vx;
                        p.y += p.vy;
                        p.vx *= 0.98;
                        p.vy = (p.vy + 0.6) * 0.98;
                        p.life -= 1.;
                        p.life > 0. && p.y <= height + p.radius
                    });
                } else if style == 6 {
                    for (i, burst) in bursts.into_iter().enumerate() {
                        if burst > 0.1 {
                            let sign = if self.rand() < 0.5 { 1. } else { -1. };
                            self.velocity[i] += burst * height * 0.5 * sign;
                        }
                    }
                    let force: [f32; BANDS] = std::array::from_fn(|i| {
                        -0.15 * self.displacement[i]
                            + if i > 0 {
                                (self.displacement[i - 1] - self.displacement[i]) * 0.48
                            } else {
                                0.
                            }
                            + if i < 63 {
                                (self.displacement[i + 1] - self.displacement[i]) * 0.48
                            } else {
                                0.
                            }
                    });
                    for (i, f) in force.into_iter().enumerate() {
                        self.velocity[i] = (self.velocity[i] + f) * 0.9;
                        self.displacement[i] += self.velocity[i];
                    }
                }
            }
        } else if style == 4 {
            self.levels[..BANDS].copy_from_slice(&self.targets[..BANDS]);
        } else if style == 2 {
            let display_ms = if self.displayed {
                (dt * 1000.).clamp(1., 100.)
            } else {
                16.666666
            };
            self.displayed = true;
            for i in 0..BANDS {
                let delta = self.targets[i] - self.levels[i];
                let tau = if delta > 0. { 60. } else { 160. };
                self.levels[i] = if delta.abs() * height.max(1.) <= 0.5 {
                    self.targets[i]
                } else {
                    self.levels[i] + delta * (1. - (-display_ms / tau).exp())
                };
            }
        } else {
            for i in 0..BANDS {
                self.levels[i] = if self.targets[i] > self.levels[i] {
                    self.levels[i]
                        + (self.targets[i] - self.levels[i]) * (1. - 0.92_f32.powf(dt * 60.))
                } else {
                    self.levels[i] * 0.98_f32.powf(dt * 60.)
                };
                if self.levels[i] < 0.0001 {
                    self.levels[i] = 0.;
                }
            }
        }
        if style == 2 {
            if self.peak_height != height {
                self.peaks.fill(height);
                self.peak_height = height;
            }
            let step = height / 40.;
            let thickness = step / 1.3;
            let gap = step - thickness;
            for i in 0..BANDS {
                let count = (self.levels[i] * 40.).floor();
                let top = if count > 0. {
                    height - ((count - 1.) * gap + count * thickness)
                } else {
                    height
                };
                self.peaks[i] = top.min((self.peaks[i] + dt * 60.).min(height));
            }
        }
    }
}

/// Single-thread-owned opaque motion state. Caller must release exactly once.
#[unsafe(no_mangle)]
pub extern "C" fn baka_visualization_new() -> *mut u8 {
    Box::into_raw(Box::new(Motion::default())).cast()
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_visualization_free(handle: *mut u8) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle.cast::<Motion>()) });
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_visualization_reset(handle: *mut u8) {
    if !handle.is_null() {
        unsafe {
            *handle.cast::<Motion>() = Motion::default();
        }
    }
}
/// Output: band count, particle count, 112 level slots, 64 string Y slots,
/// then 4096 particle (x,y,radius,alpha) slots, then 64 peak marker Y slots.
/// Returns -1 for invalid buffer arguments.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_visualization_update(
    handle: *mut u8,
    fft: *const u8,
    fft_len: usize,
    rate: i32,
    style: u32,
    seconds: f64,
    width: f64,
    height: f64,
    playing: bool,
    capture: bool,
    output: *mut f64,
    output_len: usize,
) -> i32 {
    if handle.is_null()
        || output.is_null()
        || output_len < OUTPUT_SIZE
        || fft_len > 32768
        || (fft.is_null() && fft_len != 0)
        || style > 9
        || !seconds.is_finite()
        || !width.is_finite()
        || !height.is_finite()
        || !(0.0..=1_000_000.0).contains(&width)
        || !(0.0..=1_000_000.0).contains(&height)
    {
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let motion = unsafe { &mut *handle.cast::<Motion>() };
        let bytes = if fft_len == 0 {
            &[]
        } else {
            unsafe { std::slice::from_raw_parts(fft, fft_len) }
        };
        motion.update(
            bytes,
            rate,
            style,
            seconds as f32,
            width as f32,
            height as f32,
            playing,
            capture,
        );
        let out = unsafe { std::slice::from_raw_parts_mut(output, output_len) };
        out[0] = if style == 9 { 112. } else { 64. };
        out[1] = motion.particles.len() as f64;
        for i in 0..COVER_BANDS {
            out[2 + i] = motion.levels[i] as f64;
        }
        for i in 0..BANDS {
            out[114 + i] = if height <= 4. {
                height * 0.5
            } else {
                (height * 0.5 + motion.displacement[i] as f64).clamp(2., height - 2.)
            };
        }
        for (i, p) in motion.particles.iter().enumerate() {
            let alpha = (p.life / p.initial_life).clamp(0., 1.)
                * if p.y < height as f32 * 0.15 {
                    (p.y / (height as f32 * 0.15)).clamp(0., 1.)
                } else {
                    1.
                };
            out[178 + i * 4..182 + i * 4].copy_from_slice(&[
                p.x as f64,
                p.y as f64,
                p.radius as f64,
                alpha as f64,
            ]);
        }
        for i in 0..BANDS {
            out[PEAK_OFFSET + i] = motion.peaks[i] as f64;
        }
        0
    }))
    .unwrap_or(-1)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn segmented_apk_provider_attack_release_and_peak_fall() {
        let mut m = Motion::default();
        m.update(&[127; 1024], 44100, 2, 1. / 60., 1080., 600., true, true);
        let expected = 1. - (-(1000. / 60.) / 60_f32).exp();
        assert!((m.levels[0] - expected).abs() < 1e-6);
        let count = (expected * 40.).floor();
        let thickness = 15. / 1.3;
        let top = 600. - ((count - 1.) * (15. - thickness) + count * thickness);
        assert!((m.peaks[0] - top).abs() < 1e-4);
        m.update(&[0; 1024], 44100, 2, 1. / 60., 1080., 600., true, true);
        assert!((m.levels[0] - expected * (-(1000. / 60.) / 160_f32).exp()).abs() < 1e-6);
        assert!((m.peaks[0] - top - 1.).abs() < 1e-4);
        m.update(&[], 44100, 2, 1. / 120., 1080., 600., false, false);
        assert!((m.peaks[0] - top - 1.5).abs() < 1e-4);
    }
    #[test]
    fn all_styles_remain_finite_at_capture_sizes_and_sample_rates() {
        for size in [0, 1, 2, 4, 512, 1024] {
            let fft: Vec<u8> = (0..size).map(|i| (i * 73) as u8).collect();
            for style in 0..=9 {
                for rate in [0, 8000, 44100, 48000, 192000] {
                    let mut m = Motion::default();
                    for frame in 0..10 {
                        m.update(
                            &fft,
                            rate,
                            style,
                            1. / 60.,
                            1080.,
                            600.,
                            true,
                            frame % 2 == 0,
                        );
                    }
                    assert!(
                        m.levels
                            .iter()
                            .all(|x| x.is_finite() && (0. ..=1.).contains(x))
                    );
                    assert!(m.displacement.iter().all(|x| x.is_finite()));
                    assert!(
                        m.particles
                            .iter()
                            .all(|p| p.x.is_finite() && p.y.is_finite())
                    );
                }
            }
        }
    }
    #[test]
    fn cone_motion_obeys_reference_physical_pixel_scaling() {
        let fft = [127; 1024];
        for style in [5, 6] {
            let mut logical = Motion::default();
            let mut physical = Motion::default();
            logical.update(&fft, 44100, style, 1. / 60., 360., 200., true, true);
            physical.update(&fft, 44100, style, 1. / 60., 1080., 600., true, true);
            assert_eq!(logical.levels, physical.levels);
            if style == 6 {
                for i in 0..64 {
                    assert!(
                        (physical.displacement[i] - logical.displacement[i] * 3.).abs() < 0.001
                    );
                }
            } else {
                assert!(!logical.particles.is_empty());
                assert_eq!(logical.particles.len(), physical.particles.len());
                for (a, b) in logical.particles.iter().zip(&physical.particles) {
                    assert_eq!(a.radius, b.radius);
                    assert!(((600. - b.y) - (200. - a.y) * 3_f32.sqrt()).abs() < 0.001);
                }
            }
        }
    }
    #[test]
    fn mirrored_512_capture_matches_peak_db_shaping_reference() {
        let mut m = Motion::default();
        m.update(&[64; 512], 44100, 4, 1. / 60., 400., 200., true, true);
        let peak = 64_f32.hypot(64.);
        let target = 0.06 + ((20. * peak.log10() - 16.) / 36.).sqrt() * 0.94;
        let expected = 0.06 * 0.42 + target * 0.58;
        assert!(
            m.levels[..64]
                .iter()
                .all(|value| (*value - expected).abs() < 1e-6)
        );
    }
    #[test]
    fn ffi_rejects_invalid_numeric_inputs_without_mutating_state() {
        unsafe {
            let handle = baka_visualization_new();
            let mut out = vec![42.; OUTPUT_SIZE];
            for (seconds, width, height) in [
                (f64::NAN, 400., 200.),
                (0.02, f64::INFINITY, 200.),
                (0.02, 400., f64::NAN),
                (0.02, -1., 200.),
                (0.02, 400., 1e30),
            ] {
                assert_eq!(
                    baka_visualization_update(
                        handle,
                        std::ptr::null(),
                        0,
                        44100,
                        7,
                        seconds,
                        width,
                        height,
                        true,
                        true,
                        out.as_mut_ptr(),
                        OUTPUT_SIZE
                    ),
                    -1
                );
                assert!(out.iter().all(|x| *x == 42.));
            }
            baka_visualization_free(handle);
        }
    }
    #[test]
    fn centered_attack_and_release_match_reference_frames() {
        let mut m = Motion::default();
        let fft = [127; 1024];
        m.update(&fft, 44100, 3, 1. / 60., 400., 200., true, true);
        assert!((m.levels[31] - 0.08).abs() < 1e-6);
        m.update(&[0; 1024], 44100, 3, 1. / 60., 400., 200., true, true);
        assert!((m.levels[31] - 0.08 * 0.98).abs() < 1e-6);
    }
    #[test]
    fn display_frames_do_not_resubmit_capture_smoothing() {
        let mut m = Motion::default();
        m.update(&[127; 1024], 44100, 4, 1. / 60., 400., 200., true, true);
        let captured = m.levels;
        m.update(&[], 44100, 4, 1. / 60., 400., 200., true, false);
        assert_eq!(m.levels, captured);
    }
    #[test]
    fn ffi_buffer_contract_and_lifecycle() {
        unsafe {
            let handle = baka_visualization_new();
            let mut out = vec![0.; OUTPUT_SIZE];
            assert_eq!(
                baka_visualization_update(
                    handle,
                    std::ptr::null(),
                    0,
                    44100,
                    9,
                    1. / 60.,
                    400.,
                    200.,
                    true,
                    true,
                    out.as_mut_ptr(),
                    OUTPUT_SIZE - 1
                ),
                -1
            );
            assert_eq!(
                baka_visualization_update(
                    handle,
                    std::ptr::null(),
                    0,
                    44100,
                    9,
                    1. / 60.,
                    400.,
                    200.,
                    true,
                    true,
                    out.as_mut_ptr(),
                    OUTPUT_SIZE
                ),
                0
            );
            assert_eq!(&out[..2], &[112., 0.]);
            assert!(out[2..114].iter().all(|value| *value == 0.));
            assert!(out[114..178].iter().all(|value| *value == 100.));
            baka_visualization_reset(handle);
            baka_visualization_free(handle);
        }
    }
    #[test]
    fn signed_fft_and_center_symmetry() {
        let mut fft = [0; 1024];
        fft[2] = 128;
        assert!((magnitude(&fft, 1) - 128.).abs() < 1e-6);
        let levels = centered_targets(&fft, 44100.);
        assert!(levels[31] > 0.);
        for i in 0..64 {
            assert_eq!(levels[i], levels[63 - i]);
        }
    }
    #[test]
    fn cone_normalized_kernel_and_small_input() {
        assert_eq!(cone_targets(&[]), [0.; 64]);
        let fft = [127; 1024];
        let levels = cone_targets(&fft);
        assert!((levels[0] - 179.60512 / 180.).abs() < 1e-5);
        assert!(levels.iter().all(|x| x.is_finite() && *x >= 0. && *x <= 1.));
    }
    #[test]
    fn fixed_step_is_refresh_independent() {
        let fft = [100; 1024];
        let mut a = Motion::default();
        let mut b = Motion::default();
        for _ in 0..60 {
            a.update(&fft, 44100, 7, 1. / 60., 400., 200., true, true);
        }
        for _ in 0..120 {
            b.update(&fft, 44100, 7, 1. / 120., 400., 200., true, true);
        }
        assert_eq!(a.levels, b.levels);
    }
    #[test]
    fn cover_release_and_reset() {
        let fft = [80; 1024];
        let mut m = Motion::default();
        for _ in 0..60 {
            m.update(&fft, 48000, 9, 1. / 60., 400., 200., true, true);
        }
        let previous = m.levels[40];
        assert!(previous > 0.5);
        m.update(&[], 48000, 9, 1. / 60., 400., 200., false, false);
        assert!(m.levels[40] < previous);
        m.update(&[], 48000, 3, 1. / 60., 400., 200., false, false);
        assert_eq!(m.levels, [0.; 112]);
    }
    #[test]
    fn particles_bound_and_strings_finite() {
        for style in [5, 6] {
            let mut m = Motion::default();
            for frame in 0..600 {
                let fft = [if frame % 10 < 5 { 127 } else { 0 }; 1024];
                m.update(&fft, 44100, style, 1. / 60., 400., 200., true, true);
            }
            assert!(m.particles.len() <= 4096);
            assert!(m.displacement.iter().all(|v| v.is_finite()));
        }
    }
}
