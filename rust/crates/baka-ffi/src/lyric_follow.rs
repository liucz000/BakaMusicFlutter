struct Group {
    main: usize,
    members: Vec<usize>,
    start: f64,
    end: f64,
}

#[derive(Clone, Copy)]
struct Interlude {
    next: usize,
    start: f64,
    end: f64,
}

struct Follow {
    groups: Vec<Group>,
    count: usize,
    hot: Vec<bool>,
    buffered: Vec<bool>,
    anchor: usize,
    last_time: Option<f64>,
    stiffness: f64,
    damping: f64,
    interlude: bool,
    interval: Option<Interlude>,
}

impl Follow {
    fn new(rows: &[[f64; 4]], mapping: &mut [i32]) -> Self {
        let mut groups: Vec<Group> = Vec::new();
        for (index, row) in rows.iter().enumerate() {
            if row[2] == 0. || groups.is_empty() {
                let end = row[1];
                groups.push(Group {
                    main: index,
                    members: vec![index],
                    start: row[0],
                    end,
                });
                mapping[index * 2] = index as i32;
                mapping[index * 2 + 1] = 0;
            } else {
                let group = groups.last_mut().unwrap();
                group.members.push(index);
                mapping[index * 2] = group.main as i32;
                mapping[index * 2 + 1] = if row[3] < rows[group.main][3] { -1 } else { 1 };
            }
        }
        let mut starts: Vec<f64> = groups.iter().map(|group| group.start).collect();
        starts.sort_by(f64::total_cmp);
        for group in &mut groups {
            if group.end < group.start {
                let next = starts.partition_point(|start| *start <= group.start);
                group.end = starts.get(next).copied().unwrap_or(group.start + 3.);
            }
        }
        let count = groups.len();
        Self {
            groups,
            count: rows.len(),
            hot: vec![false; count],
            buffered: vec![false; count],
            anchor: 0,
            last_time: None,
            stiffness: 90.,
            damping: 15.,
            interlude: false,
            interval: None,
        }
    }

