//! Download serializer ported from BakaMusic common/download-postprocess.ts.
//! Input is the decoded, repaired native model, never plugin ciphertext.
use super::{Line, Word};
use std::fmt::{self, Write as _};

/// Shared admission limit for a complete embedded document, including XML markup.
pub const EMBEDDED_LYRIC_BYTE_LIMIT: usize = super::DOCUMENT_BYTE_LIMIT;

/// Plain original-line LRC for system players, without word tags or duplicate
/// secondary-language timestamps. The repaired native model is the authority.
pub fn system_lrc(lines: &[Line]) -> String {
    // Origin Player treats any fractional integer <= 99 as hundredths, even
    // when the source has three digits (".013" becomes 130 ms). Emit exactly
    // two digits, rounding before splitting so minute carries stay valid.
    lines
        .iter()
        .map(|line| {
            let cs = if line.time.is_finite() {
                (line.time.max(0.) * 100.).round() as u64
            } else {
                0
            };
            format!(
                "[{:02}:{:02}.{:02}]{}",
                cs / 6000,
                cs / 100 % 60,
                cs % 100,
                line.lrc
            )
        })
        .collect::<Vec<_>>()
        .join("\n")
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Part {
    Original,
    Translation,
    Romanization,
}

pub struct Options {
    pub order: Vec<Part>,
    pub word_by_word: bool,
    pub romanization_word_by_word: bool,
    pub with_timestamp: bool,
}
impl Default for Options {
    fn default() -> Self {
        Self {
            order: vec![Part::Romanization, Part::Original, Part::Translation],
            word_by_word: true,
            romanization_word_by_word: true,
            with_timestamp: true,
        }
    }
}

struct Timestamp(u64);

impl fmt::Display for Timestamp {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        let ms = self.0;
        write!(
            formatter,
            "{:02}:{:02}.{:03}",
            ms / 60_000,
            ms / 1000 % 60,
            ms % 1000
        )
    }
}

fn timestamp(seconds: f64) -> Timestamp {
    // Round before splitting so 59.9996 becomes 01:00.000, not 00:59.1000.
    let ms = if seconds.is_finite() {
        (seconds.max(0.) * 1000.).round() as u64
    } else {
        0
    };
    Timestamp(ms)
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
        out.push_str(text);
        return out;
    };
    let prefix = &text[..start];
    let suffix = &text[start + timed_text.len()..];
    if !prefix.is_empty() {
        write!(out, "<{}>{prefix}", timestamp(time)).unwrap();
    }
    let mut last_end = end.max(time);
    for word in words {
        write!(out, "<{}>{}", timestamp(word.start_time), word.text).unwrap();
        last_end = last_end.max(word.end_time).max(word.start_time);
    }
    if !suffix.is_empty() {
        write!(out, "<{}>{suffix}", timestamp(last_end)).unwrap();
    }
    write!(out, "<{}>", timestamp(last_end)).unwrap();
    out
}

pub fn format(lines: &[Line], raw: &str, options: &Options) -> String {
    format_inner(lines, raw, options, true)
}

