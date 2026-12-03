#[path = "../../baka-ffi/tests/support/requested_allocations.rs"]
mod allocations;
use baka_plugin_host::lyric_native::{Line, Word, lyricon};

// Frozen serializer before word-value ownership and admission were optimized.
mod original {
    //! Lyricon rich-line transport, derived only from decoded and repaired lyrics.
    //! Lyricon uses integer milliseconds and has no romanization-word channel.
    use super::{Line, Word};
    use serde_json::{Value, json};

    fn milliseconds(seconds: f64) -> i64 {
        if seconds.is_finite() {
            (seconds.max(0.) * 1000.).round() as i64
        } else {
            0
        }
    }

    fn words(source: &[Word], text: &str) -> Vec<Value> {
        // The central normalizes songs and rebuilds text from nonempty words.
        // QRC can leave a prefix/tail untimed. Preserve the complete text using
        // line timing in that case, rather than guessing clocks for missing text.
        if source
            .iter()
            .map(|word| word.text.as_str())
            .collect::<String>()
            != text
        {
            return Vec::new();
        }
        source
            .iter()
            .map(|word| {
                let begin = milliseconds(word.start_time);
                let end = milliseconds(word.end_time).max(begin);
                json!({"begin":begin,"end":end,"duration":end-begin,"text":word.text})
            })
            .collect()
    }

    fn aligned_right(line: &Line) -> bool {
        // Match the shared application lyric model, including repaired duet partners.
        line.is_duet || line.is_duet_partner
    }

    fn rich_line(line: &Line) -> Value {
        let begin = milliseconds(line.time);
        let end = milliseconds(line.end_time).max(begin);
        json!({
            "begin":begin,"end":end,"duration":end-begin,
            "text":line.lrc,"words":words(&line.words,&line.lrc),
            "translation":line.translation,"roma":line.romanization,
            "isAlignedRight":aligned_right(line),
        })
    }

    /// Convert both online and local native lyrics to Lyricon's RichLyricLine shape.
    /// A contained background vocal uses the latest primary's secondary channel.
    /// Keep standalone/overlapping vocals or additional backgrounds as full rows:
    /// a secondary channel cannot represent their independent line clocks or their
    /// translation/romanization. Never flatten those fields or invent word timing.
    pub fn serialize(source: &[Line]) -> Vec<Value> {
        let mut result: Vec<Value> = Vec::with_capacity(source.len());
        let mut primary: [Option<(usize, &Line)>; 2] = [None, None];
        for line in source {
            let side = usize::from(aligned_right(line));
            if line.is_bg {
                if let Some((index, parent)) = primary[side] {
                    let begin = milliseconds(line.time);
                    let end = milliseconds(line.end_time).max(begin);
                    let parent_begin = milliseconds(parent.time);
                    let parent_end = milliseconds(parent.end_time).max(parent_begin);
                    let contained = parent_begin <= begin && end <= parent_end;
                    // A single TTML word has a real clock even when the UI's
                    // has_word_timeline flag disables word-by-word highlighting.
                    let background_words = words(&line.words, &line.lrc);
                    let timed = !background_words.is_empty();
                    let same_clock = begin == parent_begin && end == parent_end;
                    let has_auxiliary = line.translation.is_some() || line.romanization.is_some();
                    if contained
                        && (timed || same_clock)
                        && !has_auxiliary
                        && result[index].get("secondary").is_none()
                        && !line.lrc.is_empty()
                    {
                        result[index]["secondary"] = json!(line.lrc);
                        result[index]["secondaryWords"] = json!(background_words);
                        continue;
                    }
                }
            } else {
                primary[side] = Some((result.len(), line));
            }
            result.push(rich_line(line));
        }
        result
    }
}

fn vocal(text: &str, start: f64, end: f64, side: usize) -> Line {
    Line {
        lrc: text.into(),
        time: start,
        end_time: end,
        is_duet: side & 1 != 0,
        is_duet_partner: side & 2 != 0,
        ..Default::default()
    }
}

fn check(source: &[Line]) {
    let expected = original::serialize(source);
    let actual = lyricon::serialize(source);
    assert_eq!(actual, expected);
    assert_eq!(
        serde_json::to_vec(&actual).unwrap(),
        serde_json::to_vec(&expected).unwrap()
    );
}

