//! JIZURA-inspired deterministic lyric PV. Flutter owns text shaping/painting;
//! this module owns scene selection, vocal overlap, timings and numerical motion.
//! Input/output lyric times are microseconds. Audio observations are borrowed
//! from the native analyzer; there is no decoder, network or JS execution here.
use crate::realtime_pv_camera as camera;
use crate::realtime_pv_glyph as glyph;
use crate::realtime_pv_graphics as graphics;
use crate::realtime_pv_motion as motion;
use crate::realtime_pv_recipes as recipes;
use crate::realtime_pv_timing as timing;
use serde::Serialize;
use serde_json::Value;
#[cfg(test)]
use serde_json::json;
use std::ffi::{CStr, CString, c_char};
use unicode_segmentation::UnicodeSegmentation;

const SLOTS: usize = 4;
const HEADER: usize = 69;

#[derive(Serialize)]
struct Cut {
    line: usize,
    start: f64,
    end: f64,
    scene_end: Option<f64>,
    layout: u32,
    palette: u32,
    background: bool,
    duet: bool,
    glyphs: Vec<[f64; 4]>,
    shapes: Vec<[i32; 3]>,
    timing_characters: usize,
    previous: Option<usize>,
    entrance: usize,
    graphics: bool,
    hold: usize,
    exit: usize,
    morph: bool,
    camera: usize,
    seed: u32,
    #[serde(skip)]
    geometry: glyph::Geometry,
}

impl Cut {
    fn durations(&self) -> [f64; 2] {
        timing::durations(
            motion::ENTRANCES[self.entrance],
            recipes::EXITS[self.exit],
            (self.end - self.start) / 1_000_000.,
            self.timing_characters,
        )
        .map(|seconds| seconds * 1_000_000.)
    }
}

#[derive(Serialize)]
struct Plan {
    palettes: &'static [[u32; 3]; 4],
    glyph_width: usize,
    graphics_format: usize,
    graphics_offset: usize,
    graphics_size: usize,
    cuts: Vec<Cut>,
    stride: usize,
    motion_offset: usize,
    unsynced: bool,
    #[serde(skip)]
    prefix_end: Vec<f64>,
    #[serde(skip)]
    foreground_prefix: Vec<usize>,
}

fn hash(text: &str, seed: u32) -> u32 {
    text.bytes().fold(seed ^ 2166136261, |h, c| {
        (h ^ u32::from(c)).wrapping_mul(16777619)
    })
}

fn number(v: &Value, key: &str) -> f64 {
    v[key].as_f64().filter(|v| v.is_finite()).unwrap_or(0.)
}

// Preserve the broad repertoire; only limit visually intense combinations.
// One eligible foreground in each eight gets at most one intense channel,
// with >=4 seconds between accents. BG voices never add a second accent.
fn limit_intense(c: &mut Cut, ordinal: usize, seed: u32, last: &mut f64) {
    let allowed = !c.background
        && ordinal % 8 == seed as usize % 8
        && c.start - *last >= 4_000_000.
        && c.end - c.start >= 700_000.;
    let channel = if allowed { (c.seed / 17) % 4 } else { 4 };
    let strong_enter = [4, 9, 23, 26, 28, 29, 30, 33].contains(&c.entrance);
    let strong_hold = [1, 5].contains(&c.hold);
    let strong_exit = c.exit == 7;
    let strong_camera = [2, 6, 12].contains(&c.camera);
    if strong_enter && channel != 0 {
        let regular = [
            0, 1, 2, 3, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 24, 25, 27,
            31, 32,
        ];
        c.entrance = regular[(c.seed as usize / 31) % regular.len()];
    }
    if strong_hold && channel != 1 {
        c.hold = [0, 2, 3, 4][(c.seed as usize / 137) % 4];
    }
    if strong_exit && channel != 2 {
        c.exit = (c.seed as usize / 977) % 7;
    }
    if strong_camera && channel != 3 {
        c.camera = [0, 1, 3, 4, 5, 7, 8, 9, 10, 11][(c.seed as usize / 2971) % 10];
    }
    if allowed
        && ((channel == 0 && strong_enter)
            || (channel == 1 && strong_hold)
            || (channel == 2 && strong_exit)
            || (channel == 3 && strong_camera))
    {
        *last = c.start;
    }
}