/// Explicit embedded selections omit unavailable content, including blank
/// original lines. Metadata alone must never produce an embedded lyric tag.
pub fn format_embedded(lines: &[Line], raw: &str, options: &Options) -> String {
    format_inner(lines, raw, options, false)
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum EmbeddedFormat {
    #[default]
    Elrc,
    ComplexTtml,
    Ttml,
}

/// Decide from the selected repaired content, never the source file format.
pub fn format_embedded_with_strategy(
    lines: &[Line],
    raw: &str,
    options: &Options,
    strategy: EmbeddedFormat,
) -> String {
    if strategy == EmbeddedFormat::Ttml
        || (strategy == EmbeddedFormat::ComplexTtml && embedded_requires_ttml(lines, options))
    {
        format_embedded_document(lines, raw, options)
    } else {
        format_embedded(lines, raw, options)
    }
}

fn embedded_requires_ttml(lines: &[Line], options: &Options) -> bool {
    let mut intervals = Vec::new();
    for line in lines {
        let selected: Vec<_> = options
            .order
            .iter()
            .copied()
            .filter(|part| !document_part(line, *part).0.trim().is_empty())
            .collect();
        if selected.is_empty() {
            continue;
        }
        if line.is_bg || line.is_duet || line.is_duet_partner {
            return true;
        }
        if !options.with_timestamp {
            continue;
        }
        intervals.push((milliseconds(line.time), milliseconds(line.end_time)));
        // The automatic policy preserves complex vocal layout, not every TTML
        // feature. Ordinary word/romanization clocks, gaps, ruby and token
        // readings use the existing ELRC projection. Full TTML is explicit.
    }
    // Whole-line translation/romanization shares its vocal's interval; it is
    // never counted as a second singer. Sorting avoids relying on input order.
    intervals.sort_unstable();
    let mut previous_end = 0;
    for (start, end) in intervals {
        if start < previous_end {
            return true;
        }
        previous_end = previous_end.max(end);
    }
    false
}

/// Semantic TTML for embedded lyrics. Original text is the primary vocal when
/// selected and available; otherwise the first available selected part becomes
/// the primary text, so translation-only/romanization-only exports still play.
/// The independent LRC serializers above deliberately retain their old contract.
pub fn format_embedded_document(lines: &[Line], _raw: &str, options: &Options) -> String {
    let mut order = Vec::new();
    for part in &options.order {
        if !order.contains(part) {
            order.push(*part);
        }
    }
    let mut paragraphs = String::new();
    for line in lines {
        let selected: Vec<_> = order
            .iter()
            .copied()
            .filter(|part| !document_part(line, *part).0.trim().is_empty())
            .collect();
        let Some(primary) = selected
            .iter()
            .find(|part| **part == Part::Original)
            .or_else(|| selected.first())
        else {
            continue;
        };
        paragraphs.push_str("<p");
        document_times(
            &mut paragraphs,
            line.time,
            line.end_time,
            options.with_timestamp,
        );
        paragraphs.push_str(if line.is_duet {
            " ttm:agent=\"v2\""
        } else {
            " ttm:agent=\"v1\""
        });
        let roles: Vec<_> = [
            (line.is_bg, "x-bg"),
            (line.is_duet_partner, "x-duet-partner"),
            (line.has_singer_label, "x-singer-label"),
        ]
        .into_iter()
        .filter_map(|(enabled, role)| enabled.then_some(role))
        .collect();
        if !roles.is_empty() {
            paragraphs.push_str(&format!(" ttm:role=\"{}\"", roles.join(" ")));
        }
        paragraphs.push('>');
        for part in &selected {
            paragraphs.push_str("<span");
            if part != primary {
                paragraphs.push_str(match part {
                    Part::Translation => " ttm:role=\"x-translation\"",
                    Part::Romanization => " ttm:role=\"x-roman\"",
                    Part::Original => unreachable!(),
                });
            }
            paragraphs.push('>');
            let (text, words, timed) = document_part(line, *part);
            let word_mode = match part {
                Part::Romanization => options.romanization_word_by_word,
                _ => options.word_by_word,
            };
            document_text(
                &mut paragraphs,
                text,
                words,
                options.with_timestamp && word_mode && timed,
                order.contains(&Part::Romanization) && options.romanization_word_by_word,
            );
            paragraphs.push_str("</span>");
        }
        paragraphs.push_str("</p>\n");
    }
    if paragraphs.is_empty() {
        return String::new();
    }
    format!(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<tt xmlns=\"http://www.w3.org/ns/ttml\" xmlns:ttm=\"http://www.w3.org/ns/ttml#metadata\" xmlns:tts=\"http://www.w3.org/ns/ttml#styling\" xml:space=\"preserve\"><head><metadata><ttm:agent xml:id=\"v1\" type=\"person\"/><ttm:agent xml:id=\"v2\" type=\"person\"/></metadata></head><body><div>\n{paragraphs}</div></body></tt>"
    )
}

fn document_part(line: &Line, part: Part) -> (&str, &[Word], bool) {
    match part {
        Part::Original => (&line.lrc, &line.words, line.has_word_timeline),
        Part::Translation => (line.translation.as_deref().unwrap_or(""), &[], false),
        Part::Romanization => (
            line.romanization.as_deref().unwrap_or(""),
            &line.romanization_words,
            line.has_romanization_word_timeline,
        ),
    }
}

fn document_escape(out: &mut String, text: &str) {
    for c in text.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&apos;"),
            // XML 1.0 cannot represent these control characters.
            c if c < ' ' && !matches!(c, '\n' | '\r' | '\t') => {}
            c => out.push(c),
        }
    }
}

