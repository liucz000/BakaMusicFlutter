//! The shared main/desktop lyric state machine. Flutter sends document/options,
//! media samples, monotonic frame times and gestures, never per-row animations.
use super::*;

struct Role {
    spec: Value,
    height: f64,
    kind: usize, // original=0, romanization=1, translation=2
    timed: bool,
    scene: Option<Arc<Mutex<Scene>>>,
}
#[derive(Clone, Copy, Default)]
struct Motion {
    from: f64,
    to: f64,
    velocity: f64,
    since: f64,
    delay: f64,
}
impl Motion {
    fn at(&self, now: f64) -> (f64, f64) {
        let t = ((now - self.since) / 1000. - self.delay).max(0.);
        (
            crate::baka_lyric_spring(t, self.from, self.to, self.velocity, 0),
            crate::baka_lyric_spring(t, self.from, self.to, self.velocity, 1),
        )
    }
    fn snap(value: f64, now: f64) -> Self {
        Self {
            from: value,
            to: value,
            since: now,
            ..Self::default()
        }
    }
}
struct Row {
    start: f64,
    end: f64,
    bg: bool,
    top: f64,
    height: f64,
    roles: Vec<Role>,
    active: bool,
    released: Option<f64>,
    frozen: f64,
    motion: Motion,
    painted_y: f64,
}
pub(super) struct Document {
    rows: Vec<Row>,
    timeline: Vec<f64>,
    flags: Vec<u8>,
    width: f64,
    height: f64,
    ratio: f64,
    total: f64,
    stack_height: f64,
    desktop: bool,
    reduce: bool,
    word_by_word: bool,
    fade: f64,
    current: u32,
    normal: u32,
    secondary: u32,
    unsung: u32,
    anchor: i32,
    selected: i32,
    manual_until: f64,
    dragging: bool,
    scroll: f64,
    last_position: Option<f64>,
}

fn color(v: &Value, key: &str, default: u32) -> u32 {
    v[key].as_u64().map_or(default, |v| v as u32)
}
fn alpha(color: u32, amount: f64) -> u32 {
    (color & 0xffffff) | (((color >> 24) as f64 * amount).round().clamp(0., 255.) as u32) << 24
}
fn mix(a: u32, b: u32, t: f64) -> u32 {
    let mut result = 0;
    for shift in [0, 8, 16, 24] {
        let x = ((a >> shift) & 255) as f64;
        let y = ((b >> shift) & 255) as f64;
        result |= ((x + (y - x) * t).round().clamp(0., 255.) as u32) << shift;
    }
    result
}

