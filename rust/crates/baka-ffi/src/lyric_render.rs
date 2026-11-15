//! Allocation-free frame planning. Flutter submits shaped boxes once and draws
//! the returned masks; timing, easing and reading-order coverage live here.
use std::ffi::{CStr, CString, c_char};
use unicode_segmentation::UnicodeSegmentation;

#[path = "lyric_follow.rs"]
mod lyric_follow;

pub(crate) fn glyph_plan(input: &serde_json::Value) -> Vec<serde_json::Value> {
    let text = input["text"].as_str().unwrap_or("");
    let mut cursor = 0;
    let mut utf16_cursor = 0;
    let mut plan = Vec::new();
    for (index, w) in input["words"].as_array().into_iter().flatten().enumerate() {
        let source = w["text"].as_str().unwrap_or("");
        let (start, source) =
            if let Some(i) = text[cursor..].find(source).filter(|_| !source.is_empty()) {
                (cursor + i, source)
            } else if let Some(i) = text[cursor..]
                .find(source.trim())
                .filter(|_| !source.trim().is_empty())
            {
                (cursor + i, source.trim())
            } else {
                continue;
            };
        let duration = w["duration"].as_f64().unwrap_or(0.).max(0.);
        let time = w["start"].as_f64().unwrap_or(0.);
        let graphemes: Vec<_> = source.graphemes(true).collect();
        let count = graphemes.len();
        let mut offset = utf16_cursor + text[cursor..start].encode_utf16().count();
        let glyphs: Vec<_> = graphemes
            .iter()
            .enumerate()
            .map(|(i, g)| {
                let end = offset + g.encode_utf16().count();
                let begin = (duration * i as f64 / count as f64).round();
                let finish = (duration * (i + 1) as f64 / count as f64).round();
                let value = serde_json::json!([offset, end, time + begin, finish - begin]);
                offset = end;
                value
            })
            .collect();
        plan.push(serde_json::json!({"word":index,"glyphs":glyphs}));
        cursor = start + source.len();
        utf16_cursor = offset;
    }
    plan
}
/// Returns an owned JSON glyph plan with UTF-16 selections and microsecond times.
/// # Safety
/// input must be a valid null-terminated UTF-8 string; free using baka_string_free.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_lyric_glyph_plan(input: *const c_char) -> *mut c_char {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let result = std::panic::catch_unwind(|| {
        let raw = unsafe { CStr::from_ptr(input) }.to_str().ok()?;
        if raw.len() > 2 * 1024 * 1024 {
            return None;
        }
        let value: serde_json::Value = serde_json::from_str(raw).ok()?;
        CString::new(serde_json::to_string(&glyph_plan(&value)).ok()?).ok()
    });
    result
        .ok()
        .flatten()
        .map_or(std::ptr::null_mut(), CString::into_raw)
}
#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_mask_alpha(
    scale: f64,
    current: f64,
    delta: f64,
    solid: bool,
    bright: bool,
) -> f64 {
    let factor = if scale.is_finite() {
        ((scale - 0.97) / 0.03).clamp(0., 1.)
    } else {
        0.
    };
    let target = if bright && !solid {
        factor * 0.8 + 0.2
    } else {
        factor * 0.2 + 0.2
    };
    if delta < 0. || !current.is_finite() || (target - current).abs() < 0.001 {
        return target;
    }
    if !delta.is_finite() || delta == 0. {
        return current;
    }
    let speed = if target > current { 50. } else { 7. };
    current + (target - current) * (1. - (-speed * delta).exp())
}

#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_secondary_alpha(
    primary_alpha: f64,
    base_alpha: f64,
    romanization: bool,
) -> f64 {
    if !primary_alpha.is_finite() || !base_alpha.is_finite() || base_alpha <= 0. {
        return 0.;
    }
    (primary_alpha / base_alpha).clamp(0., 1.) * if romanization { 0.6 } else { 0.7 }
}