impl Plan {
    fn new(input: &Value) -> Option<Self> {
        let lines = input["lines"].as_array()?;
        if lines.len() > 20_000 {
            return None;
        }
        let unsynced = lines.len() > 1
            && lines.iter().all(|v| {
                number(v, "start") == 0.
                    && number(v, "duration") <= 0.
                    && v["words"].as_array().is_none_or(|w| w.is_empty())
            });
        let seed = hash(input["seed"].as_str().unwrap_or(""), 0);
        let total = number(input, "duration");
        let mut order: Vec<_> = lines.iter().enumerate().collect();
        order.sort_by(|a, b| number(a.1, "start").total_cmp(&number(b.1, "start")));
        // Build strict next-foreground boundaries once, including blank rows
        // which terminate a phrase. Equal-time duet/BG rows are not boundaries.
        let mut next_times = vec![None; order.len()];
        let mut next_start = None;
        let mut end = order.len();
        while end > 0 {
            let time = number(order[end - 1].1, "start");
            let mut begin = end - 1;
            while begin > 0 && number(order[begin - 1].1, "start") == time {
                begin -= 1;
            }
            next_times[begin..end].fill(next_start);
            if order[begin..end].iter().any(|(_, v)| v["bg"] != true) {
                next_start = Some(time);
            }
            end = begin;
        }
        let mut cuts = Vec::new();
        for (index, &(line, value)) in order.iter().enumerate() {
            if unsynced {
                break;
            }
            let text = value["text"].as_str().unwrap_or("");
            if text.trim().is_empty() {
                continue;
            }
            let start = number(value, "start");
            let background = value["bg"] == true;
            let duet = value["duet"] == true;
            let next = next_times[index];
            let glyphs: Vec<[f64; 4]> = crate::lyric_render::glyph_plan(value)
                .into_iter()
                .flat_map(crate::lyric_render::GlyphWord::finite_glyphs)
                .collect();
            let word_end = glyphs.iter().map(|g| g[2] + g[3]).fold(start, f64::max);
            let explicit = number(value, "duration");
            let end = if explicit > 0. {
                start + explicit
            } else if word_end > start {
                word_end
            } else {
                next.unwrap_or(if total > start {
                    total
                } else {
                    start + 4_000_000.
                })
            };
            // Line-only lyrics do not linger throughout a long instrumental.
            // Timed words/explicit durations retain their true vocal overlaps.
            let end = if explicit <= 0. && glyphs.is_empty() {
                end.min(start + 8_000_000.)
            } else {
                end
            };
            let look = hash(text.trim(), seed);
            let graphemes: Vec<_> = text.graphemes(true).collect();
            // Bound animated slices, not the lyric text. Long lines still shape
            // and paint as a complete phrase, with their original word timing.
            let mut utf16 = 0;
            let shapes = if graphemes.len() <= 256 {
                graphemes
                    .iter()
                    .filter_map(|g| {
                        let begin = utf16;
                        utf16 += g.encode_utf16().count() as i32;
                        if matches!(*g, "\n" | "\r\n") {
                            None
                        } else {
                            Some([begin, utf16, -1])
                        }
                    })
                    .collect()
            } else {
                Vec::new()
            };
            cuts.push(Cut {
                line,
                start,
                end: end.max(start + 1.),
                scene_end: None,
                layout: look % 6,
                palette: (look / 7) % 4,
                background,
                duet,
                glyphs,
                shapes,
                timing_characters: timing::character_count(text),
                previous: None,
                entrance: (look as usize / 31) % motion::ENTRANCES.len(),
                graphics: false,
                hold: (look as usize / 137) % recipes::HOLDS.len(),
                exit: (look as usize / 977) % recipes::EXITS.len(),
                morph: false,
                camera: (look as usize / 2971) % camera::CAMERAS.len(),
                seed: look,
                geometry: glyph::Geometry::default(),
            });
        }
        // Match repeated characters greedily to unused old graphemes, exactly
        // as 09_render.drawMorph. UTF-16 ranges never split a grapheme cluster.
        let mut previous: Option<usize> = None;
        for i in 0..cuts.len() {
            if cuts[i].background {
                continue;
            }
            if let Some(old) = previous {
                let a: Vec<_> = lines[cuts[old].line]["text"]
                    .as_str()
                    .unwrap_or("")
                    .graphemes(true)
                    .filter(|g| !matches!(*g, "\n" | "\r\n"))
                    .collect();
                let b: Vec<_> = lines[cuts[i].line]["text"]
                    .as_str()
                    .unwrap_or("")
                    .graphemes(true)
                    .filter(|g| !matches!(*g, "\n" | "\r\n"))
                    .collect();
                if !cuts[old].shapes.is_empty() && cuts[old].end <= cuts[i].start {
                    let mut used = vec![false; a.len()];
                    for (shape, ch) in cuts[i].shapes.iter_mut().zip(b) {
                        if let Some(q) = a
                            .iter()
                            .enumerate()
                            .position(|(q, old)| !used[q] && *old == ch)
                        {
                            used[q] = true;
                            shape[2] = q as i32;
                        }
                    }
                    cuts[i].previous = Some(old);
                    cuts[i].morph = cuts[i].shapes.iter().filter(|s| s[2] >= 0).count() * 3
                        >= cuts[i].shapes.len().max(1);
                }
            }
            previous = Some(i);
        }
        let mut ordinal = 0;
        let mut last_accent = f64::NEG_INFINITY;
        for c in &mut cuts {
            limit_intense(c, ordinal, seed, &mut last_accent);
            c.graphics = graphics::KEYS.contains(&motion::ENTRANCES[c.entrance]);
            if !c.background {
                ordinal += 1;
            }
        }
        let motion_offset = HEADER + cuts.iter().map(|c| c.glyphs.len()).max().unwrap_or(0);
        let graphics_offset =
            motion_offset + glyph::WIDTH * cuts.iter().map(|c| c.shapes.len()).max().unwrap_or(0);
        let graphics_size = if cuts.iter().any(|c| c.graphics) {
            graphics::SIZE
        } else {
            0
        };
        let stride = graphics_offset + graphics_size;
        let mut next_foreground = None;
        for cut in cuts.iter_mut().rev() {
            if !cut.background {
                cut.scene_end = next_foreground;
                next_foreground = Some(cut.start);
            }
        }
        let mut foreground = usize::MAX;
        let foreground_prefix = cuts
            .iter()
            .enumerate()
            .map(|(index, cut)| {
                if !cut.background {
                    foreground = index;
                }
                foreground
            })
            .collect();
        let mut end = f64::NEG_INFINITY;
        let prefix_end = cuts
            .iter()
            .map(|c| {
                end = end.max(c.end);
                end
            })
            .collect();
        Some(Self {
            palettes: &glyph::PALETTES,
            glyph_width: glyph::WIDTH,
            graphics_format: 1,
            graphics_offset,
            graphics_size,
            cuts,
            stride,
            motion_offset,
            prefix_end,
            foreground_prefix,
            unsynced,
        })
    }

    fn primary_before(&self, upper: usize) -> Option<usize> {
        upper.checked_sub(1).map(|i| {
            let foreground = self.foreground_prefix[i];
            if foreground == usize::MAX {
                i
            } else {
                foreground
            }
        })
    }

    #[cfg(test)]
    fn frame(&self, time: f64, reduced: bool, output: &mut [f64]) -> usize {
        self.frame_with_audio(
            time,
            reduced,
            crate::realtime_pv_audio::Observation::default(),
            output,
        )
    }

    fn frame_with_audio(
        &self,
        time: f64,
        reduced: bool,
        audio: crate::realtime_pv_audio::Observation,
        output: &mut [f64],
    ) -> usize {
        self.frame_impl::<true>(time, reduced, audio, output)
    }

