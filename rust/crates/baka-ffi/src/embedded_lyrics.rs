//! Pure serialization of the already repaired lyric model; no provider or
//! workspace admission is needed for this in-memory operation.
use baka_plugin_host::lyric_native::{Line, export};
use serde::Deserialize;
use serde_json::Value;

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
    order: Vec<Part>,
    word_by_word: bool,
    romanization_word_by_word: bool,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Request {
    lines: Vec<Line>,
    raw: String,
    options: Options,
}

pub(super) fn export(value: &Value) -> Result<String, String> {
    let request: Request = serde_json::from_value(value.clone())
        .map_err(|e| format!("embedded_lyrics_invalid_request: {e}"))?;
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
    Ok(export::format_embedded(
        &request.lines,
        &request.raw,
        &export::Options {
            order,
            word_by_word: request.options.word_by_word,
            romanization_word_by_word: request.options.romanization_word_by_word,
            with_timestamp: true,
        },
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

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
        assert_eq!(
            export(&json!({
                "lines":[line],"raw":"[ti:Song]\n[offset:500]\n[00:50.00]Different",
                "options":{"order":["translation","romanization","original"],
                    "wordByWord":true,"romanizationWordByWord":false}
            }))
            .unwrap(),
            "[ti:Song]\n\n[00:01.250]Translated\n[00:01.250]Roma\n[00:01.250]<00:01.300>Repaired<00:02.500>"
        );
    }

    #[test]
    fn invalid_or_empty_selection_fails() {
        for options in [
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
