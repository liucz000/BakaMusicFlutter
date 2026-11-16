use super::*;
use std::hint::black_box;
use std::time::Instant;

fn timeline(rows: &[[f64; 4]]) -> Follow {
    Follow::new(rows, &mut vec![0; rows.len() * 2])
}

fn compare(rows: &[[f64; 4]], samples: &[(f64, bool)]) {
    let mut actual = timeline(rows);
    let mut reference = timeline(rows);
    let mut actual_flags = vec![0; rows.len()];
    let mut reference_flags = vec![0; rows.len()];
    for &(time, seek) in samples {
        // The ABI accepts a different output buffer on every invocation.
        actual_flags.fill(0xff);
        reference_flags.fill(0xff);
        let mut actual_output = [f64::NAN; 3];
        let mut reference_output = [f64::NAN; 3];
        assert_eq!(
            actual.frame(time, seek, &mut actual_flags, &mut actual_output),
            reference.reference_frame(time, seek, &mut reference_flags, &mut reference_output),
            "anchor at {time}, seek={seek}"
        );
        assert_eq!(
            actual_flags, reference_flags,
            "flags at {time}, seek={seek}"
        );
        assert_eq!(
            actual_output, reference_output,
            "spring at {time}, seek={seek}"
        );
        assert_eq!(actual.current_line(), reference.reference_current_line());
        let interval = |state: &Follow| state.interval.map(|v| (v.next, v.start, v.end));
        assert_eq!(
            interval(&actual),
            interval(&reference),
            "interlude at {time}"
        );
    }
}

#[test]
fn cached_frames_match_original_at_boundaries_gaps_overlaps_and_seeks() {
    let fixtures = [
        vec![[5., 6., 0., 5.], [15., 16., 0., 15.]],
        vec![[0., 0.5, 0., 0.], [0.2, 1., 0., 0.2], [0.8, 1.2, 0., 0.8]],
        vec![
            [0., -1., 0., 0.2],
            [0., 0.4, 1., 0.1],
            [0.4, 0.8, 1., 0.4],
            [1., 2., 0., 1.],
        ],
        // Preserve document order, duplicate timestamps, signed zero, and empty intervals.
        vec![
            [3., 5., 0., 3.],
            [1., 7., 0., 1.],
            [1., 2., 0., 1.],
            [-0., 0., 0., 0.],
        ],
        vec![[0., 0., 0., 0.], [0., -1., 0., 0.]],
    ];
    for rows in fixtures {
        let mut samples = vec![(-1., false), (0., false), (0., false)];
        for frame in 0..2400 {
            samples.push((f64::from(frame) / 120., frame % 317 == 0));
        }
        for row in &rows {
            for boundary in [row[0], row[1], row[0] - 0.27] {
                for delta in [-1e-9, 0., 1e-9] {
                    samples.push((boundary + delta, true));
                    samples.push((boundary + delta, false));
                }
            }
        }
        samples.extend([(25., false), (25., false), (0., false), (0.1, false)]);
        compare(&rows, &samples);
    }
}

#[test]
fn steady_frames_skip_group_scans_but_boundary_and_seek_refresh() {
    let mut state = timeline(&[[1., 3., 0., 1.], [10., 11., 0., 10.]]);
    let mut flags = [0xff; 2];
    let mut output = [0.; 3];
    for frame in 0..120 {
        state.frame(f64::from(frame) / 120., false, &mut flags, &mut output);
        assert_eq!(flags, [0, 0]);
    }
    assert_eq!(state.group_refreshes, 1);
    state.frame(1., false, &mut flags, &mut output);
    assert_eq!(state.group_refreshes, 2);
    assert_eq!(flags, [3, 0]);
    for frame in 120..240 {
        state.frame(f64::from(frame) / 120., false, &mut flags, &mut output);
    }
    assert_eq!(state.group_refreshes, 2);
    state.frame(2., true, &mut flags, &mut output);
    assert_eq!(state.group_refreshes, 3);
    state.frame(1.9, false, &mut flags, &mut output);
    assert_eq!(state.group_refreshes, 4);
    state.frame(3.2, false, &mut flags, &mut output);
    assert_eq!(state.group_refreshes, 5);
    assert_eq!(flags, [0, 0]);
}