impl Document {
    fn new(v: &Value) -> Option<Self> {
        let lines = v["lines"].as_array()?;
        if lines.len() > 5000 {
            return None;
        }
        let width = number(v, "width", 400.).clamp(1., 8192.);
        let height = number(v, "height", 600.).clamp(1., 8192.);
        let ratio = number(v, "ratio", 1.).clamp(0.5, 5.);
        if (width * ratio).ceil() * (height * ratio).ceil() > 16. * 1024. * 1024. {
            return None;
        }
        let desktop = v["desktop"] == true;
        let size = number(v, "size", 28.).clamp(8., 128.);
        let inset = if desktop { 16. } else { 8. };
        let margin = if desktop { 4. } else { 16. };
        let mut rows = Vec::with_capacity(lines.len());
        let mut timeline = Vec::with_capacity(lines.len() * 3);
        let mut total = 0.;
        for (i, line) in lines.iter().enumerate() {
            let start = number(line, "start", 0.);
            let next = lines[i + 1..]
                .iter()
                .map(|l| number(l, "start", start))
                .find(|&time| time > start)
                .unwrap_or(start + 3_000_000.);
            let end = start + number(line, "duration", next - start).max(1.);
            let bg = line["bg"] == true;
            let row_size = size
                * if bg {
                    if desktop { 0.78 } else { 22. / 28. }
                } else {
                    1.
                };
            let align = if desktop {
                "center"
            } else {
                v["align"]
                    .as_str()
                    .filter(|s| *s != "auto")
                    .unwrap_or(if line["duet"] == true {
                        "right"
                    } else {
                        "left"
                    })
            };
            let mut roles = Vec::new();
            let mut height = 2. * margin;
            for (kind, key, words_key, scale) in [
                (1, "romanization", "romanizationWords", 0.7),
                (0, "text", "words", 1.),
                (2, "translation", "noWords", 0.8),
            ] {
                if kind == 1 && v["romanization"] != true || kind == 2 && v["translation"] != true {
                    continue;
                }
                let text = line[key].as_str().unwrap_or("");
                if text.is_empty() && kind != 0 {
                    continue;
                }
                let words = line[words_key].as_array().cloned().unwrap_or_default();
                let timed = !words.is_empty();
                let mut spec = json!({"text":text,"words":words,"width":(width-2.*inset).max(1.),
                    "size":row_size*scale,"ratio":ratio,"align":align,"family":"sans-serif",
                    "height":if kind == 0 {if desktop {1.3} else {1.4}} else {if desktop {1.4} else {1.35}},
                    "weight":if kind == 0 {if desktop {700} else {600}} else {400},"measureOnly":true});
                let measured = Scene::new(&spec)?;
                let h = measured.logical_height as f64;
                spec["measureOnly"] = json!(false);
                if kind == 2 && !desktop {
                    height += 2.;
                }
                height += h;
                roles.push(Role {
                    spec,
                    height: h,
                    kind,
                    timed,
                    scene: None,
                });
            }
            timeline.extend_from_slice(&[start, end, if bg { 1. } else { 0. }]);
            rows.push(Row {
                start,
                end,
                bg,
                top: total,
                height,
                roles,
                active: false,
                released: None,
                frozen: 0.,
                motion: Motion::default(),
                painted_y: f64::NEG_INFINITY,
            });
            total += height;
        }
        // Reserve the largest concurrently active vocal stack for the document.
        // Every overlap maximum begins at a start event, including staggered BG.
        let mut events: Vec<_> = rows
            .iter()
            .flat_map(|r| [(r.start, r.height), (r.end, -r.height)])
            .collect();
        events.sort_by(|a, b| a.0.total_cmp(&b.0).then(a.1.total_cmp(&b.1)));
        let mut stack: f64 = 0.;
        let mut maximum: f64 = 0.;
        for (_, delta) in events {
            stack += delta;
            maximum = maximum.max(stack);
        }
        maximum = rows.iter().map(|r| r.height).fold(maximum, f64::max);
        Some(Self {
            flags: vec![0; rows.len()],
            rows,
            timeline,
            width,
            height,
            ratio,
            total,
            stack_height: maximum + 24.,
            desktop,
            reduce: v["reduceMotion"] == true,
            word_by_word: v["wordByWord"] != false,
            fade: number(v, "fade", 0.).clamp(0., 128.),
            current: color(v, "current", 0xffffffff),
            normal: color(v, "normal", 0x88ffffff),
            secondary: color(v, "secondary", 0x99ffffff),
            unsung: color(v, "unsung", 0xffffffff),
            anchor: -1,
            selected: -1,
            manual_until: 0.,
            dragging: false,
            scroll: 0.,
            last_position: None,
        })
    }
    fn advance(
        &mut self,
        root: &mut Scene,
        position: f64,
        now: f64,
        event: i32,
        value: f64,
    ) -> ([f64; 8], bool) {
        let top_padding = self
            .rows
            .first()
            .map_or(0., |r| (self.height * 7. / 16. - r.height / 2.).max(0.));
        let bottom = self
            .rows
            .last()
            .map_or(0., |r| (self.height * 9. / 16. - r.height / 2.).max(0.));
        let limit = (self.total + top_padding + bottom - self.height).max(0.);
        match event {
            1 if !self.desktop => {
                // drag delta, positive finger motion moves content down
                self.scroll = (self.scroll - value).clamp(0., limit);
                self.manual_until = now + 5000.;
                self.selected = -1;
                for row in &mut self.rows {
                    row.motion = Motion::snap(self.scroll, now);
                }
            }
            2 if !self.desktop => {
                self.selected = self
                    .rows
                    .iter()
                    .position(|r| value >= r.painted_y && value < r.painted_y + r.height)
                    .map_or(-1, |i| i as i32);
                self.manual_until = now + 5000.;
            }
            3 => {
                self.manual_until = 0.;
                self.selected = -1;
                self.dragging = false;
                self.anchor = -2;
            }
            4 if !self.desktop => {
                self.dragging = true;
                self.manual_until = now + 5000.;
            }
            5 => {
                self.dragging = false;
                self.manual_until = now + 5000.;
            }
            _ => {}
        }
        let was_manual = self.manual_until > 0.;
        if !self.dragging && self.manual_until <= now {
            self.manual_until = 0.;
            self.selected = -1;
        }
        let manual = self.manual_until > 0.;
        let anchor = if self.rows.is_empty() {
            -1
        } else {
            unsafe {
                crate::baka_lyric_timeline(
                    self.timeline.as_ptr(),
                    self.rows.len(),
                    position,
                    self.flags.as_mut_ptr(),
                )
            }
        };
        let seek = self
            .last_position
            .is_some_and(|last| (position - last).abs() > 2_000_000.);
        let snap = self.last_position.is_none() || self.reduce || seek;
        if !manual && (self.anchor != anchor || snap || was_manual) && !self.desktop {
            let target = if anchor >= 0 {
                let row = &self.rows[anchor as usize];
                (top_padding + row.top + row.height / 2. - self.height * 7. / 16.).clamp(0., limit)
            } else {
                0.
            };
            for (i, row) in self.rows.iter_mut().enumerate() {
                let (from, velocity) = row.motion.at(now);
                row.motion = if snap {
                    Motion::snap(target, now)
                } else {
                    Motion {
                        from,
                        to: target,
                        velocity,
                        since: now,
                        delay: crate::baka_lyric_motion((i as i32 - anchor).max(0) as f64, 1., 3),
                    }
                };
            }
        }
        self.anchor = anchor;
        self.last_position = Some(position);
        let any_active = self.flags.iter().any(|&f| f != 0);
        let mut layers = Vec::new();
        let mut stack_y = 12.;
        let mut needs_frame = false;
        for (i, row) in self.rows.iter_mut().enumerate() {
            let hot = self.flags[i] != 0;
            if hot {
                row.released = None;
            } else if row.active && !seek {
                row.released = Some(now);
                row.frozen = position;
            } else if seek {
                row.released = None;
            }
            row.active = hot;
            let activity = if hot {
                1.
            } else if self.reduce {
                0.
            } else {
                row.released
                    .map_or(0., |start| crate::baka_lyric_motion(now - start, 1000., 2))
            };
            let (offset, velocity) = row.motion.at(now);
            if !manual && !self.desktop {
                needs_frame |= (offset - row.motion.to).abs() > 0.05 || velocity.abs() > 0.05;
                if i == anchor.max(0) as usize {
                    self.scroll = offset;
                }
            }
            let y = if self.desktop {
                stack_y
            } else {
                top_padding + row.top - if manual { self.scroll } else { offset }
            };
            let visible = if self.desktop {
                hot || !any_active && i as i32 == anchor
            } else {
                y + row.height > -32. && y < self.height + 32.
            };
            row.painted_y = if visible { y } else { f64::NEG_INFINITY };
            if !visible {
                for role in &mut row.roles {
                    role.scene = None;
                }
                continue;
            }
            if self.desktop {
                stack_y += row.height;
            }
            needs_frame |= activity > 0. && !hot;
            let mut role_y = y + if self.desktop { 4. } else { 16. };
            for role in &mut row.roles {
                if role.kind == 2 && !self.desktop {
                    role_y += 2.;
                }
                if role.scene.is_none() {
                    role.scene = Scene::new(&role.spec).map(|s| Arc::new(Mutex::new(s)));
                }
                let Some(source) = &role.scene else { continue };
                let (padding, source_height) = {
                    let s = source.lock().unwrap();
                    (s.padding as f64, s.height)
                };
                let (dim, bright) = if self.desktop {
                    (
                        if role.timed && self.word_by_word {
                            self.unsung
                        } else {
                            self.current
                        },
                        self.current,
                    )
                } else if role.kind == 2 {
                    let c = mix(self.secondary, alpha(self.current, 0.618), activity);
                    (c, c)
                } else if role.kind == 1 {
                    (
                        self.secondary,
                        if role.timed {
                            mix(self.secondary, self.current, activity)
                        } else {
                            self.secondary
                        },
                    )
                } else if role.timed {
                    (
                        mix(self.normal, alpha(self.current, 0.38), activity),
                        mix(self.normal, self.current, activity),
                    )
                } else {
                    let c = mix(self.normal, self.current, activity);
                    (c, c)
                };
                let time = if role.timed && dim != bright {
                    if hot || self.desktop {
                        position
                    } else {
                        row.frozen
                    }
                } else {
                    0.
                };
                let amplitude = if self.desktop || self.reduce {
                    0.
                } else {
                    activity
                        * number(&role.spec, "size", 28.)
                        * if row.bg { 0.1 } else { 0.05 }
                        * self.ratio
                };
                let x = if self.desktop { 16. } else { 8. };
                if role_y + source_height as f64 / self.ratio > 0. && role_y < self.height {
                    layers.push(ViewportLayer {
                        scene: source.clone(),
                        values: [
                            (i * 3 + role.kind + 1) as f64,
                            1.,
                            0.,
                            0.,
                            1.,
                            (x - padding) * self.ratio,
                            (role_y - padding) * self.ratio,
                            0.,
                            0.,
                            self.width * self.ratio,
                            self.height * self.ratio,
                            time,
                            dim as f64,
                            bright as f64,
                            amplitude,
                            if self.desktop { 0. } else { activity },
                        ],
                    });
                }
                role_y += role.height;
            }
        }
        let changed = root.viewport.as_ref().is_none_or(|old| {
            old.len() != layers.len()
                || old
                    .iter()
                    .zip(&layers)
                    .any(|(a, b)| a.values != b.values || !Arc::ptr_eq(&a.scene, &b.scene))
        });
        if changed {
            root.viewport = Some(layers);
            root.viewport_dirty = true;
        }
        root.fade_pixels = self.fade * self.ratio;
        let selected_time = if self.selected >= 0 {
            self.rows[self.selected as usize].start
        } else {
            0.
        };
        (
            [
                anchor as f64,
                self.selected as f64,
                if manual { 1. } else { 0. },
                selected_time,
                if needs_frame || manual { 1. } else { 0. },
                self.stack_height,
                self.scroll,
                self.total,
            ],
            changed,
        )
    }
}