fn document_times(out: &mut String, start: f64, end: f64, enabled: bool) {
    if enabled {
        out.push_str(&format!(
            " begin=\"{}ms\" end=\"{}ms\"",
            milliseconds(start),
            milliseconds(end).max(milliseconds(start))
        ));
    }
}

fn milliseconds(time: f64) -> u64 {
    if time.is_finite() {
        (time.max(0.) * 1000.).round() as u64
    } else {
        0
    }
}

fn document_text(out: &mut String, text: &str, words: &[Word], timed: bool, roman: bool) {
    // Match each token separately: punctuation and untimed prefixes, inter-word
    // text and suffixes must survive without inventing a timing for that text.
    let mut cursor = 0;
    let mut positions = Vec::new();
    if timed {
        for word in words {
            let Some(offset) = (!word.text.is_empty())
                .then(|| text[cursor..].find(&word.text))
                .flatten()
            else {
                positions.clear();
                break;
            };
            let start = cursor + offset;
            cursor = start + word.text.len();
            positions.push((start, cursor));
        }
    }
    if positions.len() != words.len() || positions.is_empty() {
        document_escape(out, text);
        return;
    }
    cursor = 0;
    for (word, (start, end)) in words.iter().zip(positions) {
        document_escape(out, &text[cursor..start]);
        document_word(out, word, roman);
        cursor = end;
    }
    document_escape(out, &text[cursor..]);
}

fn document_word(out: &mut String, word: &Word, roman: bool) {
    out.push_str("<span");
    document_times(out, word.start_time, word.end_time, true);
    if !word.ruby.is_empty() {
        out.push_str(" tts:ruby=\"container\"");
    }
    out.push('>');
    if word.ruby.is_empty() {
        document_escape(out, &word.text);
    } else {
        out.push_str("<span tts:ruby=\"base\">");
        document_escape(out, &word.text);
        out.push_str("</span>");
        for ruby in &word.ruby {
            out.push_str("<span tts:ruby=\"text\"");
            document_times(out, ruby.start_time, ruby.end_time, true);
            out.push('>');
            document_escape(out, &ruby.text);
            out.push_str("</span>");
        }
    }
    if roman && let Some(text) = &word.roman_word {
        out.push_str("<span ttm:role=\"x-roman\">");
        document_escape(out, text);
        out.push_str("</span>");
    }
    out.push_str("</span>");
}

