// Shared counter is test-only; no production dependency on the FFI crate.
#[path = "../../baka-ffi/tests/support/requested_allocations.rs"]
mod allocations;
use baka_plugin_host::lyric_native::{
    Line, Word,
    export::{self, Options, Part},
};

// Frozen ELRC helpers before formatting timestamps directly into their output.
mod original {
    use super::{Line, Options, Part, Word};
    fn timestamp(seconds: f64) -> String {
        // Round before splitting so 59.9996 becomes 01:00.000, not 00:59.1000.
        let ms = if seconds.is_finite() {
            (seconds.max(0.) * 1000.).round() as u64
        } else {
            0
        };
        format!("{:02}:{:02}.{:03}", ms / 60_000, ms / 1000 % 60, ms % 1000)
    }
    fn words_line(time: f64, words: &[Word], end: f64, text: &str) -> String {
        let mut out = format!("[{}]", timestamp(time));
        let timed_text: String = words.iter().map(|word| word.text.as_str()).collect();
        // QRC may contain an untimed prefix/tail. Keep it instead of silently
        // dropping punctuation or words absent from the provider's word list.
        let Some(start) = (!timed_text.is_empty())
            .then(|| text.find(&timed_text))
            .flatten()
        else {
            return format!("[{}]{}", timestamp(time), text);
        };
        let prefix = &text[..start];
        let suffix = &text[start + timed_text.len()..];
        if !prefix.is_empty() {
            out.push_str(&format!("<{}>{prefix}", timestamp(time)));
        }
        let mut last_end = end.max(time);
        for word in words {
            out.push_str(&format!("<{}>{}", timestamp(word.start_time), word.text));
            last_end = last_end.max(word.end_time).max(word.start_time);
        }
        if !suffix.is_empty() {
            out.push_str(&format!("<{}>{suffix}", timestamp(last_end)));
        }
        out.push_str(&format!("<{}>", timestamp(last_end)));
        out
    }

    pub fn format_inner(lines: &[Line], raw: &str, options: &Options, legacy: bool) -> String {
        if lines.is_empty() {
            return String::new();
        }
        let mut output = Vec::new();
        if options.with_timestamp {
            for key in ["ti", "ar", "al", "by"] {
                let prefix = format!("[{key}:");
                if let Some(value) = raw
                    .lines()
                    .map(str::trim)
                    .find(|s| s.starts_with(&prefix) && s.ends_with(']'))
                {
                    output.push(value.to_owned());
                }
            }
            // Native parsing already applies offset to line AND word times. Exporting
            // the source offset again would shift lyrics twice when read by a player.
            if !output.is_empty() {
                output.push(String::new());
            }
        }
        let mut order = Vec::new();
        for part in &options.order {
            if !order.contains(part) {
                order.push(*part);
            }
        }
        let content_start = output.len();
        for line in lines {
            for part in &order {
                let (text, words, timed) = match part {
                    Part::Original => (line.lrc.as_str(), &line.words, line.has_word_timeline),
                    Part::Translation => (
                        line.translation.as_deref().unwrap_or(""),
                        &line.words,
                        false,
                    ),
                    Part::Romanization => (
                        line.romanization.as_deref().unwrap_or(""),
                        &line.romanization_words,
                        line.has_romanization_word_timeline,
                    ),
                };
                if text.trim().is_empty() {
                    if legacy && *part == Part::Original && options.with_timestamp {
                        output.push(format!("[{}]", timestamp(line.time)));
                    }
                    continue;
                }
                let word_by_word = match part {
                    Part::Romanization => options.romanization_word_by_word,
                    _ => options.word_by_word,
                };
                let enhanced = word_by_word && timed && !words.is_empty();
                output.push(if !options.with_timestamp {
                    text.to_owned()
                } else if enhanced {
                    words_line(line.time, words, line.end_time, text)
                } else {
                    format!("[{}]{}", timestamp(line.time), text)
                });
            }
        }
        if !legacy && output.len() == content_start {
            String::new()
        } else {
            output.join("\n").trim().to_owned()
        }
    }
}

fn fixture(count: usize) -> Vec<Line> {
    (0..count)
        .map(|index| {
            let time = index as f64 * 3.;
            let words: Vec<_> = (0..12)
                .map(|word| Word {
                    text: "word ".into(),
                    start_time: time + word as f64 * 0.2,
                    end_time: time + (word + 1) as f64 * 0.2,
                    ..Default::default()
                })
                .collect();
            Line {
                time,
                end_time: time + 2.4,
                lrc: format!("({})", "word ".repeat(12)),
                translation: Some("Translated".into()),
                romanization: Some("word ".repeat(12)),
                romanization_words: words.clone(),
                words,
                has_word_timeline: true,
                has_romanization_word_timeline: true,
                ..Default::default()
            }
        })
        .collect()
}