    fn frame(&mut self, time: f64, seeking: bool, flags: &mut [u8], output: &mut [f64]) -> i32 {
        let seek = seeking
            || self.last_time.is_none()
            || self
                .last_time
                .is_some_and(|last| time < last || (time - last).abs() > 1.2);
        let previous_anchor = self.anchor;
        let mut added = false;
        let mut remaining_buffered = false;
        for (index, group) in self.groups.iter().enumerate() {
            let hot = group.start <= time && time < group.end;
            added |= hot && !self.hot[index];
            remaining_buffered |= hot && self.buffered[index];
            self.hot[index] = hot;
        }
        if seek || added {
            self.buffered.copy_from_slice(&self.hot);
            if let Some(index) = self.buffered.iter().position(|active| *active) {
                self.anchor = index;
            } else if seek {
                self.anchor = self
                    .groups
                    .iter()
                    .position(|group| group.start >= time)
                    .unwrap_or(self.groups.len() - 1);
            }
        } else if !remaining_buffered {
            self.buffered.fill(false);
        }
        if self.buffered.iter().all(|active| !active) && time >= self.groups.last().unwrap().end {
            self.anchor = self.groups.len() - 1;
        }
        let interlude_time = time + 0.02;
        let interval =
            (self.anchor..=(self.anchor + 2).min(self.groups.len() - 1)).find_map(|next| {
                let start = if next == 0 {
                    0.
                } else {
                    self.groups[next - 1].end
                };
                let end = (self.groups[next].start - 0.25).max(start);
                if end - start >= 4. && start < interlude_time && interlude_time < end {
                    let previous = self.interval.filter(|previous| {
                        previous.next == next
                            && previous.end == end
                            && self.last_time.is_none_or(|last| time >= last)
                    });
                    Some(previous.unwrap_or(Interlude {
                        next,
                        start: start.max(interlude_time),
                        end,
                    }))
                } else {
                    None
                }
            });
        let interlude = interval.is_some();
        self.interval = interval;
        // Release ink and scroll towards the upcoming vocal in the same frame.
        // Waiting for that vocal to become hot makes gaps look like a serial
        // fade-then-scroll. Long interludes retain their existing waiting anchor
        // until the native interval exits; membership stays tied to vocal time.
        if !interlude && self.buffered.iter().all(|active| !active) {
            self.anchor = self
                .groups
                .iter()
                .position(|group| group.start >= time)
                .unwrap_or(self.groups.len() - 1);
        }
        if seek || previous_anchor != self.anchor || interlude != self.interlude {
            if seek || interlude {
                self.stiffness = 90.;
                self.damping = 15.;
            } else if self.anchor > 0 {
                let interval =
                    ((self.groups[self.anchor].start - self.groups[self.anchor - 1].start) * 1000.)
                        .clamp(100., 800.);
                let ratio = (1. - (interval - 100.) / 700.).powf(0.2);
                self.stiffness = 170. + ratio * 50.;
                self.damping = self.stiffness.sqrt() * 2.2;
            }
        }
        self.interlude = interlude;
        flags.fill(0);
        for (index, group) in self.groups.iter().enumerate() {
            let flag = u8::from(self.buffered[index]) | (u8::from(self.hot[index]) << 1);
            for member in &group.members {
                flags[*member] = flag;
            }
        }
        output[0] = self.anchor as f64;
        output[1] = self.stiffness;
        output[2] = self.damping;
        self.last_time = Some(time);
        self.groups[self.anchor].main as i32
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_lyric_follow_new(
    input: *const f64,
    count: usize,
    mapping: *mut i32,
) -> *mut u8 {
    if count == 0 || count > 20_000 || input.is_null() || mapping.is_null() {
        return std::ptr::null_mut();
    }
    let rows = unsafe { std::slice::from_raw_parts(input.cast::<[f64; 4]>(), count) };
    if rows.iter().flatten().any(|value| !value.is_finite()) {
        return std::ptr::null_mut();
    }
    let mapping = unsafe { std::slice::from_raw_parts_mut(mapping, count * 2) };
    Box::into_raw(Box::new(Follow::new(rows, mapping))).cast::<u8>()
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_lyric_follow_frame(
    handle: *mut u8,
    time: f64,
    seeking: bool,
    flags: *mut u8,
    count: usize,
    output: *mut f64,
) -> i32 {
    if handle.is_null() || flags.is_null() || output.is_null() || !time.is_finite() {
        return -1;
    }
    let state = unsafe { &mut *handle.cast::<Follow>() };
    if count != state.count {
        return -1;
    }
    state.frame(
        time,
        seeking,
        unsafe { std::slice::from_raw_parts_mut(flags, count) },
        unsafe { std::slice::from_raw_parts_mut(output, 3) },
    )
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_lyric_interlude_frame(
    handle: *mut u8,
    restart: bool,
    output: *mut f64,
) -> bool {
    if handle.is_null() || output.is_null() {
        return false;
    }
    let state = unsafe { &mut *handle.cast::<Follow>() };
    let Some(mut interval) = state.interval else {
        return false;
    };
    if restart {
        interval.start = state.last_time.unwrap_or(interval.start) + 0.02;
        state.interval = Some(interval);
    }
    let output = unsafe { std::slice::from_raw_parts_mut(output, 4) };
    output[0] = interval.next as f64;
    output[1] = interval.start;
    output[2] = interval.end;
    output[3] = state.groups[interval.next].main as f64;
    true
}

#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_interlude_motion(elapsed: f64, duration: f64, kind: i32) -> f64 {
    if !elapsed.is_finite()
        || !duration.is_finite()
        || duration <= 0.
        || elapsed < 0.
        || elapsed > duration
    {
        return 0.;
    }
    let breathe_duration = duration / (duration / 1.5).ceil();
    let mut scale = (1.5 * std::f64::consts::PI - elapsed / breathe_duration * 2.).sin() / 20. + 1.;
    let mut opacity = if elapsed < 0.5 {
        0.
    } else if elapsed < 1. {
        (elapsed - 0.5) / 0.5
    } else {
        1.
    };
    if elapsed < 2. {
        scale *= 1. - 2_f64.powf(-10. * elapsed / 2.);
    }
    let remaining = duration - elapsed;
    if remaining < 0.75 {
        let progress = (0.75 - remaining) / 0.75 / 2.;
        let back = 1.70158 * 1.525;
        let doubled = progress * 2.;
        scale *= 1. - (doubled * doubled * ((back + 1.) * doubled - back)) / 2.;
    }
    if remaining < 0.375 {
        opacity *= (remaining / 0.375).clamp(0., 1.);
    }
    if kind == 0 {
        return scale.max(0.) * 0.7;
    }
    if !(1..=3).contains(&kind) {
        return 0.;
    }
    let dots_duration = (duration - 0.75).max(f64::EPSILON);
    let phase = elapsed - dots_duration / 3. * f64::from(kind - 1);
    (opacity * (phase * 3. / dots_duration * 0.75).clamp(0.25, 1.)).clamp(0., 1.)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_lyric_follow_free(handle: *mut u8) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle.cast::<Follow>()) });
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_follow_spring(
    time: f64,
    start: f64,
    target: f64,
    velocity: f64,
    stiffness: f64,
    damping: f64,
    kind: i32,
) -> f64 {
    if ![time, start, target, velocity, stiffness, damping]
        .iter()
        .all(|value| value.is_finite())
        || stiffness <= 0.
        || damping < 0.
    {
        return 0.;
    }
    spring(time, start, target, velocity, stiffness, damping, 0.9, kind)
}

/// C2-continuous auto-follow trajectory. Seconds, logical pixels and their
/// derivatives; kind 0/1/2 evaluates position/velocity/acceleration, 3 duration.
/// Rest-to-rest motion minimizes jerk; retargets preserve the incoming motion.
#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_scroll_motion(
    time: f64,
    start: f64,
    target: f64,
    velocity: f64,
    acceleration: f64,
    stiffness: f64,
    kind: i32,
) -> f64 {
    if ![time, start, target, velocity, acceleration, stiffness]
        .iter()
        .all(|value| value.is_finite())
    {
        return if kind == 0 && target.is_finite() {
            target
        } else {
            0.
        };
    }
    let distance = (target - start).abs();
    let tempo = ((stiffness - 90.) / 130.).clamp(0., 1.);
    let mut duration = (0.46 - tempo * 0.10 + (distance / 100.).sqrt() * 0.065).clamp(0.36, 0.64);
    // Near-target corrections must not carry a fast incoming trajectory far
    // past the new target. Shorten the horizon without discarding derivatives.
    let span = distance.max(8.);
    if velocity.abs() > 1. {
        duration = duration.min((1.5 * span / velocity.abs()).max(0.12));
    }
    if acceleration.abs() > 1. {
        duration = duration.min((4. * span / acceleration.abs()).sqrt().max(0.12));
    }
    if kind == 3 {
        return duration;
    }
    if time <= 0. {
        return match kind {
            0 => start,
            1 => velocity,
            2 => acceleration,
            _ => 0.,
        };
    }
    if time >= duration {
        return if kind == 0 { target } else { 0. };
    }
    let u = time / duration;
    let delta = target - start;
    let v = velocity * duration;
    let a = acceleration * duration * duration;
    let c3 = 10. * delta - 6. * v - 1.5 * a;
    let c4 = -15. * delta + 8. * v + 1.5 * a;
    let c5 = 6. * delta - 3. * v - 0.5 * a;
    match kind {
        0 => start + u * (v + u * (a / 2. + u * (c3 + u * (c4 + u * c5)))),
        1 => (v + u * (a + u * (3. * c3 + u * (4. * c4 + u * 5. * c5)))) / duration,
        2 => (a + u * (6. * c3 + u * (12. * c4 + u * 20. * c5))) / (duration * duration),
        _ => 0.,
    }
}

