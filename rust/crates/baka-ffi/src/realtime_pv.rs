//! JIZURA-inspired deterministic lyric PV. Flutter owns text shaping/painting;
//! this module owns scene selection, vocal overlap, timings and numerical motion.
//! Input/output lyric times are microseconds. No audio, network or JS execution.
use serde::Serialize;
use serde_json::Value;
#[cfg(test)]
use serde_json::json;
use std::ffi::{CStr, CString, c_char};

const SLOTS: usize = 4;
const HEADER: usize = 10;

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
}

#[derive(Serialize)]
struct Plan {
    cuts: Vec<Cut>,
    stride: usize,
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
                .iter()
                .flat_map(|w| w["glyphs"].as_array().into_iter().flatten())
                .filter_map(|g| {
                    Some([
                        g[0].as_f64()?,
                        g[1].as_f64()?,
                        g[2].as_f64()?,
                        g[3].as_f64()?,
                    ])
                })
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
            });
        }
        let stride = HEADER + cuts.iter().map(|c| c.glyphs.len()).max().unwrap_or(0);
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
            cuts,
            stride,
            prefix_end,
            foreground_prefix,
            unsynced,
        })
    }

    fn frame(&self, time: f64, reduced: bool, output: &mut [f64]) -> usize {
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
        let primary = upper.checked_sub(1).map(|i| {
            let foreground = self.foreground_prefix[i];
            if foreground == usize::MAX {
                i
            } else {
                foreground
            }
        });
        if let Some(index) = primary {
            active[0] = index;
            count = 1;
        }
        // Foreground voices take precedence over background vocals.
        for background in [false, true] {
            for i in (0..upper).rev() {
                if self.prefix_end[i] <= time {
                    break;
                }
                let c = &self.cuts[i];
                if c.end > time && c.background == background && count < SLOTS && primary != Some(i)
                {
                    active[count] = i;
                    count += 1;
                }
            }
        }
        for (slot, &index) in active[..count].iter().enumerate() {
            let c = &self.cuts[index];
            let out = &mut output[slot * self.stride..(slot + 1) * self.stride];
            let retained = primary == Some(index);
            let duration = if retained {
                c.scene_end.unwrap_or(c.end)
            } else {
                c.end
            } - c.start;
            let duration = duration.max(1.);
            let elapsed = time - c.start;
            let edge = (duration * 0.18).min(280_000.);
            let enter = (elapsed / edge).clamp(0., 1.);
            let exit = if retained {
                1.
            } else {
                ((c.end - time) / edge).clamp(0., 1.)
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
                0.93 + ease * 0.07 + progress * 0.025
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

/// Frame buffer: four slots of stride doubles. Header = cut index (-1 if empty),
/// opacity, x/y offset, scale, rotation, progress, entrance impulse, camera x/y;
/// remaining values are per-grapheme fills. No allocations or mutable clock.
/// # Safety
/// handle is live; output has count writable doubles, at least 4 * plan.stride.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_pv_frame(
    handle: *const u8,
    time: f64,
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
    plan.frame(time, reduced, unsafe {
        std::slice::from_raw_parts_mut(output, needed)
    }) as i32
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
mod tests {
    use super::*;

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
            unsafe { baka_pv_frame(ptr, 0., false, out.as_mut_ptr(), 1) },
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