pub fn progress(elapsed: f64, duration: f64) -> f64 {
    if !elapsed.is_finite() || !duration.is_finite() {
        return 0.;
    }
    if duration <= 0. {
        return if elapsed >= 0. { 1. } else { 0. };
    }
    (elapsed / duration).clamp(0., 1.)
}

/// Input rows: start_us, duration_us, left, top, right, bottom, rtl,
/// total_grapheme_width, preceding_box_width. Output: progress, gradient_start,
/// gradient_end, filled_left, filled_right. Buffers are retained by the caller.
/// # Safety
/// input/output must be nonoverlapping arrays of count*9/count*5 doubles.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_lyric_masks(
    input: *const f64,
    count: usize,
    time: f64,
    output: *mut f64,
) {
    if count == 0 || count > 100_000 || input.is_null() || output.is_null() {
        return;
    }
    let input = unsafe { std::slice::from_raw_parts(input, count * 9) };
    let output = unsafe { std::slice::from_raw_parts_mut(output, count * 5) };
    for (row, out) in input
        .as_chunks::<9>()
        .0
        .iter()
        .zip(output.as_chunks_mut::<5>().0.iter_mut())
    {
        let width = (row[4] - row[2]).max(0.);
        let height = (row[5] - row[3]).max(0.);
        let sung = row[7] * progress(time - row[0], row[1]) - row[8];
        let local = if width > 0. {
            (sung / width).clamp(0., 1.)
        } else {
            0.
        };
        let feather = (width * 0.65).min(height * 0.32);
        let edge = -feather + (width + 2. * feather) * local;
        let rtl = row[6] != 0.;
        out[0] = local;
        out[1] = if rtl {
            row[4] - edge + feather
        } else {
            row[2] + edge - feather
        };
        out[2] = if rtl {
            row[4] - edge - feather
        } else {
            row[2] + edge + feather
        };
        out[3] = if rtl { row[4] - width * local } else { row[2] };
        out[4] = if rtl { row[4] } else { row[2] + width * local };
    }
}

