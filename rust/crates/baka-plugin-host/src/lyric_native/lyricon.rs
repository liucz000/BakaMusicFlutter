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
    let mut remaining = text;
    for word in source {
        let Some(rest) = remaining.strip_prefix(word.text.as_str()) else {
            return Vec::new();
        };
        remaining = rest;
    }
    if !remaining.is_empty() {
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
                let same_clock = begin == parent_begin && end == parent_end;
                let has_auxiliary = line.translation.is_some() || line.romanization.is_some();
                if contained
                    && !has_auxiliary
                    && result[index].get("secondary").is_none()
                    && !line.lrc.is_empty()
                {
                    // A single TTML word has a real clock even when the UI's
                    // has_word_timeline flag disables word-by-word highlighting.
                    // Build word values only after the other admission checks.
                    let background_words = words(&line.words, &line.lrc);
                    if !background_words.is_empty() || same_clock {
                        result[index]["secondary"] = json!(line.lrc);
                        result[index]["secondaryWords"] = Value::Array(background_words);
                        continue;
                    }
                }
            }
        } else {
            primary[side] = Some((result.len(), line));
        }
        result.push(rich_line(line));
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(text: &str, begin: f64, end: f64) -> Line {
        Line {
            lrc: text.into(),
            time: begin,
            end_time: end,
            ..Default::default()
        }
    }

    fn background(text: &str, begin: f64, end: f64) -> Line {
        Line {
            is_bg: true,
            has_word_timeline: true,
            words: vec![Word {
                text: text.into(),
                start_time: begin,
                end_time: end,
                ..Default::default()
            }],
            ..line(text, begin, end)
        }
    }

    #[test]
    fn line_and_word_clocks_are_integer_milliseconds() {
        let mut main = line("hello", 1.2346, 3.4567);
        main.has_word_timeline = true;
        main.words = vec![Word {
            text: "hello".into(),
            start_time: 1.3456,
            end_time: 2.9876,
            ..Default::default()
        }];
        main.translation = Some("translation".into());
        main.romanization = Some("roma".into());
        main.romanization_words = main.words.clone();
        main.has_romanization_word_timeline = true;
        let result = serialize(&[main]);
        assert_eq!(result[0]["begin"], 1235);
        assert_eq!(result[0]["end"], 3457);
        assert_eq!(result[0]["duration"], 2222);
        assert_eq!(
            result[0]["words"][0],
            json!({"begin":1346,"end":2988,"duration":1642,"text":"hello"})
        );
        assert_eq!(result[0]["translation"], "translation");
        assert_eq!(result[0]["roma"], "roma");
        assert!(result[0].get("romaWords").is_none());
        assert!(result[0].get("translationWords").is_none());
    }

    #[test]
    fn empty_nonfinite_negative_and_reversed_times_are_safe() {
        assert!(serialize(&[]).is_empty());
        let mut invalid = line("x", f64::NAN, f64::INFINITY);
        invalid.has_word_timeline = true;
        invalid.words = vec![Word {
            text: "x".into(),
            start_time: 2.,
            end_time: f64::NEG_INFINITY,
            ..Default::default()
        }];
        let result = serialize(&[
            invalid,
            line("negative", -1., -2.),
            line("reversed", 3., 2.),
        ]);
        assert_eq!(result[0]["begin"], 0);
        assert_eq!(result[0]["end"], 0);
        assert_eq!(result[0]["words"][0]["begin"], 2000);
        assert_eq!(result[0]["words"][0]["end"], 2000);
        assert_eq!(result[1]["duration"], 0);
        assert_eq!(result[2]["end"], 3000);
        assert!(serde_json::to_string(&result).is_ok());
    }

    #[test]
    fn duet_and_partner_alignment_match_application() {
        let mut duet = line("right", 1., 3.);
        duet.is_duet = true;
        let mut partner = line("partner", 1., 3.);
        partner.is_duet_partner = true;
        let result = serialize(&[line("left", 1., 3.), duet, partner]);
        assert_eq!(result[0]["isAlignedRight"], false);
        assert_eq!(result[1]["isAlignedRight"], true);
        assert_eq!(result[2]["isAlignedRight"], true);
    }

    #[test]
    fn contained_background_attaches_with_its_own_word_clocks() {
        let result = serialize(&[line("main", 1., 4.), background("reply", 2., 3.)]);
        assert_eq!(result.len(), 1);
        assert_eq!(result[0]["begin"], 1000);
        assert_eq!(result[0]["end"], 4000);
        assert_eq!(result[0]["secondary"], "reply");
        assert_eq!(result[0]["secondaryWords"][0]["begin"], 2000);
        assert_eq!(result[0]["secondaryWords"][0]["end"], 3000);
    }

    #[test]
    fn standalone_overlapping_and_extra_backgrounds_survive() {
        let result = serialize(&[
            background("standalone", 0., 0.5),
            line("main", 1., 4.),
            background("contained", 2., 3.),
            background("extra", 2.5, 3.5),
            background("overlapping", 3., 5.),
        ]);
        assert_eq!(result.len(), 4);
        assert_eq!(result[0]["text"], "standalone");
        assert_eq!(result[1]["secondary"], "contained");
        assert_eq!(result[2]["text"], "extra");
        assert_eq!(result[3]["text"], "overlapping");
        assert_eq!(result[3]["end"], 5000);
    }

    #[test]
    fn background_auxiliary_and_independent_untimed_clocks_survive() {
        let mut translated = background("reply", 2., 3.);
        translated.translation = Some("translated reply".into());
        translated.romanization = Some("romanized reply".into());
        let mut untimed = line("untimed", 2., 3.);
        untimed.is_bg = true;
        let result = serialize(&[line("main", 1., 4.), translated, untimed]);
        assert_eq!(result.len(), 3);
        assert_eq!(result[1]["translation"], "translated reply");
        assert_eq!(result[1]["roma"], "romanized reply");
        assert_eq!(result[2]["begin"], 2000);
        assert_eq!(result[2]["words"], json!([]));
        assert!(result[0].get("secondary").is_none());
    }

    #[test]
    fn background_attaches_only_to_matching_duet_side() {
        let mut right = line("right", 1., 4.);
        right.is_duet = true;
        let mut right_bg = background("right bg", 2., 3.);
        right_bg.is_duet = true;
        let result = serialize(&[
            line("left", 1., 4.),
            right,
            background("left bg", 2., 3.),
            right_bg,
        ]);
        assert_eq!(result.len(), 2);
        assert_eq!(result[0]["secondary"], "left bg");
        assert_eq!(result[1]["secondary"], "right bg");
    }

    #[test]
    fn identical_untimed_background_clocks_need_no_invented_words() {
        let mut bg = line("reply", 1., 4.);
        bg.is_bg = true;
        let result = serialize(&[line("main", 1., 4.), bg]);
        assert_eq!(result.len(), 1);
        assert_eq!(result[0]["secondary"], "reply");
        assert_eq!(result[0]["secondaryWords"], json!([]));
    }

    #[test]
    fn incomplete_word_text_keeps_untimed_prefix_and_tail_after_normalization() {
        let source = crate::lyric_native::parse_core("[1000,1000]word(1000,1000)tail").unwrap();
        let result = serialize(&source);
        assert_eq!(result[0]["text"], "wordtail");
        assert_eq!(result[0]["words"], json!([]));
        assert_eq!(result[0]["begin"], 1000);
        let mut prefixed = line("prefix word", 1., 3.);
        prefixed.words = vec![Word {
            text: "word".into(),
            start_time: 2.,
            end_time: 3.,
            ..Default::default()
        }];
        let result = serialize(&[prefixed]);
        assert_eq!(result[0]["text"], "prefix word");
        assert_eq!(result[0]["words"], json!([]));
        let mut bg = background("word", 2., 3.);
        bg.lrc.push_str("tail");
        let result = serialize(&[line("main", 1., 4.), bg]);
        assert_eq!(result.len(), 2);
        assert_eq!(result[1]["text"], "wordtail");
        assert_eq!(result[1]["words"], json!([]));
        assert!(result[0].get("secondary").is_none());
    }
}
