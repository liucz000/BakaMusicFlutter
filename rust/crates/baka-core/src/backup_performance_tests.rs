use super::*;

// Frozen pre-optimization command path, with a smaller configurable limit so
// every exact boundary is exercised without repeatedly allocating 128 MiB.
fn original(request: &Value, limit: usize) -> Result<String, String> {
    let response = match request["op"].as_str() {
        Some("parse") => {
            let parsed;
            let payload = if let Some(source) = request["payload"].as_str() {
                if source.len() > limit {
                    return Err("Backup exceeds the size limit".into());
                }
                parsed =
                    serde_json::from_str::<Value>(source).map_err(|error| error.to_string())?;
                &parsed
            } else {
                &request["payload"]
            };
            if payload.to_string().len() > limit {
                return Err("Backup exceeds the size limit".into());
            }
            parse(payload)?
        }
        Some("create") => {
            let now = request.get("createdAt").cloned().unwrap_or_else(|| {
                json!(
                    SystemTime::now()
                        .duration_since(UNIX_EPOCH)
                        .unwrap_or_default()
                        .as_millis() as u64
                )
            });
            let envelope = json!({"schema":SCHEMA,"version":VERSION,"createdAt":now,
                "data":{"musicSheets":sheets(&request["musicSheets"],false,false,false)?,
                    "plugins":plugins(&request["plugins"])?}});
            if envelope.to_string().len() > limit {
                return Err("Backup exceeds the size limit".into());
            }
            envelope
        }
        _ => return Err("Invalid backup codec operation".into()),
    };
    Ok(response.to_string())
}

fn compare(request: &Value, limit: usize) {
    let expected = original(request, limit);
    assert_eq!(command_encoded_with_limit(request, limit), expected);
    assert_eq!(
        command_with_limit(request, limit).map(|value| value.to_string()),
        expected
    );
}

#[test]
fn frozen_codec_matches_utf8_escaping_identity_metadata_order_and_size_boundaries() {
    let create = json!({"op":"create","createdAt":123,"musicSheets":[{
        "ownerId":"baka","id":"sheet","title":"音楽 \" \\ \n \t",
        "opaque":{"z":0,"a":{"platform":"business","providerId":"opaque"}},
        "musicList":[
            {"providerId":"p","kind":"music","id":7,"title":"音楽"},
            {"providerId":"p","kind":"music","id":"7","extra":{"second":2,"first":1}}
        ]}],"plugins":[{"srcUrl":"https://example.test/p.js","version":"1.2.3"}]});
    let encoded = original(&create, MAX_BYTES).unwrap();
    for limit in [0, encoded.len() - 1, encoded.len(), encoded.len() + 1] {
        compare(&create, limit);
    }
    let envelope: Value = serde_json::from_str(&encoded).unwrap();
    for payload in [envelope, json!(encoded), json!(format!("  {encoded}\n"))] {
        let limit = if let Some(source) = payload.as_str() {
            source.len()
        } else {
            payload.to_string().len()
        };
        for limit in [limit - 1, limit, limit + 1] {
            compare(&json!({"op":"parse","payload":payload}), limit);
        }
    }
}

#[test]
fn frozen_codec_preserves_error_precedence_and_string_vs_compact_size_limits() {
    for payload in [
        Value::Null,
        json!("{"),
        json!({"schema":"invalid","data":{}}),
        json!({"schema":SCHEMA,"version":99,"data":{}}),
        json!({"musicSheets":[{"platform":"baka","id":"old","musicList":[null,{"id":7,"platform":"p"}]}]}),
        json!({"schema":SCHEMA,"version":2,"data":{"musicSheets":[{"platform":"baka","id":"old","musicList":[{"id":"7","platform":"p"}]}]}}),
    ] {
        compare(&json!({"op":"parse","payload":payload}), 4096);
    }
    for request in [
        json!({"op":"unknown"}),
        json!({"op":"create","createdAt":123,"musicSheets":null}),
        json!({"op":"create","createdAt":123,"musicSheets":[{"ownerId":"baka","id":false}]}),
        json!({"op":"create","createdAt":123,"musicSheets":[{"ownerId":"baka","id":1,"musicList":[{"providerId":"p","kind":"music","id":1.5}]}]}),
    ] {
        compare(&request, 4096);
    }

    let source = format!(
        "{{\"schema\":\"{SCHEMA}\",\"version\":5,\"data\":{{\"musicSheets\":[],\"extra\":1e5}}}}"
    );
    let compact = serde_json::from_str::<Value>(&source).unwrap().to_string();
    assert!(compact.len() > source.len());
    let request = json!({"op":"parse","payload":source});
    compare(&request, source.len());
    assert_eq!(
        command_encoded_with_limit(&request, source.len()).unwrap_err(),
        "Backup exceeds the size limit"
    );
    compare(&request, compact.len());
    let whitespace = format!("{}{}", " ".repeat(64), compact);
    compare(&json!({"op":"parse","payload":whitespace}), compact.len());
}