/// Input start_us/duration_us pairs; output state (-1 pending, 0 moving, 1
/// settled), y translation and scale. One call plans every word in the row.
/// # Safety
/// input/output must be nonoverlapping arrays of count*2/count*3 doubles.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_lyric_word_frames(
    input: *const f64,
    count: usize,
    time: f64,
    amplitude: f64,
    activity: f64,
    output: *mut f64,
) {
    if count == 0 || count > 100_000 || input.is_null() || output.is_null() {
        return;
    }
    let input = unsafe { std::slice::from_raw_parts(input, count * 2) };
    let output = unsafe { std::slice::from_raw_parts_mut(output, count * 3) };
    for (row, out) in input
        .as_chunks::<2>()
        .0
        .iter()
        .zip(output.as_chunks_mut::<3>().0.iter_mut())
    {
        let elapsed = time - row[0];
        let duration = row[1].max(1_000_000.);
        out[0] = if elapsed < 0. {
            -1.
        } else if elapsed >= duration {
            1.
        } else {
            0.
        };
        if out[0] != 0. {
            out[1] = if out[0] > 0. { -amplitude } else { 0. };
            out[2] = 1.;
            continue;
        }
        out[1] = if amplitude == 0. {
            -amplitude
        } else {
            -amplitude * super::baka_lyric_motion(elapsed, duration, 0)
        };
        let emphasis = if amplitude == 0. || row[1] < 1_000_000. {
            0.
        } else {
            super::baka_lyric_motion(elapsed, duration, 1)
        };
        out[2] = 1. + emphasis * 0.035 * activity;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    unsafe extern "C" fn reference_word_frames(
        input: *const f64,
        count: usize,
        time: f64,
        amplitude: f64,
        activity: f64,
        output: *mut f64,
    ) {
        let input = unsafe { std::slice::from_raw_parts(input, count * 2) };
        let output = unsafe { std::slice::from_raw_parts_mut(output, count * 3) };
        for (row, out) in input
            .as_chunks::<2>()
            .0
            .iter()
            .zip(output.as_chunks_mut::<3>().0.iter_mut())
        {
            let elapsed = time - row[0];
            let duration = row[1].max(1_000_000.);
            out[0] = if elapsed < 0. {
                -1.
            } else if elapsed >= duration {
                1.
            } else {
                0.
            };
            if out[0] != 0. {
                out[1] = if out[0] > 0. { -amplitude } else { 0. };
                out[2] = 1.;
                continue;
            }
            out[1] = -amplitude * crate::baka_lyric_motion(elapsed, duration, 0);
            let emphasis = if amplitude == 0. || row[1] < 1_000_000. {
                0.
            } else {
                crate::baka_lyric_motion(elapsed, duration, 1)
            };
            out[2] = 1. + emphasis * 0.035 * activity;
        }
    }

    #[test]
    fn word_frames_match_original_bits_including_zero_amplitude() {
        let values = [
            f64::NEG_INFINITY,
            -2_000_000.,
            -0.,
            0.,
            f64::MIN_POSITIVE,
            500_000.,
            999_999.,
            1_000_000.,
            1_000_001.,
            2_000_000.,
            f64::MAX,
            f64::INFINITY,
            f64::NAN,
        ];
        let input: Vec<_> = values
            .iter()
            .flat_map(|&start| values.iter().flat_map(move |&duration| [start, duration]))
            .collect();
        let count = input.len() / 2;
        let mut expected = vec![0.; count * 3];
        let mut actual = expected.clone();
        for time in values {
            for amplitude in [-0., 0., 1.4, -1.4, f64::INFINITY, f64::NAN] {
                for activity in [-0., 0., 0.5, 1., f64::NAN] {
                    unsafe {
                        reference_word_frames(
                            input.as_ptr(),
                            count,
                            time,
                            amplitude,
                            activity,
                            expected.as_mut_ptr(),
                        );
                        baka_lyric_word_frames(
                            input.as_ptr(),
                            count,
                            time,
                            amplitude,
                            activity,
                            actual.as_mut_ptr(),
                        );
                    }
                    for (index, (&actual, &expected)) in actual.iter().zip(&expected).enumerate() {
                        assert!(
                            actual.to_bits() == expected.to_bits()
                                || (actual.is_nan() && expected.is_nan()),
                            "index={index} time={time} amplitude={amplitude} activity={activity}: {actual:?} != {expected:?}"
                        );
                    }
                }
            }
        }
    }

    #[test]
    #[ignore = "manual host timing; not a device benchmark"]
    fn zero_amplitude_word_frames_measurement() {
        use std::hint::black_box;
        use std::time::Instant;
        let input: Vec<_> = (0..16)
            .flat_map(|index| [index as f64 * 180_000., 1_400_000.])
            .collect();
        let mut output = vec![0.; 48];
        for amplitude in [0., 1.4] {
            let mut samples = [Vec::new(), Vec::new()];
            for sample in 0..10 {
                for slot in 0..2 {
                    let variant = (sample + slot) % 2;
                    let planner = if variant == 0 {
                        reference_word_frames
                    } else {
                        baka_lyric_word_frames
                    };
                    let started = Instant::now();
                    for _ in 0..10000 {
                        unsafe {
                            planner(
                                black_box(input.as_ptr()),
                                16,
                                black_box(1_500_000.),
                                black_box(amplitude),
                                black_box(1.),
                                output.as_mut_ptr(),
                            );
                        }
                        black_box(&output);
                    }
                    if sample >= 3 {
                        samples[variant].push(started.elapsed());
                    }
                }
            }
            for durations in &mut samples {
                durations.sort_unstable();
            }
            eprintln!(
                "10000 word frames amplitude={amplitude}: reference={:?} production={:?}",
                samples[0][3], samples[1][3]
            );
        }
    }

    fn prefix_scan_reference(input: &serde_json::Value) -> Vec<serde_json::Value> {
        let text = input["text"].as_str().unwrap_or("");
        let mut cursor = 0;
        let mut plan = Vec::new();
        for (index, word) in input["words"].as_array().into_iter().flatten().enumerate() {
            let source = word["text"].as_str().unwrap_or("");
            let (start, source) =
                if let Some(found) = text[cursor..].find(source).filter(|_| !source.is_empty()) {
                    (cursor + found, source)
                } else if let Some(found) = text[cursor..]
                    .find(source.trim())
                    .filter(|_| !source.trim().is_empty())
                {
                    (cursor + found, source.trim())
                } else {
                    continue;
                };
            let duration = word["duration"].as_f64().unwrap_or(0.).max(0.);
            let time = word["start"].as_f64().unwrap_or(0.);
            let graphemes: Vec<_> = source.graphemes(true).collect();
            let count = graphemes.len();
            let mut offset = text[..start].encode_utf16().count();
            let glyphs: Vec<_> = graphemes
                .iter()
                .enumerate()
                .map(|(index, grapheme)| {
                    let end = offset + grapheme.encode_utf16().count();
                    let begin = (duration * index as f64 / count as f64).round();
                    let finish = (duration * (index + 1) as f64 / count as f64).round();
                    let value = serde_json::json!([offset, end, time + begin, finish - begin]);
                    offset = end;
                    value
                })
                .collect();
            plan.push(serde_json::json!({"word":index,"glyphs":glyphs}));
            cursor = start + source.len();
        }
        plan
    }

    fn large_glyph_input(count: usize) -> serde_json::Value {
        serde_json::json!({
            "text": "前奏🙂 ".to_owned() + &"a\u{301}👩‍💻字 / ".repeat(count),
            "words": (0..count).map(|index| serde_json::json!({
                "text": "a\u{301}👩‍💻字", "start": index * 9001, "duration": 9001,
            })).collect::<Vec<_>>()
        })
    }

    #[test]
    fn glyph_plan_matches_prefix_scan_with_skipped_and_trimmed_words() {
        for text in ["前奏🙂 a\u{301}👩‍💻字 / 字 tail", "字字", "", " a\u{301} "] {
            let input = serde_json::json!({"text":text,"words":[
                {"text":"missing", "duration":100},
                {"text":""}, {"text":"   "},
                {"text":" a\u{301} ", "start":7, "duration":1001},
                {"text":"unmatched between valid words"},
                {"text":"👩‍💻", "start":1008, "duration":0},
                {"text":" 字 ", "start":1008, "duration":-1},
                {"text":"字", "start":1009, "duration":17},
                {"text":"tail", "start":1026}
            ]});
            assert_eq!(
                serde_json::to_vec(&glyph_plan(&input)).unwrap(),
                serde_json::to_vec(&prefix_scan_reference(&input)).unwrap()
            );
        }
        let input = large_glyph_input(1000);
        assert_eq!(glyph_plan(&input), prefix_scan_reference(&input));
    }

    #[test]
    #[ignore = "host timing comparison; run explicitly with --ignored --nocapture"]
    fn glyph_plan_prefix_scan_measurement() {
        for count in [100, 1000, 4000] {
            let input = large_glyph_input(count);
            assert_eq!(glyph_plan(&input), prefix_scan_reference(&input));
            for (label, planner) in [
                (
                    "prefix",
                    prefix_scan_reference as fn(&serde_json::Value) -> Vec<serde_json::Value>,
                ),
                ("incremental", glyph_plan),
            ] {
                let started = std::time::Instant::now();
                for _ in 0..20 {
                    std::hint::black_box(planner(std::hint::black_box(&input)));
                }
                eprintln!(
                    "glyph plan: words={count} runs=20 {label}={:?}",
                    started.elapsed()
                );
            }
        }
    }
    #[test]
    fn secondary_ink_preserves_roles_and_normalizes_base_alpha_once() {
        for primary in [0., 0.2, 0.4, 0.7, 1.] {
            let translation = baka_lyric_secondary_alpha(primary, 1., false);
            let romanization = baka_lyric_secondary_alpha(primary, 1., true);
            assert!((translation - primary * 0.7).abs() < 1e-10);
            assert!((romanization - primary * 0.6).abs() < 1e-10);
            assert!(romanization <= translation && translation <= primary);
            assert!(
                (baka_lyric_secondary_alpha(primary * 0.5, 0.5, false) * 0.5 - primary * 0.5 * 0.7)
                    .abs()
                    < 1e-10
            );
        }
        assert_eq!(baka_lyric_secondary_alpha(0., 0., false), 0.);
        assert_eq!(baka_lyric_secondary_alpha(f64::NAN, 1., false), 0.);
        assert_eq!(baka_lyric_secondary_alpha(1., f64::NAN, false), 0.);
        assert_eq!(baka_lyric_secondary_alpha(-1., 1., true), 0.);
        assert_eq!(baka_lyric_secondary_alpha(2., 1., false), 0.7);
    }
    #[test]
    fn live_mask_alpha_matches_pc_targets_and_attack_release() {
        for (scale, solid, bright, expected) in [
            (0.97, false, true, 0.2),
            (1., false, true, 1.),
            (1., false, false, 0.4),
            (1., true, true, 0.4),
            (0.985, false, true, 0.6),
            (0.75, true, false, 0.2),
            (1.1, false, true, 1.),
        ] {
            assert!(
                (baka_lyric_mask_alpha(scale, 0., -1., solid, bright) - expected).abs() < 1e-10
            );
        }
        let attack = baka_lyric_mask_alpha(1., 0.2, 0.016, false, true);
        assert!((attack - (0.2 + 0.8 * (1. - (-0.8_f64).exp()))).abs() < 1e-10);
        let release = baka_lyric_mask_alpha(0.97, 1., 0.09, true, true);
        assert!((release - (0.2 + 0.8 * (-0.63_f64).exp())).abs() < 1e-10);
        let half = baka_lyric_mask_alpha(0.97, 1., 0.045, true, true);
        assert!((baka_lyric_mask_alpha(0.97, half, 0.045, true, true) - release).abs() < 1e-10);
        assert_eq!(baka_lyric_mask_alpha(1., 0.3, 0., false, true), 0.3);
        assert_eq!(baka_lyric_mask_alpha(1., 0.9995, 0.016, false, true), 1.);
        assert_eq!(baka_lyric_mask_alpha(f64::NAN, 0., -1., false, true), 0.2);
        assert_eq!(baka_lyric_mask_alpha(1., f64::NAN, 0.016, false, true), 1.);
    }
    #[test]
    fn glyph_plan_keeps_combining_and_emoji_clusters() {
        let plan = glyph_plan(&serde_json::json!({"text":"a\u{301}👩‍💻字","words":[
            {"text":"a\u{301}👩‍💻字","start":1000,"duration":9000}]}));
        assert_eq!(
            plan[0]["glyphs"],
            serde_json::json!([
                [0, 2, 1000., 3000.],
                [2, 7, 4000., 3000.],
                [7, 8, 7000., 3000.]
            ])
        );
    }
    #[test]
    fn wrapped_rtl_masks_preserve_reading_order_and_endpoints() {
        let rows = [
            0., 100., 0., 0., 40., 20., 0., 100., 0., 0., 100., 10., 20., 70., 40., 1., 100., 40.,
        ];
        let mut out = [0.; 10];
        unsafe {
            baka_lyric_masks(rows.as_ptr(), 2, 70., out.as_mut_ptr());
        }
        assert_eq!(out[0], 1.);
        assert_eq!(out[5], 0.5);
        assert_eq!(&out[8..], &[40., 70.]);
        unsafe {
            baka_lyric_masks(rows.as_ptr(), 2, 0., out.as_mut_ptr());
        }
        assert_eq!(out[0], 0.);
        assert_eq!(out[5], 0.);
        unsafe {
            baka_lyric_masks(rows.as_ptr(), 2, 100., out.as_mut_ptr());
        }
        assert_eq!(out[0], 1.);
        assert_eq!(out[5], 1.);
        assert_eq!(progress(0., 0.), 1.);
        assert_eq!(progress(-1., 0.), 0.);
    }
}