    // The false specialization retains the previous computation order for
    // full-frame equivalence tests and benchmarks, without a runtime switch.
    fn frame_impl<const SKIP_DISCARDED: bool>(
        &self,
        time: f64,
        reduced: bool,
        audio: crate::realtime_pv_audio::Observation,
        output: &mut [f64],
    ) -> usize {
        output.fill(0.);
        for slot in output.chunks_exact_mut(self.stride) {
            slot[0] = -1.;
        }
        if !time.is_finite() {
            return 0;
        }
        let upper = self.cuts.partition_point(|c| c.start <= time);
        let mut active = [usize::MAX; SLOTS];
        let mut count = 0;
        // Vocal duration and visual scene lifetime are different. Retain the
        // latest foreground through word tails, blank rows and instrumentals;
        // only a new foreground replaces it. Seeking uses the same rule.
        let primary = self.primary_before(upper);
        if let Some(index) = primary {
            active[0] = index;
            count = 1;
        }
        // Exits start only once replacement content exists. Never fade the
        // retained lyric to a title/black frame while waiting for the next line.
        let outgoing = primary.and_then(|index| {
            let c = &self.cuts[index];
            if !reduced && !c.morph {
                c.previous.filter(|old| {
                    let duration = self.cuts[*old].durations()[1];
                    duration > 0. && time - c.start < duration
                })
            } else {
                None
            }
        });
        if let Some(old) = outgoing {
            active[count] = old;
            count += 1;
        }
        // Foreground voices take precedence over background vocals.
        for background in [false, true] {
            for i in (0..upper).rev() {
                if self.prefix_end[i] <= time {
                    break;
                }
                let c = &self.cuts[i];
                if c.end > time
                    && c.background == background
                    && count < SLOTS
                    && primary != Some(i)
                    && outgoing != Some(i)
                {
                    active[count] = i;
                    count += 1;
                }
            }
        }
        for (slot, &index) in active[..count].iter().enumerate() {
            let step = motion::random_step(time / 1_000_000.);
            let c = &self.cuts[index];
            let out = &mut output[slot * self.stride..(slot + 1) * self.stride];
            if self.graphics_size > 0 {
                graphics::identity(&mut out[self.graphics_offset..]);
            }
            let retained = primary == Some(index);
            let is_outgoing = outgoing == Some(index);
            // An outgoing foreground inherits its retained scene clock. Using
            // the vocal end here rewinds drift/breathe/wave after an interlude.
            let duration = if retained || is_outgoing {
                c.scene_end.unwrap_or(c.end)
            } else {
                c.end
            } - c.start;
            let duration = duration.max(1.);
            let elapsed = time - c.start;
            // Recipe timings use the actual vocal/line duration, not the
            // retained visual tail. Match 09_render's 10 ms entrance floor.
            let [in_duration, out_duration] = c.durations();
            // Morph owns the incoming glyphs; do not simultaneously fade and
            // translate their whole scene through a second entrance.
            let enter = if c.morph || is_outgoing {
                1.
            } else {
                (elapsed / in_duration.max(10_000.)).clamp(0., 1.)
            };
            let exit = if retained || out_duration <= 0. {
                1.
            } else {
                ((c.end - time) / out_duration).clamp(0., 1.)
            };
            let progress = (elapsed / duration).clamp(0., 1.);
            let ease = 1. - (1. - enter).powi(4);
            let direction = if c.duet { -1. } else { 1. };
            out[0] = index as f64;
            out[1] = if reduced {
                1.
            } else {
                0.2 + 0.8 * enter.min(exit)
            };
            out[2] = if reduced {
                0.
            } else {
                (1. - ease) * 0.12 * direction
            };
            out[3] = if reduced { 0. } else { (1. - ease) * 0.06 };
            out[4] = if reduced {
                1.
            } else {
                0.93 + ease * 0.07 + progress * 0.025 + audio.pulse * 0.018
            };
            out[5] = if reduced {
                0.
            } else if c.layout == 1 {
                -0.065 * direction
            } else {
                0.
            };
            out[6] = progress;
            out[7] = if reduced { 0. } else { (1. - enter) * 0.6 };
            out[8] = if reduced {
                0.
            } else {
                (time / 1_000_000. * 0.4).sin() * 0.02
            };
            out[9] = if reduced {
                0.
            } else {
                (time / 1_000_000. * 0.3).cos() * 0.02
            };
            let shot = if !reduced && audio.available && audio.confidence >= 0.4 && audio.beat >= 0
            {
                (audio.beat / 4) as u32
            } else {
                0
            };
            out[10] = ((c.layout + shot) % 6) as f64;
            out[11] = audio.energy;
            out[12] = if reduced { 0. } else { audio.pulse };
            out[13] = audio.bpm;
            let morph = if reduced || !c.morph || is_outgoing {
                1.
            } else {
                motion::morph(elapsed / 420_000.)
            };
            out[14] = morph;
            out[15] = (1. - morph).powf(1.4);
            out[16] = 1. + morph * 0.12;
            out[17] = 1. + morph * 0.6;
            out[18] = morph * 0.45;
            out[19] = morph * 0.14;
            let local_time = elapsed.min(duration) / 1_000_000.;
            let hold_amt = if reduced || morph < 1. {
                0.
            } else {
                0.55 * enter
            };
            let exit_p = if is_outgoing {
                primary.map_or(0., |p| {
                    ((time - self.cuts[p].start) / out_duration.max(1e-6)).clamp(0., 1.)
                })
            } else {
                0.
            };
            let mut recipe = recipes::Recipe::default();
            if !reduced {
                if !c.morph && !is_outgoing {
                    recipe.entrance(motion::ENTRANCES[c.entrance], enter, c.seed, c.shapes.len());
                }
                if morph >= 1. {
                    recipe.hold(
                        recipes::HOLDS[c.hold],
                        local_time,
                        duration / 1_000_000.,
                        hold_amt,
                        c.seed,
                        step,
                    );
                }
                if is_outgoing {
                    recipe.exit(recipes::EXITS[c.exit], exit_p, step, c.seed);
                }
            }
            out[2] += recipe.dx / 1600.;
            if self.graphics_size > 0 && c.graphics && !reduced && !c.morph && !is_outgoing {
                graphics::frame(
                    motion::ENTRANCES[c.entrance],
                    enter,
                    c.seed,
                    &c.geometry,
                    &mut out[self.graphics_offset..],
                );
            }
            out[20..33].copy_from_slice(&recipe.item);
            out[33..60].copy_from_slice(&recipe.bands);
            out[60] = f64::from(is_outgoing);
            let cam = if reduced {
                [0., 0., 0., 1., 1., 1., 0., 0.]
            } else {
                let beat = if audio.available
                    && audio.confidence >= 0.4
                    && audio.bpm > 0.
                    && audio.pulse > 0.
                {
                    Some(camera::Beat {
                        len: 60. / audio.bpm,
                        since: -audio.pulse.ln() / 16.,
                    })
                } else {
                    None
                };
                camera::camera(
                    c.camera,
                    c.seed,
                    local_time,
                    duration / 1_000_000.,
                    beat,
                    step,
                )
            };
            out[61..69].copy_from_slice(&cam);
            if is_outgoing {
                out[1] = 1.;
            }
            let shaped_entrance = !reduced
                && !c.morph
                && !is_outgoing
                && (11..11 + glyph::KEYS.len()).contains(&c.entrance);
            // The shaped entrance replaces the entire generic transform. Avoid
            // calculating a generic entrance/hold that would be discarded.
            let skip_generic = SKIP_DISCARDED && shaped_entrance;
            for i in 0..c.shapes.len() {
                let mut t = if !reduced && c.morph && !is_outgoing && c.shapes[i][2] < 0 {
                    let k = 1. - morph;
                    [
                        0.,
                        -k * 0.3,
                        1. + k * 0.1,
                        1. + k * 0.4,
                        0.,
                        morph,
                        k * 0.14,
                    ]
                } else if skip_generic || reduced || c.morph || is_outgoing {
                    [0., 0., 1., 1., 0., 1., 0.]
                } else {
                    recipes::entrance_glyph(c.entrance, enter, step, i, c.shapes.len(), c.seed)
                };
                if !reduced && !skip_generic {
                    recipes::combine(
                        &mut t,
                        recipes::hold_glyph(
                            recipes::HOLDS[c.hold],
                            local_time,
                            hold_amt,
                            i,
                            c.seed,
                            step,
                        ),
                    );
                    if is_outgoing {
                        recipes::combine(
                            &mut t,
                            recipes::exit_glyph(recipes::EXITS[c.exit], exit_p, i, c.seed),
                        );
                    }
                }
                let mut transform = glyph::widen(t);
                if shaped_entrance {
                    let geometry = c.geometry.glyphs.get(i).copied().unwrap_or_default();
                    transform = glyph::entrance(
                        motion::ENTRANCES[c.entrance],
                        enter,
                        i,
                        c.shapes.len(),
                        c.seed,
                        geometry,
                        glyph::Style {
                            font: c.geometry.font.max(0.1),
                            width: c.geometry.width,
                            // All voices share Flutter's primary palette.
                            colors: glyph::PALETTES[self.cuts[active[0]].palette as usize],
                        },
                    );
                    let mut base: [f64; 7] = transform[..7].try_into().expect("fixed glyph prefix");
                    recipes::combine(
                        &mut base,
                        recipes::hold_glyph(
                            recipes::HOLDS[c.hold],
                            local_time,
                            hold_amt,
                            i,
                            c.seed,
                            step,
                        ),
                    );
                    transform[..7].copy_from_slice(&base);
                }
                let base = self.motion_offset + i * glyph::WIDTH;
                out[base..base + glyph::WIDTH].copy_from_slice(&transform);
            }
            for (i, g) in c.glyphs.iter().enumerate() {
                out[HEADER + i] = if g[3] <= 0. {
                    f64::from(time >= g[2])
                } else {
                    ((time - g[2]) / g[3]).clamp(0., 1.)
                };
            }
        }
        count
    }
}