#[test]
fn randomized_documents_match_original_during_playback_and_discontinuous_samples() {
    let mut seed = 42_u64;
    let mut random = || {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
        (seed >> 32) as u32
    };
    for _ in 0..64 {
        let rows = (0..120)
            .map(|index| {
                let start = f64::from(random() % 400) / 10. - 5.;
                let end = start + f64::from(random() % 100) / 10. - 1.;
                let background = index != 0 && random() % 4 == 0;
                [start, end, f64::from(background), start - 0.1]
            })
            .collect::<Vec<_>>();
        let mut time = -6.;
        let samples = (0..500)
            .map(|_| {
                let mode = random() % 20;
                time = match mode {
                    0 => f64::from(random() % 500) / 10. - 6.,
                    1 => time + 2.,
                    2 => time - 0.02,
                    3 => time,
                    _ => time + 1. / 120.,
                };
                (time, mode == 4)
            })
            .collect::<Vec<_>>();
        compare(&rows, &samples);
    }
}

#[test]
#[ignore = "manual host CPU benchmark; timings are not device FPS assertions"]
fn follow_frame_benchmark() {
    for count in [200, 2_000, 20_000] {
        let rows = (0..count)
            .map(|index| {
                let start = index as f64 * 0.8;
                [start, start + 1., 0., start]
            })
            .collect::<Vec<_>>();
        for rate in [60, 120] {
            let samples = (0..rate * 10)
                .map(|frame| (frame as f64 / rate as f64, false))
                .collect::<Vec<_>>();
            compare(&rows, &samples);
            let run = |original: bool| {
                let mut state = timeline(&rows);
                let mut flags = vec![0; count];
                let mut output = [0.; 3];
                let started = Instant::now();
                for &(time, seeking) in &samples {
                    let (anchor, current) = if original {
                        let anchor = state.reference_frame(time, seeking, &mut flags, &mut output);
                        (anchor, state.reference_current_line())
                    } else {
                        let anchor = state.frame(time, seeking, &mut flags, &mut output);
                        (anchor, state.current_line())
                    };
                    black_box((anchor, current, &flags, &output));
                }
                started.elapsed().as_nanos()
            };
            for _ in 0..3 {
                run(true);
                run(false);
            }
            let mut original = Vec::new();
            let mut production = Vec::new();
            for sample in 0..7 {
                if sample % 2 == 0 {
                    original.push(run(true));
                    production.push(run(false));
                } else {
                    production.push(run(false));
                    original.push(run(true));
                }
            }
            original.sort_unstable();
            production.sort_unstable();
            println!(
                "groups={count} rate={rate} frames={} original_us={:.3} production_us={:.3}",
                samples.len(),
                original[3] as f64 / samples.len() as f64 / 1000.,
                production[3] as f64 / samples.len() as f64 / 1000.,
            );
        }
    }
}

// Frozen pre-optimization frame and preview queries for behavioral comparison.
impl Follow {
    fn reference_current_line(&self) -> i32 {
        let Some(time) = self.last_time else {
            return -1;
        };
        let latest = |hot_only: bool| {
            self.groups
                .iter()
                .enumerate()
                .filter(|(index, group)| group.start <= time && (!hot_only || self.hot[*index]))
                .max_by(|(_, a), (_, b)| {
                    a.start
                        .total_cmp(&b.start)
                        .then_with(|| b.main.cmp(&a.main))
                })
                .map(|(_, group)| group.main)
        };
        latest(true)
            .or_else(|| latest(false))
            .or_else(|| self.groups.first().map(|group| group.main))
            .map_or(-1, |main| main as i32)
    }

    fn reference_frame(
        &mut self,
        time: f64,
        seeking: bool,
        flags: &mut [u8],
        output: &mut [f64],
    ) -> i32 {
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