#[test]
fn clock_edges_and_unmatched_words_preserve_exported_bytes() {
    let clocks = [
        f64::NAN,
        f64::NEG_INFINITY,
        f64::INFINITY,
        -1.,
        -0.,
        0.,
        0.00049,
        0.0005,
        1.013,
        59.9994,
        59.9996,
        3599.9996,
        86400.,
        1e30,
        f64::MAX,
    ];
    for time in clocks {
        for text in [
            "",
            " \t",
            "前🙂word 尾",
            "word word ",
            "unmatched",
            "\nword \n",
        ] {
            for words in [
                vec![],
                vec![Word {
                    text: "word ".into(),
                    start_time: time,
                    end_time: time + 1.,
                    ..Default::default()
                }],
                vec![Word {
                    text: "".into(),
                    start_time: time,
                    ..Default::default()
                }],
                vec![
                    Word {
                        text: "word ".into(),
                        start_time: time,
                        end_time: time - 1.,
                        ..Default::default()
                    },
                    Word {
                        text: "word ".into(),
                        start_time: time + 1.,
                        end_time: time + 2.,
                        ..Default::default()
                    },
                ],
            ] {
                let line = Line {
                    time,
                    end_time: time + 3.,
                    lrc: text.into(),
                    words,
                    has_word_timeline: true,
                    ..Default::default()
                };
                for legacy in [false, true] {
                    let lines = std::slice::from_ref(&line);
                    let options = Options::default();
                    let expected = original::format_inner(
                        lines,
                        "[ti:Fixture]\n[offset:500]",
                        &options,
                        legacy,
                    );
                    let actual = if legacy {
                        export::format(lines, "[ti:Fixture]\n[offset:500]", &options)
                    } else {
                        export::format_embedded(lines, "[ti:Fixture]\n[offset:500]", &options)
                    };
                    assert_eq!(
                        actual, expected,
                        "clock={time:?}, text={text:?}, legacy={legacy}"
                    );
                }
            }
        }
    }
}

#[test]
fn selections_timing_and_metadata_match_original_serializer() {
    use Part::{Original as O, Romanization as R, Translation as T};
    let mut lines = fixture(3);
    lines.push(Line {
        time: 10.,
        ..Default::default()
    });
    lines[1].words[0].text = "unmatched".into();
    lines[2].translation = Some(" \t ".into());
    for order in [
        vec![],
        vec![O],
        vec![T],
        vec![R],
        vec![O, T, R],
        vec![O, R, T],
        vec![T, O, R],
        vec![T, R, O],
        vec![R, O, T],
        vec![R, T, O],
        vec![O, O, T, R, R],
    ] {
        for word_by_word in [false, true] {
            for romanization_word_by_word in [false, true] {
                for with_timestamp in [false, true] {
                    let options = Options {
                        order: order.clone(),
                        word_by_word,
                        romanization_word_by_word,
                        with_timestamp,
                    };
                    for raw in [
                        "",
                        "[ti:Song]\r\n[ar:Artist]\n[offset:500]\n[by:Author]",
                        " [ti:First] \n[ti:Second]\n[al:Album]\n[00:01.00]Ignored",
                    ] {
                        assert_eq!(
                            export::format(&lines, raw, &options),
                            original::format_inner(&lines, raw, &options, true)
                        );
                        assert_eq!(
                            export::format_embedded(&lines, raw, &options),
                            original::format_inner(&lines, raw, &options, false)
                        );
                        assert_eq!(
                            export::format_embedded(&[], raw, &options),
                            original::format_inner(&[], raw, &options, false)
                        );
                    }
                }
            }
        }
    }
}

#[test]
fn direct_timestamp_writes_reduce_enhanced_export_allocations() {
    let lines = fixture(120);
    let raw = "[ti:Fixture]\n[ar:Singer]";
    let options = Options::default();
    for legacy in [false, true] {
        let candidate = || {
            if legacy {
                export::format(&lines, raw, &options)
            } else {
                export::format_embedded(&lines, raw, &options)
            }
        };
        let reference = || original::format_inner(&lines, raw, &options, legacy);
        drop(reference());
        drop(candidate());
        let (expected, original_bytes) = allocations::measured(reference);
        let (actual, direct_bytes) = allocations::measured(candidate);
        assert_eq!(actual, expected);
        assert!(
            original_bytes > direct_bytes + 120 * 24 * 8,
            "original={original_bytes}, direct={direct_bytes}"
        );
        eprintln!(
            "legacy={legacy}: requested bytes original={original_bytes}, direct={direct_bytes}, saved={}",
            original_bytes - direct_bytes
        );
    }
}