/// Transactional document/options/layout replacement; the external surface ID stays fixed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_lyric_document_set(id: u64, input: *const c_char) -> i32 {
    if input.is_null() {
        return -1;
    }
    let Ok(raw) = unsafe { CStr::from_ptr(input) }.to_str() else {
        return -1;
    };
    if raw.len() > 8 * 1024 * 1024 {
        return -1;
    }
    let Ok(value) = serde_json::from_str::<Value>(raw) else {
        return -1;
    };
    let Some(doc) = Document::new(&value) else {
        return -1;
    };
    let Some(target) = scene(id) else { return -1 };
    let Ok(mut target) = target.lock() else {
        return -1;
    };
    if target.viewport.is_none() {
        return -1;
    }
    target.width = (doc.width * doc.ratio).ceil() as usize;
    target.height = (doc.height * doc.ratio).ceil() as usize;
    let length = target.width * target.height * 4;
    target.pixels.resize(length, 0);
    target.document = Some(doc);
    target.viewport_dirty = true;
    0
}
/// out[8]: anchor,selection,manual,selection_us,needs_frame,stack_height,scroll,total_height.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_lyric_document_frame(
    id: u64,
    position: f64,
    now: f64,
    event: i32,
    value: f64,
    out: *mut f64,
) -> i32 {
    if out.is_null() || !position.is_finite() || !now.is_finite() || !value.is_finite() {
        return -1;
    }
    let Some(target) = scene(id) else { return -1 };
    let Ok(mut target) = target.lock() else {
        return -1;
    };
    let Some(mut doc) = target.document.take() else {
        return -1;
    };
    let (status, changed) = doc.advance(&mut target, position, now, event, value);
    target.document = Some(doc);
    unsafe {
        std::ptr::copy_nonoverlapping(status.as_ptr(), out, 8);
    }
    if changed { 1 } else { 0 }
}