#[test]
fn background_admission_preserves_full_values_and_wire_bytes() {
    check(&[]);
    for primary_side in 0..4 {
        for bg_side in 0..4 {
            for (start, end) in [
                (1., 2.),
                (0., 4.),
                (-1., 5.),
                (3., 5.),
                (f64::NAN, f64::INFINITY),
                (2., 1.),
            ] {
                for auxiliary in 0..4 {
                    for word_mode in 0..4 {
                        let mut bg = vocal("背🙂 &声", start, end, bg_side);
                        bg.is_bg = true;
                        bg.has_word_timeline = word_mode % 2 == 0;
                        bg.words = match word_mode {
                            0 => vec![],
                            1 => vec![Word {
                                text: bg.lrc.clone(),
                                start_time: start,
                                end_time: end,
                                ..Default::default()
                            }],
                            2 => vec![
                                Word {
                                    text: "背🙂 ".into(),
                                    start_time: start,
                                    end_time: end,
                                    ..Default::default()
                                },
                                Word {
                                    text: "&声".into(),
                                    start_time: start,
                                    end_time: end,
                                    ..Default::default()
                                },
                            ],
                            _ => vec![Word {
                                text: "incomplete".into(),
                                start_time: start,
                                end_time: end,
                                ..Default::default()
                            }],
                        };
                        if auxiliary & 1 != 0 {
                            bg.translation = Some("".into());
                        }
                        if auxiliary & 2 != 0 {
                            bg.romanization = Some("reading".into());
                        }
                        let main = vocal("primary", 0., 4., primary_side);
                        check(std::slice::from_ref(&bg));
                        check(&[main.clone(), bg.clone()]);
                        // First attachment can occupy the secondary slot; an extra stays independent.
                        check(&[main.clone(), bg.clone(), bg.clone()]);
                        // Latest primary and each duet side retain independent ownership.
                        check(&[main, vocal("latest", 1., 3., 3 - primary_side), bg]);
                    }
                }
            }
        }
    }
}

#[test]
fn token_text_comparison_preserves_empty_unicode_and_unmatched_content() {
    for text in ["", "a", "ab", "a🙂b", "a b", "a\0b", "e\u{301}", "é"] {
        for tokens in [
            vec![],
            vec![""],
            vec!["a", "b"],
            vec!["a", "", "🙂", "b"],
            vec!["a ", "b"],
            vec!["a", "\0", "b"],
            vec!["e", "\u{301}"],
            vec!["é"],
        ] {
            let mut bg = vocal(text, 0., 4., 0);
            bg.is_bg = true;
            bg.words = tokens
                .iter()
                .map(|text| Word {
                    text: (*text).into(),
                    start_time: f64::NEG_INFINITY,
                    end_time: f64::MAX,
                    ..Default::default()
                })
                .collect();
            check(std::slice::from_ref(&bg));
            check(&[vocal("main", 0., 4., 0), bg]);
        }
    }
}

fn fixture(mode: &str) -> Vec<Line> {
    let mut source = Vec::new();
    for index in 0..120 {
        let time = (index * 10) as f64;
        let side = index % 2;
        source.push(vocal("primary", time, time + 4., side));
        let text = "word 🙂 ".repeat(12);
        let mut bg = vocal(&text, time + 1., time + 2., side);
        bg.is_bg = true;
        bg.words = (0..12)
            .map(|i| Word {
                text: "word 🙂 ".into(),
                start_time: time + 1. + i as f64 * 0.05,
                end_time: time + 1. + (i + 1) as f64 * 0.05,
                ..Default::default()
            })
            .collect();
        match mode {
            "auxiliary" => bg.translation = Some("translated".into()),
            "outside" => bg.end_time = time + 5.,
            "occupied" => source.push(bg.clone()),
            _ => {}
        }
        source.push(bg);
    }
    source
}

#[test]
fn word_values_are_built_once_for_attached_and_independent_backgrounds() {
    for mode in ["contained", "auxiliary", "outside", "occupied"] {
        let source = fixture(mode);
        drop(original::serialize(&source));
        drop(lyricon::serialize(&source));
        let (expected, original_bytes) = allocations::measured(|| original::serialize(&source));
        let (actual, reused_bytes) = allocations::measured(|| lyricon::serialize(&source));
        assert_eq!(actual, expected);
        assert!(
            original_bytes > reused_bytes + 120 * 12 * 32,
            "mode={mode}, original={original_bytes}, reused={reused_bytes}"
        );
        eprintln!(
            "{mode}: bytes original={original_bytes}, reused={reused_bytes}, saved={}",
            original_bytes - reused_bytes
        );
    }
}
