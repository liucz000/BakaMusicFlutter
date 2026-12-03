// Compile the production serializer directly to isolate request/serialization
// allocations from engine/runtime setup. It uses the same dependency features.
#[path = "support/requested_allocations.rs"]
mod allocations;
#[path = "../src/embedded_lyrics.rs"]
mod candidate;
use serde_json::{Value, json};

// Frozen serializer before borrowing the request; output validation is identical.
mod original {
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
        #[serde(default)]
        format: export::EmbeddedFormat,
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
}

fn fixture(count: usize, format: &str) -> Value {
    let lines: Vec<_> = (0..count)
        .map(|i| {
            let start = (i * 3) as f64;
            let words: Vec<_> = (0..8)
                .map(|j| {
                    json!({
                        "text":"word ", "startTime":start + j as f64 * 0.25,
                        "endTime":start + (j + 1) as f64 * 0.25,
                        "duration":0.25,"index":j,"space":false,
                        "ruby":[{"text":"reading"}],"romanWord":"roman "
                    })
                })
                .collect();
            json!({"time":start,"endTime":start+2.,"duration":2.,"index":i,
            "lrc":"word ".repeat(8),"words":words,"hasWordTimeline":true,
            "translation":"Translation & text", "romanization":"word ".repeat(8),
            "romanizationWords":words,"hasRomanizationWordTimeline":true,
            "isBG":i % 3 == 1,"isDuet":i % 3 == 2})
        })
        .collect();
    let parsed: Vec<baka_plugin_host::lyric_native::Line> =
        serde_json::from_value(json!(lines)).unwrap();
    let raw = baka_plugin_host::lyric_native::export::format_embedded_document(
        &parsed,
        "",
        &Default::default(),
    );
    json!({"lines":lines,"raw":raw,"options":{"format":format,
        "order":["original","translation","romanization"],
        "wordByWord":true,"romanizationWordByWord":true}})
}

#[test]
fn borrowed_export_matches_original_outputs_and_errors() {
    let request = fixture(3, "ttml");
    for format in ["elrc", "ttml", "complexTtml"] {
        for order in [
            json!(["original"]),
            json!(["translation", "romanization", "original"]),
            json!(["translation"]),
            json!(["romanization"]),
        ] {
            for word in [false, true] {
                for roman in [false, true] {
                    let mut value = request.clone();
                    value["options"]["format"] = json!(format);
                    value["options"]["order"] = order.clone();
                    value["options"]["wordByWord"] = json!(word);
                    value["options"]["romanizationWordByWord"] = json!(roman);
                    assert_eq!(candidate::export(&value), original::export(&value));
                }
            }
        }
    }
    let mut cases = vec![
        Value::Null,
        json!(false),
        json!(3),
        json!("bad"),
        json!([]),
        json!({}),
        json!([request["lines"], request["raw"], request["options"]]),
    ];
    let fields = [
        "/lines",
        "/raw",
        "/options",
        "/options/order",
        "/options/format",
        "/options/wordByWord",
        "/options/romanizationWordByWord",
        "/lines/0/time",
        "/lines/0/lrc",
        "/lines/0/words",
        "/lines/0/words/0/text",
        "/lines/0/words/0/ruby",
    ];
    for field in fields {
        for replacement in [
            Value::Null,
            json!(false),
            json!(2),
            json!("bad"),
            json!([]),
            json!({}),
        ] {
            let mut value = request.clone();
            *value.pointer_mut(field).unwrap() = replacement;
            cases.push(value);
        }
    }
    for field in ["lines", "raw", "options"] {
        let mut value = request.clone();
        value.as_object_mut().unwrap().remove(field);
        cases.push(value);
    }
    for field in ["order", "format", "wordByWord", "romanizationWordByWord"] {
        let mut value = request.clone();
        value["options"].as_object_mut().unwrap().remove(field);
        cases.push(value);
    }
    for pointer in ["", "/options"] {
        let mut value = request.clone();
        value
            .pointer_mut(pointer)
            .unwrap()
            .as_object_mut()
            .unwrap()
            .insert("unknown".into(), json!(1));
        cases.push(value);
    }
    for order in [
        json!([]),
        json!(["original", "original"]),
        json!(["unknown"]),
    ] {
        let mut value = request.clone();
        value["options"]["order"] = order;
        cases.push(value);
    }
    for value in cases {
        assert_eq!(
            candidate::export(&value),
            original::export(&value),
            "request={value}"
        );
    }
    // The caller can reuse the request after a synchronous export.
    assert_eq!(request, fixture(3, "ttml"));
}

#[test]
fn rich_request_avoids_deep_json_copy_allocations() {
    for format in ["elrc", "ttml", "complexTtml"] {
        let request = fixture(120, format);
        drop(original::export(&request).unwrap());
        drop(candidate::export(&request).unwrap());
        let (expected, original_bytes) =
            allocations::measured(|| original::export(&request).unwrap());
        let (actual, borrowed_bytes) =
            allocations::measured(|| candidate::export(&request).unwrap());
        assert_eq!(actual, expected);
        let raw_bytes = request["raw"].as_str().unwrap().len();
        assert!(
            original_bytes >= borrowed_bytes + raw_bytes,
            "format={format}, original={original_bytes}, borrowed={borrowed_bytes}, raw={raw_bytes}"
        );
        eprintln!(
            "{format}: bytes original={original_bytes}, borrowed={borrowed_bytes}, saved={}, raw={raw_bytes}",
            original_bytes - borrowed_bytes
        );
    }
}

#[test]
fn raw_text_is_not_copied_or_reparsed_over_the_repaired_model() {
    let request = json!({
        "lines":[{"time":1,"endTime":2,"lrc":"Repaired"}],
        "raw":format!(concat!("<tt><!--{}--><body><div>",
            "<p begin=\"50s\" end=\"51s\">Raw</p></div></body></tt>"), "x".repeat(1024 * 1024)),
        "options":{"format":"ttml","order":["original"],"wordByWord":true,"romanizationWordByWord":true}
    });
    drop(original::export(&request).unwrap());
    drop(candidate::export(&request).unwrap());
    let (expected, original_bytes) = allocations::measured(|| original::export(&request).unwrap());
    let (actual, borrowed_bytes) = allocations::measured(|| candidate::export(&request).unwrap());
    assert_eq!(actual, expected);
    assert!(actual.contains("Repaired") && !actual.contains("Raw"));
    let raw_bytes = request["raw"].as_str().unwrap().len();
    assert!(original_bytes >= borrowed_bytes + raw_bytes);
    assert!(borrowed_bytes < raw_bytes / 4);
    eprintln!(
        "large raw: Rust requested bytes original={original_bytes}, borrowed={borrowed_bytes}, raw={raw_bytes}"
    );
}