/// # Safety
/// input is borrowed NUL-terminated UTF-8. Return is a process-local handle;
/// release exactly once using baka_pv_free after the last frame call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_pv_new(input: *const c_char) -> *mut u8 {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    std::panic::catch_unwind(|| {
        let raw = unsafe { CStr::from_ptr(input) }.to_str().ok()?;
        if raw.len() > 4 * 1024 * 1024 {
            return None;
        }
        let value: Value = serde_json::from_str(raw).ok()?;
        Some(Box::into_raw(Box::new(Plan::new(&value)?)).cast())
    })
    .ok()
    .flatten()
    .unwrap_or(std::ptr::null_mut())
}

/// # Safety
/// handle is live, returned by baka_pv_new. Free returned JSON with baka_string_free.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_pv_plan(handle: *const u8) -> *mut c_char {
    if handle.is_null() {
        return std::ptr::null_mut();
    }
    std::panic::catch_unwind(|| {
        let plan = unsafe { &*handle.cast::<Plan>() };
        CString::new(serde_json::to_string(plan).ok()?).ok()
    })
    .ok()
    .flatten()
    .map_or(std::ptr::null_mut(), CString::into_raw)
}

/// Upload shaped rest geometry once per cut/font/layout revision. Input header
/// = font px, item width/height; each glyph = x,y,w,h,li,ci,n,fs,r90 (pixel units).
/// Invalid geometry leaves the previous revision intact.
/// # Safety
/// handle is live and exclusively owned for this call; input has count readable
/// doubles. Do not run concurrently with frame evaluation, plan reads or free.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_pv_geometry(
    handle: *mut u8,
    cut: usize,
    input: *const f64,
    count: usize,
) -> i32 {
    if handle.is_null() || input.is_null() || count > 3 + 256 * 9 {
        return -1;
    }
    std::panic::catch_unwind(|| {
        let plan = unsafe { &mut *handle.cast::<Plan>() };
        let Some(c) = plan.cuts.get_mut(cut) else {
            return -1;
        };
        let values = unsafe { std::slice::from_raw_parts(input, count) };
        let Some(geometry) = glyph::Geometry::parse(values, c.shapes.len()) else {
            return -1;
        };
        c.geometry = geometry;
        0
    })
    .unwrap_or(-1)
}