fn spring(
    time: f64,
    start: f64,
    target: f64,
    velocity: f64,
    stiffness: f64,
    damping: f64,
    mass: f64,
    kind: i32,
) -> f64 {
    let time = time.max(0.);
    let delta = target - start;
    if damping >= 2. * (stiffness * mass).sqrt() {
        let angular = -(stiffness / mass).sqrt();
        let leftover = -angular * delta - velocity;
        let wave = delta + time * leftover;
        let decay = (time * angular).exp();
        if kind == 1 {
            -decay * (leftover + angular * wave)
        } else {
            target - wave * decay
        }
    } else {
        let decay_rate = damping / (2. * mass);
        let frequency = (stiffness / mass - decay_rate * decay_rate).sqrt();
        let offset = start - target;
        let coefficient = (velocity + decay_rate * offset) / frequency;
        let decay = (-decay_rate * time).exp();
        let wave = offset * (frequency * time).cos() + coefficient * (frequency * time).sin();
        if kind == 1 {
            decay
                * (-decay_rate * wave
                    + frequency
                        * (-offset * (frequency * time).sin()
                            + coefficient * (frequency * time).cos()))
        } else {
            target + decay * wave
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_line_scale(
    time: f64,
    start: f64,
    velocity: f64,
    active: bool,
    playing: bool,
    background: bool,
    kind: i32,
) -> f64 {
    let target = if active || !playing {
        1.
    } else if background {
        0.75
    } else {
        0.97
    };
    if kind == 2 {
        return target;
    }
    if ![time, start, velocity]
        .iter()
        .all(|value| value.is_finite())
    {
        return target;
    }
    let (mass, stiffness, damping) = if background {
        (1., 50., 20.)
    } else {
        (2., 100., 25.)
    };
    spring(
        time, start, target, velocity, stiffness, damping, mass, kind,
    )
}

#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_background_motion(slide: f64, kind: i32) -> f64 {
    if !slide.is_finite() {
        return 0.;
    }
    let progress = (1. - slide.abs() / 80.).clamp(0., 1.);
    if kind == 0 {
        0.8 + progress * 0.2
    } else {
        progress
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_edge_blur(position: f64, height: f64, kind: i32) -> f64 {
    if !position.is_finite() || !height.is_finite() || height <= 0. {
        return 0.;
    }
    let band = (height * 0.08).clamp(12., 48.).min(height / 2.);
    if kind == 1 {
        return band;
    }
    if position < 0. || position > height {
        return 0.;
    }
    let distance = position.min(height - position);
    let amount = (1. - distance / band).clamp(0., 1.);
    1.4 * amount * amount * (3. - 2. * amount)
}

#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_group_blur(
    index: i32,
    anchor: i32,
    latest: i32,
    buffered: bool,
    scrolling: bool,
    compact: bool,
) -> f64 {
    if index < 0 || scrolling || buffered || (index >= anchor && index < latest) {
        return 0.;
    }
    let index = i64::from(index);
    let anchor = i64::from(anchor.max(0));
    let latest = i64::from(latest).max(anchor);
    let distance = if index < anchor {
        anchor - index
    } else {
        (index - latest).abs()
    };
    let distance = (distance - if compact { 1 } else { 2 }).max(0);
    if distance == 0 {
        return 0.;
    }
    ((0.65 + distance as f64 * 0.85) * if compact { 0.8 } else { 1. }).min(5.)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_lyric_non_dynamic(counts: *const i32, count: usize) -> bool {
    if counts.is_null() || count == 0 || count > 20_000 {
        return true;
    }
    unsafe { std::slice::from_raw_parts(counts, count) }
        .iter()
        .all(|words| *words <= 1)
}

#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_group_opacity(non_dynamic: bool, buffered: bool) -> f64 {
    if buffered {
        0.85
    } else if non_dynamic {
        0.2
    } else {
        1.
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_line_alpha(
    non_dynamic: bool,
    active: bool,
    background: bool,
    kind: i32,
) -> f64 {
    if kind == 1 {
        if background { 0.4 } else { 1. }
    } else if non_dynamic {
        0.5
    } else if active {
        0.618
    } else {
        0.3
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_subline_motion(time: f64, start: f64, target: f64, kind: i32) -> f64 {
    if kind == 2 {
        return 0.45;
    }
    let target = if target.is_finite() {
        target.clamp(0., 1.)
    } else {
        1.
    };
    if !time.is_finite() || !start.is_finite() || time >= 0.45 {
        return if kind == 1 { 0. } else { target };
    }
    let start = start.clamp(0., 1.);
    if time < 0.25 {
        return if kind == 1 { 0. } else { start };
    }
    let progress = ((time - 0.25) / 0.2).clamp(0., 1.);
    let mut low: f64 = 0.;
    let mut high = 1.;
    for _ in 0..48 {
        let parameter = (low + high) / 2.;
        let inverse = 1. - parameter;
        let x = 0.75 * inverse * inverse * parameter
            + 0.75 * inverse * parameter * parameter
            + parameter.powi(3);
        if x < progress {
            low = parameter;
        } else {
            high = parameter;
        }
    }
    let parameter = (low + high) / 2.;
    let inverse = 1. - parameter;
    if kind == 1 {
        let derivative_x = 0.75 * inverse * inverse + 2.25 * parameter * parameter;
        let derivative_y = 0.3 * inverse * inverse + 5.4 * inverse * parameter;
        (target - start) * derivative_y / derivative_x / 0.2
    } else {
        let ease = 0.3 * inverse * inverse * parameter
            + 3. * inverse * parameter * parameter
            + parameter.powi(3);
        start + (target - start) * ease
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn sublines_and_background_use_pc_alpha_and_delayed_css_ease() {
        assert_eq!(baka_lyric_line_alpha(true, true, false, 0), 0.5);
        assert_eq!(baka_lyric_line_alpha(true, false, true, 0), 0.5);
        assert_eq!(baka_lyric_line_alpha(false, true, true, 0), 0.618);
        assert_eq!(baka_lyric_line_alpha(false, false, false, 0), 0.3);
        assert_eq!(baka_lyric_line_alpha(false, true, true, 1), 0.4);
        assert_eq!(baka_lyric_line_alpha(false, false, false, 1), 1.);
        for (start, target) in [(0.3, 0.618), (0.618, 0.3)] {
            assert_eq!(baka_lyric_subline_motion(0.249, start, target, 0), start);
            assert_eq!(baka_lyric_subline_motion(0.249, start, target, 1), 0.);
            assert!(
                (baka_lyric_subline_motion(0.35, start, target, 0)
                    - (start + (target - start) * 0.8024033877))
                    .abs()
                    < 1e-8
            );
            let derivative = (baka_lyric_subline_motion(0.350001, start, target, 0)
                - baka_lyric_subline_motion(0.349999, start, target, 0))
                / 0.000002;
            assert!((baka_lyric_subline_motion(0.35, start, target, 1) - derivative).abs() < 1e-5);
            assert_eq!(baka_lyric_subline_motion(0.45, start, target, 0), target);
            assert_eq!(baka_lyric_subline_motion(1., start, target, 1), 0.);
            assert_eq!(
                baka_lyric_subline_motion(f64::NAN, start, target, 0),
                target
            );
        }
        assert_eq!(baka_lyric_subline_motion(0., 0., 0., 2), 0.45);
    }
    #[test]
    fn document_mode_and_group_opacity_match_pc() {
        unsafe {
            assert!(baka_lyric_non_dynamic([0, 1, 1].as_ptr(), 3));
            assert!(!baka_lyric_non_dynamic([0, 1, 2].as_ptr(), 3));
            assert!(baka_lyric_non_dynamic(std::ptr::null(), 1));
            assert!(baka_lyric_non_dynamic([2].as_ptr(), 0));
            assert!(baka_lyric_non_dynamic([2].as_ptr(), 20_001));
        }
        for non_dynamic in [false, true] {
            assert_eq!(baka_lyric_group_opacity(non_dynamic, true), 0.85);
        }
        assert_eq!(baka_lyric_group_opacity(true, false), 0.2);
        assert_eq!(baka_lyric_group_opacity(false, false), 1.);
    }
    #[test]
    fn edge_blur_is_continuous_symmetric_and_bounded_by_viewport() {
        for height in [100., 400., 800., 2000.] {
            let band = baka_lyric_edge_blur(0., height, 1);
            assert!(band <= 48. && band <= height / 2.);
            assert_eq!(baka_lyric_edge_blur(height / 2., height, 0), 0.);
            let mut previous = 1.4;
            for index in 0..=100 {
                let position = band * index as f64 / 100.;
                let blur = baka_lyric_edge_blur(position, height, 0);
                assert!(blur <= previous + 1e-10);
                assert!((blur - previous).abs() < 0.025);
                assert!((blur - baka_lyric_edge_blur(height - position, height, 0)).abs() < 1e-10);
                previous = blur;
            }
        }
        assert_eq!(baka_lyric_edge_blur(f64::NAN, 400., 0), 0.);
        assert_eq!(baka_lyric_edge_blur(0., 0., 0), 0.);
        assert_eq!(baka_lyric_edge_blur(-1., 400., 0), 0.);
    }
    #[test]
    fn group_blur_matches_pc_compact_wide_and_buffered_region() {
        for compact in [false, true] {
            assert_eq!(baka_lyric_group_blur(8, 8, 10, false, false, compact), 0.);
            assert_eq!(baka_lyric_group_blur(1, 8, 10, true, false, compact), 0.);
            assert_eq!(baka_lyric_group_blur(1, 8, 10, false, true, compact), 0.);
            assert_eq!(baka_lyric_group_blur(10, 8, 10, false, false, compact), 0.);
            assert_eq!(baka_lyric_group_blur(-1, 8, 10, false, false, compact), 0.);
        }
        assert_eq!(baka_lyric_group_blur(6, 8, 10, false, false, false), 0.);
        assert_eq!(baka_lyric_group_blur(5, 8, 10, false, false, false), 1.5);
        assert_eq!(baka_lyric_group_blur(12, 8, 10, false, false, false), 0.);
        assert_eq!(baka_lyric_group_blur(13, 8, 10, false, false, false), 1.5);
        assert!((baka_lyric_group_blur(6, 8, 10, false, false, true) - 1.2).abs() < 1e-10);
        assert!((baka_lyric_group_blur(12, 8, 10, false, false, true) - 1.2).abs() < 1e-10);
        assert_eq!(
            baka_lyric_group_blur(i32::MAX, i32::MIN, i32::MIN, false, false, true),
            5.
        );
    }
    fn timeline(rows: &[[f64; 4]]) -> Follow {
        Follow::new(rows, &mut vec![0; rows.len() * 2])
    }
    fn frame(state: &mut Follow, time: f64, seek: bool) -> (i32, Vec<u8>, [f64; 3]) {
        let mut flags = vec![0; state.count];
        let mut output = [0.; 3];
        let anchor = state.frame(time, seek, &mut flags, &mut output);
        (anchor, flags, output)
    }
    #[test]
    fn interlude_intro_gap_and_seek_keep_native_phase() {
        let mut state = timeline(&[[5., 6., 0., 5.], [15., 16., 0., 15.]]);
        frame(&mut state, 0., false);
        let intro = state.interval.unwrap();
        assert_eq!((intro.next, intro.start, intro.end), (0, 0.02, 4.75));
        frame(&mut state, 2., true);
        assert_eq!(state.interval.unwrap().start, intro.start);
        frame(&mut state, 4.74, false);
        assert!(state.interval.is_none());
        frame(&mut state, 6.1, false);
        let gap = state.interval.unwrap();
        assert_eq!((gap.next, gap.end), (1, 14.75));
        frame(&mut state, 8., true);
        assert_eq!(state.interval.unwrap().start, gap.start);
        let mut output = [0.; 4];
        unsafe {
            assert!(baka_lyric_interlude_frame(
                (&mut state as *mut Follow).cast(),
                true,
                output.as_mut_ptr()
            ));
            assert!(!baka_lyric_interlude_frame(
                std::ptr::null_mut(),
                false,
                output.as_mut_ptr()
            ));
        }
        assert_eq!(output, [1., 8.02, 14.75, 1.]);
        frame(&mut state, 7., true);
        assert_eq!(state.interval.unwrap().start, 7.02);
        frame(&mut state, 17., true);
        assert!(state.interval.is_none());
    }
    #[test]
    fn interlude_requires_four_seconds_and_excludes_overlap() {
        for (next, expected) in [(5.25, true), (5.24, false), (0.5, false)] {
            let mut state = timeline(&[[0., 1., 0., 0.], [next, next + 1., 0., next]]);
            frame(&mut state, 1.1, true);
            assert_eq!(state.interval.is_some(), expected);
        }
    }
    #[test]
    fn interlude_motion_matches_pc_entrance_progress_and_exit() {
        assert_eq!(baka_lyric_interlude_motion(0., 8., 0), 0.);
        for kind in 1..=3 {
            assert_eq!(baka_lyric_interlude_motion(0.49, 8., kind), 0.);
            assert!((baka_lyric_interlude_motion(0.75, 8., kind) - 0.125).abs() < 1e-10);
            assert_eq!(baka_lyric_interlude_motion(8.01, 8., kind), 0.);
            assert!(
                baka_lyric_interlude_motion(7.9, 8., kind)
                    < baka_lyric_interlude_motion(7.7, 8., kind)
            );
        }
        assert!((baka_lyric_interlude_motion(2., 8., 1) - 2. * 3. / 7.25 * 0.75).abs() < 1e-10);
        assert_eq!(baka_lyric_interlude_motion(2., 8., 2), 0.25);
        assert_eq!(baka_lyric_interlude_motion(f64::NAN, 8., 0), 0.);
        assert_eq!(baka_lyric_interlude_motion(1., 0., 0), 0.);
    }
    #[test]
    fn buffered_overlap_holds_until_a_new_group_arrives() {
        let mut state = timeline(&[[0., 0.5, 0., 0.], [0.2, 1., 0., 0.2], [0.8, 1.2, 0., 0.8]]);
        assert_eq!(frame(&mut state, 0., false).1, [3, 0, 0]);
        assert_eq!(frame(&mut state, 0.2, false).0, 0);
        let ended = frame(&mut state, 0.5, false);
        assert_eq!(ended.0, 0);
        assert_eq!(ended.1, [1, 3, 0]);
        let incoming = frame(&mut state, 0.8, false);
        assert_eq!(incoming.0, 1);
        assert_eq!(incoming.1, [0, 3, 3]);
        assert_eq!(frame(&mut state, 1.2, false).0, 2);
    }
    #[test]
    fn seeks_clear_buffers_and_pick_upcoming_groups_in_gaps() {
        let mut state = timeline(&[[1., 2., 0., 1.], [3., 4., 0., 3.]]);
        assert_eq!(frame(&mut state, 0., false).0, 0);
        assert_eq!(frame(&mut state, 1., false).1, [3, 0]);
        assert_eq!(frame(&mut state, 2., false).0, 1);
        assert_eq!(frame(&mut state, 2.5, true).0, 1);
        assert_eq!(frame(&mut state, 2.5, true).1, [0, 0]);
        assert_eq!(frame(&mut state, 3., false).0, 1);
        assert_eq!(frame(&mut state, 1., false).0, 0);
        assert_eq!(frame(&mut state, 20., false).0, 1);
    }
    #[test]
    fn release_scrolls_during_the_gap_without_activating_the_next_vocal() {
        for gap in [0.1, 0.5, 1., 3.9] {
            let next = 1. + gap;
            let mut state = timeline(&[[0., 1., 0., 0.], [next, next + 1., 0., next]]);
            frame(&mut state, 0.9, false);
            let release = frame(&mut state, 1., false);
            assert_eq!(release.0, 1, "gap={gap}");
            assert_eq!(release.1, [0, 0]);
            assert!(release.2[1] > 90.);
            assert!(state.interval.is_none());
            assert_eq!(frame(&mut state, next - 0.001, false).1, [0, 0]);
            assert_eq!(frame(&mut state, next, false).1, [0, 3]);
            assert_eq!(frame(&mut state, next + 1., false).0, 1);
            assert_eq!(frame(&mut state, 0.5, false).0, 0);
        }
    }
    #[test]
    fn waiting_exit_scrolls_before_the_next_vocal_but_not_during_the_wait() {
        let mut state = timeline(&[[0., 1., 0., 0.], [8., 9., 0., 8.]]);
        frame(&mut state, 0.9, false);
        assert_eq!(frame(&mut state, 1., false).0, 0);
        assert!(state.interval.is_some());
        for time in [2., 3., 4., 5., 6., 7., 7.72] {
            assert_eq!(frame(&mut state, time, false).0, 0);
            assert!(state.interval.is_some());
        }
        let exit = frame(&mut state, 7.74, false);
        assert_eq!(exit.0, 1);
        assert_eq!(exit.1, [0, 0]);
        assert!(state.interval.is_none());
        assert_eq!(frame(&mut state, 7.99, false).0, 1);
        assert_eq!(frame(&mut state, 8., false).1, [0, 3]);
        assert!(frame(&mut state, 2., true).1.iter().all(|flag| *flag == 0));
        assert!(state.interval.is_some());
    }
    #[test]
    fn background_members_do_not_create_scroll_anchors_or_shorten_plain_main_lines() {
        let rows = [
            [0., -1., 0., 0.2],
            [0., 0.4, 1., 0.1],
            [0.4, 0.8, 1., 0.4],
            [1., 2., 0., 1.],
        ];
        let mut mapping = [0; 8];
        let mut state = Follow::new(&rows, &mut mapping);
        assert_eq!(mapping, [0, 0, 0, -1, 0, 1, 3, 0]);
        assert_eq!(state.groups.len(), 2);
        assert_eq!(frame(&mut state, 0.8, false).1, [3, 3, 3, 0]);
        assert_eq!(frame(&mut state, 1., false).0, 3);
        assert_eq!(frame(&mut state, 1., false).2[0], 1.);
    }
    #[test]
    fn rhythm_selects_desktop_stiffness_and_seek_restores_soft_spring() {
        for (interval, expected) in [(0.1, 220.), (0.8, 170.), (2., 170.)] {
            let mut state = timeline(&[
                [0., interval, 0., 0.],
                [interval, interval + 1., 0., interval],
            ]);
            frame(&mut state, 0., false);
            if interval > 1.2 {
                frame(&mut state, interval / 2., false);
            }
            let result = frame(&mut state, interval, false);
            assert!((result.2[1] - expected).abs() < 1e-10);
            assert!((result.2[2] - expected.sqrt() * 2.2).abs() < 1e-10);
            assert_eq!(frame(&mut state, interval, true).2[1..], [90., 15.]);
            assert_eq!(frame(&mut state, interval + 0.05, false).2[1..], [90., 15.]);
        }
    }
    #[test]
    fn interlude_uses_soft_spring_without_adding_a_fake_group() {
        let mut state = timeline(&[[0., 0.5, 0., 0.], [0.8, 1., 0., 0.8], [7., 8., 0., 7.]]);
        frame(&mut state, 0., false);
        assert!(frame(&mut state, 0.8, false).2[1] > 90.);
        assert_eq!(frame(&mut state, 1.1, false).2[1..], [90., 15.]);
        assert_eq!(state.groups.len(), 3);
    }
    #[test]
    fn scroll_trajectory_has_gentle_endpoints_and_no_rest_to_rest_overshoot() {
        for (start, target) in [(0., 64.), (400., 0.), (0., 4000.)] {
            let sample =
                |time, kind| baka_lyric_scroll_motion(time, start, target, 0., 0., 170., kind);
            let duration = sample(0., 3);
            assert!((0.36..=0.64).contains(&duration));
            assert_eq!(
                (sample(0., 0), sample(0., 1), sample(0., 2)),
                (start, 0., 0.)
            );
            let mut previous = start;
            for frame in 1..=120 {
                let position = sample(duration * f64::from(frame) / 120., 0);
                assert!(
                    position >= start.min(target) - 1e-8 && position <= start.max(target) + 1e-8
                );
                assert!((position - previous) * (target - start) >= -1e-8);
                previous = position;
            }
            assert_eq!(
                (
                    sample(duration, 0),
                    sample(duration, 1),
                    sample(duration, 2)
                ),
                (target, 0., 0.)
            );
            assert!(sample(0.001, 2).abs() < sample(0.05, 2).abs());
        }
    }
    #[test]
    fn scroll_retarget_preserves_speed_acceleration_and_matches_derivatives() {
        let sample = |time, kind| baka_lyric_scroll_motion(time, 0., 120., 0., 0., 170., kind);
        for time in [0.08, 0.2, 0.35] {
            let (start, velocity, acceleration) =
                (sample(time, 0), sample(time, 1), sample(time, 2));
            for target in [124., 240., -60.] {
                let next = |time, kind| {
                    baka_lyric_scroll_motion(
                        time,
                        start,
                        target,
                        velocity,
                        acceleration,
                        170.,
                        kind,
                    )
                };
                assert_eq!(next(0., 0), start);
                assert_eq!(next(0., 1), velocity);
                assert_eq!(next(0., 2), acceleration);
                let t = next(0., 3) / 2.;
                let h = 1e-6;
                assert!(((next(t + h, 0) - next(t - h, 0)) / (2. * h) - next(t, 1)).abs() < 1e-5);
                assert!(((next(t + h, 1) - next(t - h, 1)) / (2. * h) - next(t, 2)).abs() < 1e-4);
                assert_eq!(next(next(0., 3), 0), target);
            }
        }
        assert!(
            baka_lyric_scroll_motion(0., 0., 240., 0., 0., 170., 3)
                > baka_lyric_scroll_motion(0., 0., 40., 0., 0., 170., 3)
        );
        assert!(
            baka_lyric_scroll_motion(0., 0., 64., 0., 0., 220., 3)
                < baka_lyric_scroll_motion(0., 0., 64., 0., 0., 90., 3)
        );
        assert_eq!(
            baka_lyric_scroll_motion(f64::NAN, 0., 40., 0., 0., 170., 0),
            40.
        );
    }
    #[test]
    fn springs_match_pc_soft_and_underdamped_branches() {
        for (stiffness, damping) in [
            (90., 15.),
            (170., 170.0_f64.sqrt() * 2.2),
            (220., 220.0_f64.sqrt() * 2.2),
        ] {
            assert_eq!(
                baka_lyric_follow_spring(0., 10., 200., 30., stiffness, damping, 0),
                10.
            );
            assert!(
                (baka_lyric_follow_spring(0., 10., 200., 30., stiffness, damping, 1) - 30.).abs()
                    < 1e-10
            );
            assert!(
                (baka_lyric_follow_spring(3., 10., 200., 30., stiffness, damping, 0) - 200.).abs()
                    < 1e-6
            );
            let time = 0.1;
            let step = 1e-6;
            let derivative =
                (baka_lyric_follow_spring(time + step, 10., 200., 30., stiffness, damping, 0)
                    - baka_lyric_follow_spring(time - step, 10., 200., 30., stiffness, damping, 0))
                    / (2. * step);
            assert!(
                (derivative
                    - baka_lyric_follow_spring(time, 10., 200., 30., stiffness, damping, 1))
                .abs()
                    < 1e-5
            );
        }
        assert_eq!(baka_lyric_background_motion(-80., 0), 0.8);
        assert_eq!(baka_lyric_background_motion(0., 0), 1.);
    }
    #[test]
    fn line_scales_use_independent_pc_springs_and_pause_targets() {
        for (background, target, mass, stiffness, damping) in
            [(false, 0.97, 2., 100., 25.), (true, 0.75, 1., 50., 20.)]
        {
            assert_eq!(
                baka_lyric_line_scale(0., 1., 0., false, true, background, 2),
                target
            );
            assert_eq!(
                baka_lyric_line_scale(0., 1., 0., true, true, background, 2),
                1.
            );
            assert_eq!(
                baka_lyric_line_scale(0., 1., 0., false, false, background, 2),
                1.
            );
            assert_eq!(
                baka_lyric_line_scale(0., 1., -0.2, false, true, background, 0),
                1.
            );
            assert!(
                (baka_lyric_line_scale(0., 1., -0.2, false, true, background, 1) + 0.2).abs()
                    < 1e-10
            );
            for time in [0.08, 0.2, 0.4, 1.] {
                assert_eq!(
                    baka_lyric_line_scale(time, 1., -0.2, false, true, background, 0),
                    spring(time, 1., target, -0.2, stiffness, damping, mass, 0)
                );
            }
            assert!(
                (baka_lyric_line_scale(5., 1., 0., false, true, background, 0) - target).abs()
                    < 1e-6
            );
            assert_eq!(
                baka_lyric_line_scale(f64::NAN, 1., 0., false, true, background, 0),
                target
            );
        }
    }
    #[test]
    fn large_duplicate_plain_timelines_have_bounded_grouping_and_safe_limits() {
        let rows = vec![[0., -1., 0., 0.]; 20_000];
        let mut mapping = vec![0; rows.len() * 2];
        let state = Follow::new(&rows, &mut mapping);
        assert_eq!(state.groups.len(), rows.len());
        assert!(state.groups.iter().all(|group| group.end == 3.));
        unsafe {
            assert!(
                baka_lyric_follow_new(rows.as_ptr().cast(), 20_001, mapping.as_mut_ptr()).is_null()
            );
            let invalid = [f64::NAN, 1., 0., 0.];
            assert!(baka_lyric_follow_new(invalid.as_ptr(), 1, mapping.as_mut_ptr()).is_null());
        }
    }
    #[test]
    fn ffi_rejects_invalid_counts_and_releases_owned_state() {
        unsafe {
            assert!(baka_lyric_follow_new(std::ptr::null(), 1, std::ptr::null_mut()).is_null());
            let rows = [0., 1., 0., 0.];
            let mut mapping = [0; 2];
            let handle = baka_lyric_follow_new(rows.as_ptr(), 1, mapping.as_mut_ptr());
            assert!(!handle.is_null());
            let mut flags = [0];
            let mut output = [0.; 3];
            assert_eq!(
                baka_lyric_follow_frame(
                    handle,
                    0.,
                    false,
                    flags.as_mut_ptr(),
                    2,
                    output.as_mut_ptr()
                ),
                -1
            );
            assert_eq!(
                baka_lyric_follow_frame(
                    handle,
                    f64::NAN,
                    false,
                    flags.as_mut_ptr(),
                    1,
                    output.as_mut_ptr()
                ),
                -1
            );
            assert_eq!(
                baka_lyric_follow_frame(
                    handle,
                    0.,
                    false,
                    flags.as_mut_ptr(),
                    1,
                    output.as_mut_ptr()
                ),
                0
            );
            baka_lyric_follow_free(handle);
            baka_lyric_follow_free(std::ptr::null_mut());
        }
    }
}
