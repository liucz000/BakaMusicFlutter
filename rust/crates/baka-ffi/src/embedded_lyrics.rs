//! Pure serialization of the already repaired lyric model; no provider or
//! workspace admission is needed for this in-memory operation.
use baka_plugin_host::lyric_native::{Line, export};
use serde::Deserialize;
use serde_json::Value;
use std::borrow::Cow;

#[derive(Clone, Copy, Deserialize)]
#[serde(rename_all = "camelCase")]
enum Part {
    Original,
    Translation,
    Romanization,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Options {
    #[serde(default)]
    format: export::EmbeddedFormat,
    order: Vec<Part>,
    word_by_word: bool,
    romanization_word_by_word: bool,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Request<'a> {
    lines: Vec<Line>,
    // Cow retains the original String diagnostics while borrowing Value text.
    #[serde(borrow)]
    raw: Cow<'a, str>,
    options: Options,
}

pub(super) fn export(value: &Value) -> Result<String, String> {
    // Borrow the parsed request rather than cloning its entire rich lyric tree.
    let request =
        Request::deserialize(value).map_err(|e| format!("embedded_lyrics_invalid_request: {e}"))?;
    let mut order = Vec::new();
    for part in request.options.order {
        let part = match part {
            Part::Original => export::Part::Original,
            Part::Translation => export::Part::Translation,
            Part::Romanization => export::Part::Romanization,
        };
        if order.contains(&part) {
            return Err("embedded_lyrics_invalid_order".into());
        }
        order.push(part);
    }
    if order.is_empty() {
        return Err("embedded_lyrics_invalid_order".into());
    }
    let output = export::format_embedded_with_strategy(
        &request.lines,
        &request.raw,
        &export::Options {
            order,
            word_by_word: request.options.word_by_word,
            romanization_word_by_word: request.options.romanization_word_by_word,
            with_timestamp: true,
        },
        request.options.format,
    );
    if output.len() > export::EMBEDDED_LYRIC_BYTE_LIMIT {
        return Err("embedded_lyrics_document_limit_exceeded".into());
    }
    // Both formats must remain readable under local playback's parser bounds.
    baka_plugin_host::lyric_native::parse_core(&output)
        .map_err(|_| "embedded_lyrics_document_invalid".to_owned())?;
    Ok(output)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn absent_and_old_format_options_default_to_elrc() {
        let old = json!({"order":["original","translation"],"wordByWord":true,"romanizationWordByWord":true});
        for format in [None, Some("elrc"), Some("complexTtml"), Some("ttml")] {
            let mut options = old.clone();
            if let Some(format) = format {
                options["format"] = json!(format);
            }
            let output = export(&json!({
                "lines":[{"time":1,"endTime":2,"lrc":"Ordinary","translation":"Translated"}],
                "raw":"", "options":options
            }))
            .unwrap();
            assert_eq!(output.starts_with("<?xml"), format == Some("ttml"));
            assert!(output.contains("Ordinary") && output.contains("Translated"));
        }
        assert_eq!(
            serde_json::from_value::<export::EmbeddedFormat>(json!("elrc")).unwrap(),
            export::EmbeddedFormat::Elrc
        );
    }

    #[test]
    fn automatic_format_keeps_common_original_and_romanization_tracks_as_elrc() {
        let line = json!({
            "time":1,"endTime":4,"lrc":"AB","translation":"Translated",
            "romanization":"aa bb","hasWordTimeline":true,
            "hasRomanizationWordTimeline":true,
            "words":[{"text":"A","startTime":1,"endTime":1.3,"romanWord":"aa"},
                {"text":"B","startTime":1.5,"endTime":2.5,"romanWord":"bb"}],
            "romanizationWords":[{"text":"aa ","startTime":1.1,"endTime":1.4},
                {"text":"bb","startTime":1.7,"endTime":2.7}]
        });
        for romanization in [false, true] {
            for original in [false, true] {
                let output = export(&json!({
                    "lines":[line],"raw":"",
                    "options":{"format":"complexTtml","order":["original","romanization","translation"],
                        "wordByWord":original,"romanizationWordByWord":romanization}
                })).unwrap();
                assert!(output.starts_with("[00:01.000]"));
                let rows: Vec<_> = output.lines().collect();
                assert_eq!(rows.len(), 3);
                assert_eq!(rows[0].contains("<00:"), original);
                assert_eq!(rows[1].contains("<00:"), romanization);
                assert!(rows[2].contains("Translated"));
            }
        }
    }

    #[test]
    fn auto_format_routes_selected_parallel_vocals_to_ttml() {
        let output = export(&json!({
            "lines":[{"time":1,"endTime":4,"lrc":"Main"},{"time":2,"endTime":3,"lrc":"Other"}],
            "raw":"", "options":{"format":"complexTtml","order":["original"],"wordByWord":true,"romanizationWordByWord":true}
        })).unwrap();
        assert!(output.starts_with("<?xml"));
        let parsed = baka_plugin_host::lyric_native::parse_core(&output).unwrap();
        assert_eq!(parsed[0].end_time, 4.);
        assert_eq!(parsed[1].time, 2.);
    }

    #[test]
    fn oversized_elrc_and_auto_elrc_are_rejected() {
        for format in ["elrc", "complexTtml"] {
            let result = export(&json!({
                "lines":[{"time":1,"endTime":2,"lrc":"x".repeat(export::EMBEDDED_LYRIC_BYTE_LIMIT)}],
                "raw":"", "options":{"format":format,"order":["original"],"wordByWord":true,"romanizationWordByWord":true}
            }));
            assert_eq!(
                result.unwrap_err(),
                "embedded_lyrics_document_limit_exceeded"
            );
        }
    }

    #[test]
    fn oversized_xml_is_rejected_before_writing_unreadable_tags() {
        let result = export(&json!({
            "lines":[{"time":1,"endTime":2,"lrc":"&".repeat(500_000)}],
            "raw":"", "options":{"format":"ttml","order":["original"],"wordByWord":true,"romanizationWordByWord":true}
        }));
        assert_eq!(
            result.unwrap_err(),
            "embedded_lyrics_document_limit_exceeded"
        );
    }

    #[test]
    fn rich_model_deserializes_without_reparsing_or_reapplying_offset() {
        let line = json!({
            "time":1.25,"endTime":2.5,"duration":1.25,"lrc":"Repaired",
            "index":4,"translation":"Translated","romanization":"Roma",
            "isBG":true,"isDuet":true,"isDuetPartner":true,"hasSingerLabel":true,
            "hasWordTimeline":true,"hasRomanizationWordTimeline":true,
            "words":[{"text":"Repaired","startTime":1.3,"endTime":2.4,
                "ruby":[{"text":"reading"}],"romanWord":"Roma","space":false}],
            "romanizationWords":[{"text":"Roma","startTime":1.4,"endTime":2.3}]
        });
        let output = export(&json!({
            "lines":[line],"raw":"[ti:Song]\n[offset:500]\n[00:50.00]Different",
            "options":{"format":"ttml","order":["translation","romanization","original"],
                "wordByWord":true,"romanizationWordByWord":false}
        }))
        .unwrap();
        let lines = baka_plugin_host::lyric_native::parse_core(&output).unwrap();
        assert_eq!(lines.len(), 1);
        let line = &lines[0];
        assert_eq!(line.lrc, "Repaired");
        assert_eq!(line.time, 1.25);
        assert_eq!(line.end_time, 2.5);
        assert_eq!(line.translation.as_deref(), Some("Translated"));
        assert_eq!(line.romanization.as_deref(), Some("Roma"));
        assert_eq!(line.words[0].start_time, 1.3);
        assert_eq!(line.words[0].end_time, 2.4);
        assert!(line.is_bg && line.is_duet && line.is_duet_partner && line.has_singer_label);
        assert!(!line.has_romanization_word_timeline);
        assert!(!output.contains("Different") && !output.contains("offset"));
    }

    #[test]
    fn invalid_or_empty_selection_fails() {
        for options in [
            json!({"format":"unknown","order":["original"],"wordByWord":false,"romanizationWordByWord":false}),
            json!({"order":[],"wordByWord":false,"romanizationWordByWord":false}),
            json!({"order":["original","original"],"wordByWord":false,"romanizationWordByWord":false}),
            json!({"order":["unknown"],"wordByWord":false,"romanizationWordByWord":false}),
            json!({"order":["original"],"wordByWord":0,"romanizationWordByWord":false}),
            json!({"order":["original"],"wordByWord":false}),
        ] {
            assert!(export(&json!({"lines":[],"raw":"","options":options})).is_err());
        }
    }
}