/// Lightweight scene lookup for control ink, without frame writes or audio locks.
/// # Safety
/// handle must be null or a live baka_pv_new handle.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_pv_primary(handle: *const u8, time: f64) -> i32 {
    if handle.is_null() || !time.is_finite() {
        return -1;
    }
    let plan = unsafe { &*handle.cast::<Plan>() };
    let upper = plan.cuts.partition_point(|c| c.start <= time);
    plan.primary_before(upper).map_or(-1, |i| i as i32)
}

/// Frame buffer: four slots of stride doubles. Header = cut index (-1 if empty),
/// opacity, x/y offset, scale, rotation, progress, entrance impulse, camera x/y;
/// 10..20: layout, energy/pulse/BPM and morph parameters. 20..33: item recipe;
/// 33..60: nine band triples. 60: outgoing flag. 61..69: camera transform.
/// Then timed fills and fourteen-value transforms at motion_offset:
/// dx/dy em, sx/sy, radians, alpha, blur/em, skew radians, clip X/Y bounds,
/// ARGB override (-1 = source ink), replacement codepoint (0 = source glyph).
/// No per-frame allocations.
/// # Safety
/// handle is live; output has count writable doubles, at least 4 * plan.stride.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_pv_frame(
    handle: *const u8,
    time: f64,
    audio_time: f64,
    reduced: bool,
    output: *mut f64,
    count: usize,
) -> i32 {
    if handle.is_null() || output.is_null() {
        return -1;
    }
    let plan = unsafe { &*handle.cast::<Plan>() };
    let needed = SLOTS * plan.stride;
    if count < needed {
        return -1;
    }
    plan.frame_with_audio(
        time,
        reduced,
        crate::realtime_pv_audio::observe(audio_time),
        unsafe { std::slice::from_raw_parts_mut(output, needed) },
    ) as i32
}

/// # Safety
/// handle must be null or a live baka_pv_new handle, with no concurrent users.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_pv_free(handle: *mut u8) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle.cast::<Plan>()) });
    }
}