fn format_inner(lines: &[Line], raw: &str, options: &Options, legacy: bool) -> String {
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::lyric_native::{parse, parse_core};

    fn rich_line() -> Line {
        Line {
            time: 1.,
            end_time: 2.,
            lrc: "Original".into(),
            translation: Some("Translation".into()),
            romanization: Some("Romanization".into()),
            words: vec![Word {
                text: "Original".into(),
                start_time: 1.1,
                end_time: 2.,
                ..Default::default()
            }],
            romanization_words: vec![Word {
                text: "Romanization".into(),
                start_time: 1.2,
                end_time: 2.,
                ..Default::default()
            }],
            has_word_timeline: true,
            has_romanization_word_timeline: true,
            ..Default::default()
        }
    }

    fn timed_word(text: &str, start: f64, end: f64) -> Word {
        Word {
            text: text.into(),
            start_time: start,
            end_time: end,
            duration: end - start,
            ..Default::default()
        }
    }

    #[test]
    fn embedded_strategy_defaults_to_elrc_and_does_not_classify_by_source() {
        let raw = "<tt xmlns=\"http://www.w3.org/ns/ttml\"><body><div><p begin=\"1s\" end=\"2s\">Ordinary<span role=\"x-translation\">Translation</span></p><p begin=\"3s\" end=\"4s\">Next</p></div></body></tt>";
        let lines = parse_core(raw).unwrap();
        assert_eq!(EmbeddedFormat::default(), EmbeddedFormat::Elrc);
        for strategy in [EmbeddedFormat::Elrc, EmbeddedFormat::ComplexTtml] {
            let output = format_embedded_with_strategy(&lines, raw, &Options::default(), strategy);
            assert!(output.starts_with("[00:01.000]"), "{output}");
            assert!(output.contains("Ordinary"));
        }
        assert!(
            format_embedded_with_strategy(&lines, raw, &Options::default(), EmbeddedFormat::Ttml)
                .starts_with("<?xml")
        );
        // Normal ELRC endpoints inferred from the next word are representable.
        let lines =
            parse_core("[00:01.000]<00:01.000>A<00:02.000>B<00:03.000>\n[00:04.000]Next").unwrap();
        assert!(!embedded_requires_ttml(&lines, &Options::default()));
        assert!(!embedded_requires_ttml(&[rich_line()], &Options::default()));
    }

    #[test]
    fn auto_keeps_ordinary_original_romanization_timing_combinations_in_elrc() {
        let mut line = rich_line();
        line.end_time = 4.;
        line.lrc = "AB".into();
        line.words = vec![timed_word("A", 1., 1.3), timed_word("B", 1.5, 2.5)];
        line.words[0].roman_word = Some("aa".into());
        line.words[0].ruby = vec![timed_word("a", 1.1, 1.2)];
        line.romanization = Some("aa bb".into());
        line.romanization_words = vec![
            timed_word("aa ", 1.1, 1.4),
            timed_word("bb", 1.7, 2.7),
        ];
        for original in [false, true] {
            for romanization in [false, true] {
                let options = Options {
                    order: vec![Part::Original, Part::Romanization, Part::Translation],
                    word_by_word: original,
                    romanization_word_by_word: romanization,
                    ..Default::default()
                };
                let output = format_embedded_with_strategy(
                    &[line.clone()], "", &options, EmbeddedFormat::ComplexTtml,
                );
                assert!(output.starts_with("["), "original={original}, romanization={romanization}: {output}");
                let rows: Vec<_> = output.lines().collect();
                assert_eq!(rows.len(), 3);
                assert_eq!(rows[0].contains("<00:"), original);
                assert_eq!(rows[1].contains("<00:"), romanization);
                assert!(rows[2].contains("Translation"));
                if original { assert!(rows[0].contains("<00:01.500>B")); }
                if romanization { assert!(rows[1].contains("<00:01.700>bb")); }
            }
        }
    }

    #[test]
    fn embedded_auto_preserves_vocals_and_independent_overlaps() {
        for role in 0..3 {
            let mut line = rich_line();
            match role {
                0 => line.is_bg = true,
                1 => line.is_duet = true,
                _ => line.is_duet_partner = true,
            }
            assert!(embedded_requires_ttml(&[line.clone()], &Options::default()));
            assert!(
                format_embedded_with_strategy(
                    &[line.clone()],
                    "",
                    &Options::default(),
                    EmbeddedFormat::ComplexTtml
                )
                .starts_with("<?xml")
            );
            assert!(
                !format_embedded_with_strategy(
                    &[line],
                    "",
                    &Options::default(),
                    EmbeddedFormat::Elrc
                )
                .starts_with("<?xml")
            );
        }
        let main = Line {
            time: 1.,
            end_time: 6.,
            lrc: "Main vocal".into(),
            ..Default::default()
        };
        let overlap = Line {
            time: 3.,
            end_time: 4.,
            lrc: "Independent vocal".into(),
            ..Default::default()
        };
        assert!(embedded_requires_ttml(
            &[overlap, main],
            &Options::default()
        ));
        let missing = Line {
            time: 1.,
            end_time: 9.,
            translation: Some("Only translation".into()),
            is_bg: true,
            ..Default::default()
        };
        let options = Options {
            order: vec![Part::Original],
            ..Default::default()
        };
        assert!(!embedded_requires_ttml(&[missing], &options));
    }

    #[test]
    fn embedded_auto_does_not_promote_auxiliary_word_metadata() {
        let original_only = Options {
            order: vec![Part::Original],
            ..Default::default()
        };
        let mut line = rich_line();
        line.romanization = Some("roma text".into());
        line.romanization_words = vec![timed_word("roma ", 1., 1.2), timed_word("text", 1.5, 2.)];
        assert!(!embedded_requires_ttml(&[line.clone()], &Options::default()));
        assert!(!embedded_requires_ttml(&[line.clone()], &original_only));
        let disabled = Options {
            romanization_word_by_word: false,
            ..Default::default()
        };
        assert!(!embedded_requires_ttml(&[line.clone()], &disabled));
        line.romanization_words.clear();
        line.has_romanization_word_timeline = false;
        line.words[0].roman_word = Some("reading".into());
        assert!(!embedded_requires_ttml(&[line.clone()], &Options::default()));
        assert!(!embedded_requires_ttml(&[line.clone()], &original_only));
        assert!(!embedded_requires_ttml(&[line.clone()], &disabled));
        line.words[0].ruby = vec![timed_word("ruby", 1.1, 2.)];
        assert!(!embedded_requires_ttml(&[line.clone()], &original_only));
        line.has_singer_label = true;
        assert!(!embedded_requires_ttml(&[line.clone()], &original_only));
        let translation_only = Options {
            order: vec![Part::Translation],
            ..Default::default()
        };
        assert!(!embedded_requires_ttml(&[line.clone()], &translation_only));
        let no_words = Options {
            word_by_word: false,
            ..original_only
        };
        assert!(!embedded_requires_ttml(&[line], &no_words));
    }

    #[test]
    fn embedded_auto_keeps_word_gaps_overlaps_and_unmatched_text_in_elrc() {
        for (first_end, second_start) in [(1.2, 1.5), (1.7, 1.5)] {
            let line = Line {
                time: 1.,
                end_time: 2.,
                lrc: "AB".into(),
                has_word_timeline: true,
                words: vec![
                    timed_word("A", 1., first_end),
                    timed_word("B", second_start, 2.),
                ],
                ..Default::default()
            };
            assert!(!embedded_requires_ttml(&[line], &Options::default()));
        }
        let mut line = rich_line();
        line.words[0].end_time = 1.9;
        assert!(!embedded_requires_ttml(&[line.clone()], &Options::default()));
        line.words = vec![timed_word("Ori", 1., 1.5), timed_word("ginal", 1.5, 2.)];
        line.lrc = "Ori untimed ginal".into();
        assert!(!embedded_requires_ttml(&[line.clone()], &Options::default()));
        let output = format_embedded_with_strategy(
            &[line], "", &Options::default(), EmbeddedFormat::ComplexTtml,
        );
        assert!(output.contains("Ori untimed ginal"));
        assert!(!output.contains("<tt "));
    }

    #[test]
    fn embedded_document_roundtrips_parallel_vocals_and_independent_word_gaps() {
        let mut main = rich_line();
        main.time = 1.;
        main.end_time = 6.;
        main.lrc = "(A& B<!)".into();
        main.words = vec![timed_word("A&", 1.1, 1.4), timed_word("B<", 3.2, 4.1)];
        main.words[0].roman_word = Some("aa".into());
        main.words[1].roman_word = Some("bee".into());
        main.romanization = Some("aa bee".into());
        main.romanization_words = vec![timed_word("aa", 1.2, 1.3), timed_word(" bee", 4.3, 5.7)];
        main.translation = Some("\"<&' translation".into());
        main.is_duet = true;
        main.is_duet_partner = true;
        main.has_singer_label = true;
        let background = Line {
            time: 1.,
            end_time: 3.,
            lrc: "(parallel background)".into(),
            is_bg: true,
            ..Default::default()
        };
        let line_only = Line {
            time: 7.,
            end_time: 8.,
            lrc: "Line only".into(),
            ..Default::default()
        };
        let output = format_embedded_document(
            &[main.clone(), background.clone(), line_only],
            "[offset:500]",
            &Options::default(),
        );
        assert!(output.contains("xmlns=\"http://www.w3.org/ns/ttml\""));
        assert!(output.contains("begin=\"1100ms\" end=\"1400ms\""));
        assert!(output.contains("begin=\"4300ms\" end=\"5700ms\""));
        assert!(output.contains("&quot;&lt;&amp;&apos; translation"));
        let parsed = parse_core(&output).unwrap();
        assert_eq!(parsed.len(), 3);
        let actual = &parsed[0];
        assert_eq!(actual.lrc, main.lrc);
        assert_eq!(actual.time, main.time);
        assert_eq!(actual.end_time, main.end_time);
        assert_eq!(actual.translation, main.translation);
        assert_eq!(actual.romanization, main.romanization);
        assert_eq!(actual.romanization_words[0].end_time, 1.3);
        assert_eq!(actual.romanization_words[1].start_time, 4.3);
        assert!(actual.has_romanization_word_timeline);
        assert!(actual.has_word_timeline);
        assert!(actual.is_duet);
        assert!(actual.is_duet_partner);
        assert!(actual.has_singer_label);
        assert_eq!(actual.words[0].text, "A& ");
        assert_eq!(actual.words[0].roman_word.as_deref(), Some("aa"));
        assert_eq!(actual.words[1].start_time, 3.2);
        assert_eq!(actual.words[1].end_time, 4.1);
        assert_eq!(parsed[1].lrc, background.lrc);
        assert!(parsed[1].is_bg);
        assert!(!parsed[1].is_duet);
        assert!(!parsed[1].has_word_timeline);
        assert!(!parsed[2].has_word_timeline);
    }

    #[test]
    fn embedded_document_preserves_ruby_base_and_reading_timing() {
        let mut line = rich_line();
        line.lrc = "愛".into();
        line.words = vec![timed_word("愛", 1.1, 2.)];
        line.words[0].ruby = vec![timed_word("あ", 1.2, 1.5), timed_word("い", 1.6, 1.9)];
        let output = format_embedded_document(&[line], "", &Options::default());
        assert!(output.contains("tts:ruby=\"container\""));
        let parsed = parse_core(&output).unwrap();
        assert_eq!(parsed[0].lrc, "愛");
        assert_eq!(parsed[0].words[0].start_time, 1.1);
        assert_eq!(parsed[0].words[0].end_time, 2.);
        assert_eq!(parsed[0].words[0].ruby[0].text, "あ");
        assert_eq!(parsed[0].words[0].ruby[1].start_time, 1.6);
    }

    #[test]
    fn embedded_document_preserves_word_only_romanization_when_selected() {
        let mut line = rich_line();
        line.romanization = None;
        line.romanization_words.clear();
        line.has_romanization_word_timeline = false;
        line.words[0].roman_word = Some("word-only reading".into());
        for selected in [false, true] {
            for timed in [false, true] {
                let mut order = vec![Part::Original];
                if selected {
                    order.push(Part::Romanization);
                }
                let options = Options {
                    order,
                    romanization_word_by_word: timed,
                    ..Default::default()
                };
                let output = format_embedded_document(&[line.clone()], "", &options);
                let parsed = parse_core(&output).unwrap();
                assert_eq!(parsed[0].lrc, "Original");
                assert_eq!(
                    parsed[0].words[0].roman_word.as_deref(),
                    (selected && timed).then_some("word-only reading")
                );
                assert!(parsed[0].romanization.is_none());
                assert!(parsed[0].romanization_words.is_empty());
            }
        }
    }

    #[test]
    fn embedded_document_selectors_order_promotion_and_timing_switches() {
        for original_timing in [false, true] {
            for roman_timing in [false, true] {
                let options = Options {
                    order: vec![Part::Translation, Part::Romanization, Part::Original],
                    word_by_word: original_timing,
                    romanization_word_by_word: roman_timing,
                    ..Default::default()
                };
                let output = format_embedded_document(&[rich_line()], "", &options);
                assert!(output.find("Translation").unwrap() < output.find("Romanization").unwrap());
                assert!(output.find("Romanization").unwrap() < output.find("Original").unwrap());
                let parsed = parse_core(&output).unwrap();
                assert_eq!(parsed[0].lrc, "Original");
                assert_eq!(parsed[0].has_word_timeline, original_timing);
                assert_eq!(parsed[0].has_romanization_word_timeline, roman_timing);
            }
        }
        for part in [Part::Original, Part::Translation, Part::Romanization] {
            let options = Options {
                order: vec![part, part],
                ..Default::default()
            };
            let output = format_embedded_document(&[rich_line()], "", &options);
            let parsed = parse_core(&output).unwrap();
            assert_eq!(parsed.len(), 1);
            assert_eq!(
                parsed[0].lrc,
                match part {
                    Part::Original => "Original",
                    Part::Translation => "Translation",
                    Part::Romanization => "Romanization",
                }
            );
            assert!(parsed[0].translation.is_none());
            assert!(parsed[0].romanization.is_none());
            assert_eq!(
                format_embedded_document(&[Line::default()], "[ti:Song]", &options),
                ""
            );
        }
        let options = Options {
            with_timestamp: false,
            ..Default::default()
        };
        let output = format_embedded_document(&[rich_line()], "", &options);
        assert!(!output.contains("begin="));
        assert!(!output.contains("end="));
        assert_eq!(parse_core(&output).unwrap()[0].lrc, "Original");
        assert_eq!(
            format_embedded_document(
                &[rich_line()],
                "",
                &Options {
                    order: vec![],
                    ..Default::default()
                }
            ),
            ""
        );
    }

    #[test]
    fn embedded_document_all_subsets_preserve_primary_and_secondary_roles() {
        for permutation in [
            [Part::Original, Part::Translation, Part::Romanization],
            [Part::Original, Part::Romanization, Part::Translation],
            [Part::Translation, Part::Original, Part::Romanization],
            [Part::Translation, Part::Romanization, Part::Original],
            [Part::Romanization, Part::Original, Part::Translation],
            [Part::Romanization, Part::Translation, Part::Original],
        ] {
            for mask in 1..8 {
                let order: Vec<_> = permutation
                    .iter()
                    .enumerate()
                    .filter(|(index, _)| mask & (1 << index) != 0)
                    .map(|(_, part)| *part)
                    .collect();
                let primary = if order.contains(&Part::Original) {
                    Part::Original
                } else {
                    order[0]
                };
                let options = Options {
                    order: order.clone(),
                    ..Default::default()
                };
                let output = format_embedded_document(&[rich_line()], "", &options);
                let parsed = parse_core(&output).unwrap();
                assert_eq!(parsed.len(), 1, "{order:?}");
                assert_eq!(
                    parsed[0].lrc,
                    document_part(&rich_line(), primary).0,
                    "{order:?}"
                );
                for (part, field) in [
                    (Part::Translation, parsed[0].translation.as_deref()),
                    (Part::Romanization, parsed[0].romanization.as_deref()),
                ] {
                    let expected = if order.contains(&part) && primary != part {
                        Some(match part {
                            Part::Translation => "Translation",
                            _ => "Romanization",
                        })
                    } else {
                        None
                    };
                    assert_eq!(field, expected, "{order:?}");
                }
                let offsets: Vec<_> = order
                    .iter()
                    .map(|part| output.find(document_part(&rich_line(), *part).0).unwrap())
                    .collect();
                assert!(
                    offsets.windows(2).all(|pair| pair[0] < pair[1]),
                    "{order:?}"
                );
            }
        }
    }

    #[test]
    fn every_content_subset_and_order_is_preserved() {
        for permutation in [
            [Part::Original, Part::Translation, Part::Romanization],
            [Part::Original, Part::Romanization, Part::Translation],
            [Part::Translation, Part::Original, Part::Romanization],
            [Part::Translation, Part::Romanization, Part::Original],
            [Part::Romanization, Part::Original, Part::Translation],
            [Part::Romanization, Part::Translation, Part::Original],
        ] {
            for mask in 1..8 {
                let order: Vec<_> = permutation
                    .iter()
                    .enumerate()
                    .filter(|(i, _)| mask & (1 << i) != 0)
                    .map(|(_, part)| *part)
                    .collect();
                let expected = order
                    .iter()
                    .map(|part| {
                        format!(
                            "[00:01.000]{}",
                            match part {
                                Part::Original => "Original",
                                Part::Translation => "Translation",
                                Part::Romanization => "Romanization",
                            }
                        )
                    })
                    .collect::<Vec<_>>()
                    .join("\n");
                let options = Options {
                    order,
                    word_by_word: false,
                    romanization_word_by_word: false,
                    ..Default::default()
                };
                assert_eq!(format_embedded(&[rich_line()], "", &options), expected);
            }
        }
    }

    #[test]
    fn original_and_romanization_timings_are_independent() {
        for original in [false, true] {
            for romanization in [false, true] {
                let options = Options {
                    order: vec![Part::Original, Part::Translation, Part::Romanization],
                    word_by_word: original,
                    romanization_word_by_word: romanization,
                    ..Default::default()
                };
                let output = format_embedded(&[rich_line()], "", &options);
                let rows: Vec<_> = output.lines().collect();
                assert_eq!(rows[0].contains('<'), original);
                assert!(!rows[1].contains('<'));
                assert_eq!(rows[2].contains('<'), romanization);
            }
        }
    }

    #[test]
    fn unavailable_selected_content_never_exports_headers_or_blank_lines() {
        for part in [Part::Original, Part::Translation, Part::Romanization] {
            let options = Options {
                order: vec![part],
                ..Default::default()
            };
            assert_eq!(
                format_embedded(&[Line::default()], "[ti:Song]\n[ar:Singer]", &options),
                ""
            );
        }
        let mut line = rich_line();
        line.has_word_timeline = false;
        line.romanization_words.clear();
        let output = format_embedded(&[line], "", &Options::default());
        assert!(!output.contains('<'));
        assert!(output.contains("Original"));
        assert!(output.contains("Romanization"));
    }

    #[test]
    fn legacy_default_retains_blank_original_and_metadata() {
        let lines = [Line {
            time: 1.,
            ..Default::default()
        }];
        assert_eq!(
            format(&lines, "[ti:Song]", &Options::default()),
            "[ti:Song]\n\n[00:01.000]"
        );
        let rich = [rich_line()];
        assert_eq!(
            format(&rich, "", &Options::default()),
            format_embedded(&rich, "", &Options::default())
        );
    }

    #[test]
    fn system_lrc_uses_hundredths_and_carries_to_next_minute() {
        let lines = parse_core("[00:01.013]<00:01.013>A<00:02.000>\n[00:59.999]B").unwrap();
        assert_eq!(system_lrc(&lines), "[00:01.01]A\n[01:00.00]B");
    }

    #[test]
    fn untimed_qrc_tail_is_not_lost() {
        let raw = "[1000,1000]A&B(1000,1000)tail";
        let lines = parse_core(raw).unwrap();
        let output = format(&lines, raw, &Options::default());
        assert_eq!(
            output,
            "[00:01.000]<00:01.000>A&B<00:02.000>tail<00:02.000>"
        );
        assert_eq!(parse_core(&output).unwrap()[0].lrc, "A&Btail");
    }
    #[test]
    fn rich_formats_export_standard_enhanced_lrc() {
        for raw in [
            "[1000,2000]Hello(1000,1000) world(2000,1000)",
            "[1000,2000](1000,1000,0)Hello(2000,1000,0) world",
            "[1000,2000]<0,1000,0>Hello<1000,1000,0> world",
            "[00:01.000]<00:01.000>Hello<00:02.000> world<00:03.000>",
        ] {
            let lines = parse_core(raw).unwrap();
            assert_eq!(
                format(&lines, raw, &Options::default()),
                if raw.contains("<00:") {
                    "[00:01.000]<00:01.000>Hello <00:02.000>world<00:03.000>"
                } else {
                    "[00:01.000]<00:01.000>Hello<00:02.000> world<00:03.000>"
                },
                "{raw}"
            );
        }
    }
    #[test]
    fn translation_and_romanization_are_interleaved_not_appended_blocks() {
        let raw = "[00:01.00]Hello\n[00:03.00]World";
        let lines = parse(
            raw,
            Some("[00:01.00]你好\n[00:03.00]世界"),
            Some("[00:01.00]hello\n[00:03.00]world"),
            None,
        )
        .unwrap();
        assert_eq!(
            format(&lines, raw, &Options::default()),
            "[00:01.000]hello\n[00:01.000]Hello\n[00:01.000]你好\n[00:03.000]world\n[00:03.000]World\n[00:03.000]世界"
        );
    }
    #[test]
    fn metadata_offset_rounding_and_modes() {
        assert_eq!(timestamp(59.9996).to_string(), "01:00.000");
        assert_eq!(timestamp(-1.).to_string(), "00:00.000");
        assert_eq!(timestamp(f64::NAN).to_string(), "00:00.000");
        let raw = "[ti:Song]\n[offset:500]\n[1000,1000]Hi(1000,1000)";
        let lines = parse_core(raw).unwrap();
        assert_eq!(
            format(&lines, raw, &Options::default()),
            "[ti:Song]\n\n[00:01.500]<00:01.500>Hi<00:02.500>"
        );
        let mut options = Options::default();
        options.word_by_word = false;
        assert_eq!(format(&lines, "", &options), "[00:01.500]Hi");
        options.with_timestamp = false;
        assert_eq!(format(&lines, raw, &options), "Hi");
        options.order.clear();
        assert_eq!(format(&lines, raw, &options), "");
    }
    #[test]
    fn roman_words_and_vocals_preserved_redundant_blank_removed() {
        let mut lines = parse_core("[00:01.00]<00:01.00>hi<00:02.00>\n[00:03.00]").unwrap();
        lines[0].is_bg = true;
        lines[0].is_duet = true;
        lines[0].romanization = Some("hai".into());
        lines[0].romanization_words = vec![Word {
            text: "hai".into(),
            start_time: 1.,
            end_time: 2.,
            ..Default::default()
        }];
        lines[0].has_romanization_word_timeline = true;
        let output = format(&lines, "", &Options::default());
        assert_eq!(
            output,
            "[00:01.000]<00:01.000>hai<00:02.000>\n[00:01.000]<00:01.000>hi<00:02.000>"
        );
    }
}