#[cfg(test)]
#[path = "realtime_pv_work_tests.rs"]
mod work_tests;

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn lightweight_primary_query_matches_frames_without_touching_their_buffer() {
        assert_eq!(unsafe { baka_pv_primary(std::ptr::null(), 0.) }, -1);
        for lines in [
            json!([]),
            json!([
                {"text":"background","start":0,"duration":1_000_000,"bg":true},
                {"text":"main","start":1_000_000,"duration":1_000_000},
                {"text":"","start":3_000_000},
                {"text":"duet","start":7_000_000,"duration":2_000_000,"duet":true},
                {"text":"backing","start":8_000_000,"duration":3_000_000,"bg":true}
            ]),
            json!([{"text":"untimed one"},{"text":"untimed two"}]),
        ] {
            let p = Plan::new(&json!({"lines":lines})).unwrap();
            let ptr = &p as *const Plan as *const u8;
            let mut frame = vec![0.; p.stride * SLOTS];
            for time in [
                -1.,
                0.,
                999_999.,
                1_000_000.,
                2_000_000.,
                6_999_999.,
                7_000_000.,
                8_000_000.,
                12_000_000.,
                0.,
                f64::NAN,
                f64::INFINITY,
            ] {
                p.frame(time, false, &mut frame);
                let before = frame.clone();
                assert_eq!(unsafe { baka_pv_primary(ptr, time) }, frame[0] as i32);
                assert_eq!(frame, before);
            }
        }
    }

    #[test]
    fn stretch_exit_does_not_rewind_retained_hold_motion_after_an_interlude() {
        for hold in [2, 3, 4] {
            // drift, breathe, per-glyph wave
            let mut p = Plan::new(&json!({"lines":[
                {"text":"old lyric","start":0,"duration":1_000_000},
                {"text":"NEXT","start":5_000_000,"duration":1_000_000}
            ]}))
            .unwrap();
            p.cuts[0].hold = hold;
            p.cuts[0].exit = 5; // stretch
            p.cuts[1].morph = false;
            let mut out = vec![0.; p.stride * SLOTS];
            p.frame(4_999_999., false, &mut out);
            let before = out.clone();
            p.frame(5_000_000., false, &mut out);
            assert_eq!(out[p.stride + 60], 1.);
            // Stretch starts at identity. Both whole-run tracking/size/drift
            // and per-glyph wave must continue from the last retained frame.
            for k in [2, 20, 21, 22, 23, 25] {
                assert!(
                    (out[p.stride + k] - before[k]).abs() < 1e-5,
                    "hold={hold}, header={k}: {} -> {}",
                    before[k],
                    out[p.stride + k]
                );
            }
            for k in 0..p.cuts[0].shapes.len() * glyph::WIDTH {
                assert!(
                    (out[p.stride + p.motion_offset + k] - before[p.motion_offset + k]).abs()
                        < 1e-5,
                    "hold={hold}, glyph field={k}"
                );
            }
            let at_boundary = out.clone();
            p.frame(5_200_000., false, &mut out);
            p.frame(5_000_000., false, &mut out);
            assert_eq!(out, at_boundary);
        }
    }

    #[test]
    fn recipe_timing_uses_vocal_duration_and_preserves_gaps_words_and_seek_replay() {
        let mut p = Plan::new(&json!({"lines":[
            {"text":"x","start":0,"duration":2_000_000,"words":[
                {"text":"x","start":0,"duration":2_000_000}]},
            {"text":"NEXT","start":8_000_000,"duration":2_000_000}
        ]}))
        .unwrap();
        p.cuts[0].entrance = 16; // bounceBig
        p.cuts[0].exit = 3; // shrink
        p.cuts[0].graphics = false;
        p.cuts[1].entrance = 0;
        p.cuts[1].graphics = false;
        assert_eq!(p.cuts[0].durations(), [950_000., 550_000.]);
        let mut out = vec![0.; p.stride * SLOTS];
        p.frame(500_000., false, &mut out);
        assert!((out[7] - (1. - 0.5 / 0.95) * 0.6).abs() < 1e-12);
        assert_eq!(out[HEADER], 0.25);
        let before = out.clone();
        for t in [2_000_000., 4_000_000., 7_999_999.] {
            p.frame(t, false, &mut out);
            assert_eq!(out[0], 0.);
            assert_eq!(out[1], 1.);
            assert_eq!(out[HEADER], 1.);
            assert_eq!(out[p.stride], -1.);
        }
        for t in [8_000_000., 8_549_999.] {
            p.frame(t, false, &mut out);
            assert_eq!(out[0], 1.);
            assert_eq!(out[p.stride], 0.);
        }
        p.frame(8_550_000., false, &mut out);
        assert_eq!(out[p.stride], -1.);
        p.frame(500_000., false, &mut out);
        assert_eq!(out, before);
    }

    #[test]
    fn reference_entrance_floor_handles_microsecond_phrases_without_nan_or_fake_word_time() {
        let mut p = Plan::new(&json!({"lines":[
            {"text":"A","start":0,"duration":1,"words":[
                {"text":"A","start":0,"duration":1}]}
        ]}))
        .unwrap();
        p.cuts[0].entrance = 1; // type
        p.cuts[0].exit = 0;
        let mut out = vec![0.; p.stride * SLOTS];
        p.frame(5_000., false, &mut out);
        assert!((out[7] - 0.3).abs() < 1e-12);
        assert_eq!(out[HEADER], 1.);
        assert!(out.iter().all(|v| v.is_finite()));
        p.frame(10_000., false, &mut out);
        assert_eq!(out[7], 0.);
    }

    #[test]
    fn graphic_masks_keep_timed_words_and_retained_scenes_and_clear_on_seek_or_reduced_motion() {
        let mut p = (0..100)
            .find_map(|seed| {
                let p = Plan::new(&json!({"seed":format!("mask-{seed}"),"lines":[
                    {"text":"A","start":0,"duration":1_000_000,"words":[
                        {"text":"A","start":0,"duration":1_000_000}]},
                    {"text":"NEW","start":8_000_000,"duration":2_000_000}
                ]}))
                .unwrap();
                p.cuts[0].graphics.then_some(p)
            })
            .unwrap();
        p.cuts[0].entrance = 38; // checker
        p.cuts[0].exit = 0;
        p.cuts[0].geometry =
            glyph::Geometry::parse(&[138., 90., 163., 0., 0., 90., 138., 0., 0., 1., 1., 0.], 1)
                .unwrap();
        p.cuts[1].entrance = 0;
        p.cuts[1].graphics = false;
        let g = p.graphics_offset;
        let mut out = vec![0.; p.stride * SLOTS];
        p.frame(100_000., false, &mut out);
        assert_eq!(out[HEADER], 0.1);
        assert_eq!(out[g], 1.);
        assert!(out[g + 1] > 0.);
        let before = out.clone();
        p.frame(6_000_000., false, &mut out);
        assert_eq!(out[0], 0.);
        assert_eq!(out[HEADER], 1.);
        assert_eq!(out[g], 1.);
        assert_eq!(out[g + 2], 0.); // All decorative tiles are gone.
        p.frame(100_000., true, &mut out);
        assert_eq!(&out[g..g + 5], &[0., 0., 0., 1., 1.]);
        assert_eq!(out[HEADER], 0.1);
        p.frame(8_000_000., false, &mut out);
        assert_eq!(out[0], 1.);
        assert_eq!(&out[g..g + 5], &[0., 0., 0., 1., 1.]);
        p.frame(100_000., false, &mut out);
        assert_eq!(out, before);
    }

    #[test]
    fn glyph_color_and_back_faces_use_the_visible_palette_and_leave_word_timing_intact() {
        let mut p = Plan::new(&json!({"lines":[
            {"text":"A","start":0,"duration":2_000_000,"words":[
                {"text":"A","start":0,"duration":1_000_000}]},
            {"text":"A","start":0,"duration":2_000_000,"bg":true}
        ]}))
        .unwrap();
        for (i, c) in p.cuts.iter_mut().enumerate() {
            c.entrance = 29; // flipX
            c.hold = 0;
            c.palette = (i + 1) as u32; // Different source palettes, one visible scene.
        }
        let mut out = vec![0.; p.stride * SLOTS];
        p.frame(25_000., false, &mut out);
        assert_eq!(out[HEADER], 0.025);
        assert_eq!(out[p.motion_offset + 13], 0x25a0 as f64);
        assert_eq!(out[p.motion_offset + 12], glyph::PALETTES[1][2] as f64);
        assert_eq!(
            out[p.motion_offset + 12],
            out[p.stride + p.motion_offset + 12]
        );
        p.frame(1_000_000., false, &mut out);
        assert_eq!(out[HEADER], 1.);
        assert_eq!(&out[p.motion_offset + 12..p.motion_offset + 14], &[-1., 0.]);
        p.frame(25_000., true, &mut out);
        assert_eq!(out[HEADER], 0.025);
        assert_eq!(&out[p.motion_offset + 12..p.motion_offset + 14], &[-1., 0.]);
    }

    #[test]
    fn intense_effects_are_spaced_and_never_stack_or_come_from_backing_vocals() {
        let mut seen = std::collections::BTreeSet::new();
        for seed in 0..512 {
            let lines: Vec<_> = (0..64)
                .map(|i| {
                    json!({
                        "text":format!("phrase {i}"), "start":i*1_000_000,
                        "duration":900_000, "bg":i%5==0
                    })
                })
                .collect();
            let p = Plan::new(&json!({"seed":format!("effects-{seed}"),"lines":lines})).unwrap();
            let mut last_time = f64::NEG_INFINITY;
            let mut last_ordinal = None;
            let mut ordinal = 0;
            for c in &p.cuts {
                let intense = usize::from([4, 9, 23, 26, 28, 29, 30, 33].contains(&c.entrance))
                    + usize::from([1, 5].contains(&c.hold))
                    + usize::from(c.exit == 7)
                    + usize::from([2, 6, 12].contains(&c.camera));
                assert!(intense <= 1);
                if c.background {
                    assert_eq!(intense, 0);
                }
                if intense > 0 {
                    assert!(c.start - last_time >= 4_000_000.);
                    if let Some(previous) = last_ordinal {
                        assert!(ordinal - previous >= 8);
                    }
                    last_ordinal = Some(ordinal);
                    last_time = c.start;
                }
                seen.insert(c.entrance);
                if !c.background {
                    ordinal += 1;
                }
            }
        }
        // Rate limiting must not silently remove effects from the repertoire.
        assert_eq!(
            seen.len(),
            motion::ENTRANCES.len(),
            "missing {:?}",
            (0..motion::ENTRANCES.len())
                .filter(|i| !seen.contains(i))
                .collect::<Vec<_>>()
        );
    }

    #[test]
    fn random_recipe_ticks_are_global_and_do_not_restart_for_repeated_lines() {
        let mut p = Plan::new(&json!({"lines":[
            {"text":"repeat","start":0,"duration":2_000_000},
            {"text":"repeat","start":3_250_000,"duration":2_000_000}]}))
        .unwrap();
        for c in &mut p.cuts {
            c.hold = 1;
            c.entrance = 0;
            c.morph = false;
            c.seed = 42;
        }
        let mut out = vec![0.; p.stride * SLOTS];
        p.frame(500_000., false, &mut out);
        let first = out[p.motion_offset..p.motion_offset + 2].to_vec();
        p.frame(520_000., false, &mut out);
        assert_eq!(&out[p.motion_offset..p.motion_offset + 2], first);
        p.frame(550_000., false, &mut out);
        assert_ne!(&out[p.motion_offset..p.motion_offset + 2], first);
        p.frame(3_750_000., false, &mut out);
        assert_ne!(&out[p.motion_offset..p.motion_offset + 2], first);
        p.frame(500_000., false, &mut out);
        assert_eq!(&out[p.motion_offset..p.motion_offset + 2], first);
    }
    #[test]
    fn shaped_geometry_ffi_updates_are_transactional_and_exclude_newline_glyphs() {
        let mut p = Plan::new(&json!({"lines":[{"text":"A\n👨‍👩‍👧B","start":0,"duration":2_000_000}]}))
            .unwrap();
        assert_eq!(p.cuts[0].shapes.len(), 3);
        assert_eq!(p.cuts[0].shapes[1][0], 2);
        p.cuts[0].entrance = 11;
        p.cuts[0].hold = 0;
        let input = [
            100., 300., 240., -100., -60., 60., 100., 0., 0., 1., 1., 0., 0., 60., 100., 100., 1.,
            0., 2., 1., 0., 100., 60., 80., 100., 1., 1., 2., 1., 0.,
        ];
        let ptr = (&mut p as *mut Plan).cast::<u8>();
        assert_eq!(
            unsafe { baka_pv_geometry(ptr, 0, input.as_ptr(), input.len()) },
            0
        );
        let mut out = vec![0.; p.stride * SLOTS];
        p.frame(100_000., false, &mut out);
        let previous = out.clone();
        let mut bad = input;
        bad[5] = f64::NAN;
        assert_eq!(
            unsafe { baka_pv_geometry(ptr, 0, bad.as_ptr(), bad.len()) },
            -1
        );
        p.frame(100_000., false, &mut out);
        assert_eq!(out, previous);
        assert_eq!(
            unsafe { baka_pv_geometry(ptr, 1, input.as_ptr(), input.len()) },
            -1
        );
        assert_eq!(
            unsafe { baka_pv_geometry(ptr, 0, std::ptr::null(), input.len()) },
            -1
        );
        assert_eq!(
            unsafe { baka_pv_geometry(ptr, 0, input.as_ptr(), input.len() - 1) },
            -1
        );
    }
    #[test]
    fn pv_exit_waits_for_replacement_and_reduced_motion_disables_all_recipes() {
        let mut p = Plan::new(&json!({"lines":[
            {"text":"old","start":0,"duration":1_000_000},
            {"text":"NEW","start":5_000_000,"duration":1_000_000}]}))
        .unwrap();
        p.cuts[0].exit = 3;
        p.cuts[0].hold = 0;
        let mut out = vec![0.; p.stride * SLOTS];
        for t in [999_999., 1_000_000., 3_000_000., 4_999_999.] {
            p.frame(t, false, &mut out);
            assert_eq!(out[0], 0.);
            assert_eq!(out[1], 1.);
            assert_eq!(out[60], 0.);
            assert_eq!(out[23], 1.);
        }
        for t in [5_000_000., 5_210_000., 5_299_999.] {
            p.frame(t, false, &mut out);
            assert_eq!(out[0], 1.);
            assert_eq!(out[p.stride], 0.);
            assert_eq!(out[p.stride + 60], 1.);
        }
        p.frame(5_300_000., false, &mut out);
        assert_eq!(out[p.stride], -1.);
        p.frame(5_000_000., true, &mut out);
        assert_eq!(&out[20..33], &recipes::Recipe::default().item);
        assert_eq!(&out[61..69], &[0., 0., 0., 1., 1., 1., 0., 0.]);
        assert_eq!(out[p.stride], -1.);
    }
    #[test]
    fn pv_beat_camera_requires_confidence_and_respects_reduced_motion() {
        use crate::realtime_pv_audio::Observation;
        let p = plan();
        let mut out = vec![0.; p.stride * SLOTS];
        let audio = Observation {
            available: true,
            confidence: 0.8,
            bpm: 120.,
            beat: 4,
            pulse: 0.5,
            energy: 0.7,
        };
        p.frame_with_audio(2_500_000., false, audio, &mut out);
        assert_eq!(out[10], ((p.cuts[0].layout + 1) % 6) as f64);
        assert_eq!(&out[11..14], &[0.7, 0.5, 120.]);
        p.frame_with_audio(
            2_500_000.,
            false,
            Observation {
                confidence: 0.1,
                ..audio
            },
            &mut out,
        );
        assert_eq!(out[10], p.cuts[0].layout as f64);
        p.frame_with_audio(2_500_000., true, audio, &mut out);
        assert_eq!(out[10], p.cuts[0].layout as f64);
        assert_eq!(out[12], 0.);
    }

    #[test]
    fn pv_morph_pairs_each_old_grapheme_once_and_seeks_are_stateless() {
        let p = Plan::new(&json!({"lines":[
            {"text":"aab👨‍👩‍👧","start":0,"duration":1_000_000},
            {"text":"abaa👨‍👩‍👧","start":2_000_000,"duration":1_000_000}]}))
        .unwrap();
        assert_eq!(p.cuts[1].previous, Some(0));
        assert_eq!(
            p.cuts[1].shapes.iter().map(|s| s[2]).collect::<Vec<_>>(),
            vec![0, 2, 1, -1, 3]
        );
        assert_eq!(p.cuts[0].shapes.len(), 4);
        let mut out = vec![0.; p.stride * SLOTS];
        p.frame(2_210_000., false, &mut out);
        assert_eq!(out[14], 0.5);
        let before = out.clone();
        p.frame(1., false, &mut out);
        p.frame(2_210_000., false, &mut out);
        assert_eq!(before, out);
        p.frame(2_000_000., true, &mut out);
        assert_eq!(out[14], 1.);
    }

    fn plan() -> Plan {
        Plan::new(&json!({"seed":"song", "duration":20_000_000,"lines":[
            {"start":1_000_000,"text":"花🌸开","duration":3_000_000,"words":[
                {"text":"花🌸","start":1_000_000,"duration":2_000_000},
                {"text":"开","start":3_000_000,"duration":1_000_000}]},
            {"start":2_000_000,"text":"和声","bg":true,"duration":1_000_000},
            {"start":3_000_000,"text":"对唱","duet":true,"duration":2_000_000},
            {"start":9_000_000,"text":"逐行歌词"},
            {"start":19_000_000,"text":"尾句"}
        ]}))
        .unwrap()
    }

    #[test]
    fn pv_word_timing_unicode_and_overlap() {
        let p = plan();
        assert_eq!(p.cuts[0].glyphs[1], [1., 3., 2_000_000., 1_000_000.]);
        let mut out = vec![0.; p.stride * SLOTS];
        assert_eq!(p.frame(2_500_000., false, &mut out), 2);
        assert_eq!(out[0], 0.); // BG never takes the foreground slot.
        assert_eq!(out[HEADER], 1.);
        assert_eq!(out[HEADER + 1], 0.5);
        assert_eq!(out[HEADER + 2], 0.);
        assert_eq!(p.frame(3_500_000., false, &mut out), 2);
        assert_eq!(out[0], 2.); // Latest duet, earlier sustained lead retained.
    }

    #[test]
    fn pv_seeks_gaps_and_reduced_motion_are_stateless() {
        let p = plan();
        let mut out = vec![0.; p.stride * SLOTS];
        for time in [-1., 0., f64::NAN] {
            assert_eq!(p.frame(time, false, &mut out), 0);
            assert_eq!(out[0], -1.);
        }
        for (time, expected) in [(5_000_000., 2.), (18_000_000., 3.), (20_000_000., 4.)] {
            assert!(p.frame(time, false, &mut out) > 0);
            assert_eq!(out[0], expected);
            assert_eq!(out[1], 1.);
            assert!(out[6] <= 1.);
        }
        p.frame(2_500_000., false, &mut out);
        let before = out.clone();
        p.frame(19_500_000., false, &mut out);
        p.frame(2_500_000., false, &mut out);
        assert_eq!(before, out);
        p.frame(1_000_000., true, &mut out);
        assert_eq!(&out[1..6], &[1., 0., 0., 1., 0.]);
        assert_eq!(out[8], 0.);
    }

    #[test]
    fn pv_line_only_blank_rows_repeat_and_short_buffer() {
        let p = Plan::new(&json!({"lines":[
            {"text":"repeat","start":0}, {"text":"","start":1_000_000},
            {"text":"repeat","start":2_000_000}]}))
        .unwrap();
        assert_eq!(p.cuts[0].end, 1_000_000.);
        assert_eq!(p.cuts[0].layout, p.cuts[1].layout);
        assert!(p.cuts[0].glyphs.is_empty());
        let mut out = [42.; 1];
        let ptr = (&p as *const Plan).cast::<u8>();
        assert_eq!(
            unsafe { baka_pv_frame(ptr, 0., 0., false, out.as_mut_ptr(), 1) },
            -1
        );
        assert_eq!(out, [42.]);
        let unsynced = Plan::new(&json!({"lines":[{"text":"a"},{"text":"b"}]})).unwrap();
        assert!(unsynced.unsynced);
        assert!(unsynced.cuts.is_empty());
    }

    #[test]
    fn pv_invalid_inputs_and_ffi_ownership() {
        assert!(unsafe { baka_pv_new(std::ptr::null()) }.is_null());
        let invalid = CString::new("not json").unwrap();
        assert!(unsafe { baka_pv_new(invalid.as_ptr()) }.is_null());
        let oversized = json!({"lines":vec![json!({"text":"x"});20_001]});
        assert!(Plan::new(&oversized).is_none());
        let input =
            CString::new(r#"{"lines":[{"text":"test","start":0,"duration":100}]}"#).unwrap();
        let handle = unsafe { baka_pv_new(input.as_ptr()) };
        assert!(!handle.is_null());
        let result = unsafe { baka_pv_plan(handle) };
        assert!(!result.is_null());
        let wire: Value =
            serde_json::from_str(unsafe { CStr::from_ptr(result) }.to_str().unwrap()).unwrap();
        assert_eq!(wire["cuts"][0]["line"], 0);
        unsafe {
            crate::baka_string_free(result);
            baka_pv_free(handle);
        }
    }
}
