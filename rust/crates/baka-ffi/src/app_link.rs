//! Pure admission for public application URLs. No registry or network access.
use baka_core::plugin_contract::{EntityKind, EntityRef, valid_package_id};
use reqwest::Url;
use serde_json::{Map, Value, json};
use std::collections::HashMap;

fn invalid() -> String {
    "app_link_invalid_uri".into()
}

pub(super) fn command(input: &Value) -> Result<Value, String> {
    let object = input.as_object().ok_or_else(invalid)?;
    if object.len() != 1 {
        return Err(invalid());
    }
    parse(
        object
            .get("uri")
            .and_then(Value::as_str)
            .ok_or_else(invalid)?,
    )
}

fn decode(input: &str) -> Result<String, String> {
    let mut bytes = Vec::with_capacity(input.len());
    let mut source = input.bytes();
    while let Some(byte) = source.next() {
        bytes.push(match byte {
            b'%' => {
                let high = source.next().and_then(|c| (c as char).to_digit(16));
                let low = source.next().and_then(|c| (c as char).to_digit(16));
                match (high, low) {
                    (Some(high), Some(low)) => (high * 16 + low) as u8,
                    _ => return Err(invalid()),
                }
            }
            b'+' => b' ',
            other => other,
        });
    }
    let text = String::from_utf8(bytes).map_err(|_| invalid())?;
    if text.chars().any(char::is_control) || text.trim().is_empty() {
        return Err(invalid());
    }
    Ok(text)
}

fn parse(uri: &str) -> Result<Value, String> {
    // Identify unrelated schemes before applying this application's grammar.
    let Some((scheme, rest)) = uri.split_once(':') else {
        return Ok(Value::Null);
    };
    if !scheme.eq_ignore_ascii_case("bakamusic") {
        return Ok(Value::Null);
    }
    if uri.len() > 8192 || uri.chars().any(|c| c.is_control() || c.is_whitespace()) {
        return Err(invalid());
    }
    let rest = rest.strip_prefix("//").ok_or_else(invalid)?;
    let (authority, query) = rest
        .split_once('?')
        .map_or((rest, None), |(a, q)| (a, Some(q)));
    // Validate raw syntax before Url can discard dot segments, whitespace,
    // empty ports or otherwise normalize an unauthorized authority/path.
    if authority.is_empty() || !authority.bytes().all(|b| b.is_ascii_alphabetic()) {
        return Err(invalid());
    }
    let url = Url::parse(uri).map_err(|_| invalid())?;
    if url.fragment().is_some()
        || !url.path().is_empty()
        || url.port().is_some()
        || !url.username().is_empty()
        || url.password().is_some()
    {
        return Err(invalid());
    }
    let target = authority.to_ascii_lowercase();
    let mut params = HashMap::new();
    if let Some(query) = query {
        if query.is_empty() || query.contains('#') {
            return Err(invalid());
        }
        for part in query.split('&') {
            let (key, value) = part.split_once('=').ok_or_else(invalid)?;
            let key = decode(key)?;
            let value = decode(value)?;
            if params.insert(key, value).is_some() {
                return Err(invalid());
            }
        }
    }
    let allowed: &[&str] = match target.as_str() {
        "search" => &["providerId", "type", "keyword"],
        "entity" => &["ref", "data"],
        "link" => &["providerId", "url"],
        "home" | "library" | "favorites" | "history" | "settings" | "player" | "queue"
        | "downloads" | "plugins" => &[],
        _ => return Err(invalid()),
    };
    if params.keys().any(|key| !allowed.contains(&key.as_str())) {
        return Err(invalid());
    }
    let mut output = json!({"target":target});
    match target.as_str() {
        "search" => {
            if let Some(provider) = params.get("providerId") {
                if !valid_package_id(provider) {
                    return Err(invalid());
                }
                output["providerId"] = json!(provider);
            }
            if let Some(keyword) = params.get("keyword") {
                output["keyword"] = json!(keyword);
            }
            if let Some(kind) = params.get("type") {
                output["kind"] = json!(match kind.to_ascii_lowercase().as_str() {
                    "music" | "song" | "歌曲" | "单曲" | "音乐" => "music",
                    "album" | "专辑" => "album",
                    "artist" | "歌手" | "艺人" => "artist",
                    "sheet" | "playlist" | "歌单" => "sheet",
                    _ => return Err(invalid()),
                });
            }
        }
        "entity" => {
            // Deserialize directly to retain strict duplicate-field admission.
            let reference: EntityRef = serde_json::from_str(params.get("ref").ok_or_else(invalid)?)
                .map_err(|_| invalid())?;
            if reference.kind() == EntityKind::Lyric {
                return Err(invalid());
            }
            let mut entity: Map<String, Value> = match params.get("data") {
                Some(data) => serde_json::from_str(data).map_err(|_| invalid())?,
                None => Map::new(),
            };
            if ["id", "providerId", "platform", "kind", "type"]
                .iter()
                .any(|key| entity.contains_key(*key))
            {
                return Err(invalid());
            }
            let canonical = serde_json::to_value(reference).map_err(|_| invalid())?;
            entity.extend(canonical.as_object().ok_or_else(invalid)?.clone());
            entity.insert("type".into(), canonical["kind"].clone());
            output["entity"] = Value::Object(entity);
        }
        "link" => {
            let provider = params.get("providerId").ok_or_else(invalid)?;
            if !valid_package_id(provider) {
                return Err(invalid());
            }
            let share = params.get("url").ok_or_else(invalid)?;
            let url = Url::parse(share).map_err(|_| invalid())?;
            if !matches!(url.scheme(), "http" | "https")
                || url.host_str().is_none()
                || !url.username().is_empty()
                || url.password().is_some()
                || share.chars().any(|c| c.is_control() || c.is_whitespace())
                || share.contains('\\')
                || !share.split_once("://").is_some_and(|(_, rest)| {
                    let authority = rest.split(['/', '?', '#']).next().unwrap_or_default();
                    !authority.is_empty() && !authority.contains('@')
                })
            {
                return Err(invalid());
            }
            output["providerId"] = json!(provider);
            output["url"] = json!(share);
        }
        _ => {}
    }
    Ok(output)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn encode(text: &str) -> String {
        text.bytes().map(|b| format!("%{b:02X}")).collect()
    }

    fn entity(reference: &str, data: Option<&str>) -> Result<Value, String> {
        parse(&format!(
            "bakamusic://entity?ref={}{}",
            encode(reference),
            data.map(|data| format!("&data={}", encode(data)))
                .unwrap_or_default()
        ))
    }

    #[test]
    fn search_preserves_text_and_normalizes_only_kind() {
        assert_eq!(
            parse("bakamusic://search").unwrap(),
            json!({"target":"search"})
        );
        for (alias, kind) in [
            ("music", "music"),
            ("song", "music"),
            ("歌曲", "music"),
            ("单曲", "music"),
            ("音乐", "music"),
            ("album", "album"),
            ("专辑", "album"),
            ("artist", "artist"),
            ("歌手", "artist"),
            ("艺人", "artist"),
            ("sheet", "sheet"),
            ("playlist", "sheet"),
            ("歌单", "sheet"),
            ("SONG", "music"),
        ] {
            assert_eq!(
                parse(&format!("bakamusic://search?type={}", encode(alias))).unwrap(),
                json!({"target":"search","kind":kind})
            );
        }
        assert_eq!(
            parse("BAKAMUSIC://SEARCH?providerId=org.example.catalog&keyword=%E9%9B%AA%20%2B%20007")
                .unwrap(),
            json!({"target":"search","providerId":"org.example.catalog","keyword":"雪 + 007"})
        );
    }

    #[test]
    fn search_requires_package_identity_and_encoded_parameter_values() {
        let keyword = "タッキー&翼 + #";
        assert_eq!(
            parse(&format!(
                "bakamusic://search?providerId=org.example.catalog&type=song&keyword={}",
                encode(keyword)
            ))
            .unwrap(),
            json!({"target":"search","providerId":"org.example.catalog","kind":"music","keyword":keyword})
        );
        for uri in [
            "bakamusic://search?platform=org.example.catalog",
            "bakamusic://search?platform=QQ音乐&type=song&keyword=タッキー&翼",
            "bakamusic://search?platform=Apple Music&type=song&keyword=xxx",
            "bakamusic://search?providerId=org.example.catalog&platform=org.example.catalog",
            "bakamusic://search?providerId=org.example.catalog&providerId=org.example.other",
            "bakamusic://search?providerId=org.example.catalog&%70roviderId=org.example.catalog",
            "bakamusic://search?providerId=QQ%E9%9F%B3%E4%B9%90",
            "bakamusic://search?providerId=Apple%20Music",
            "bakamusic://search?providerId=Apple+Music",
            "bakamusic://search?providerId=",
            "bakamusic://search?providerId=%20org.example.catalog",
            "bakamusic://search?providerId=org.example.catalog&keyword=タッキー&翼",
            "bakamusic://search?providerId=org.example.catalog&keyword=a b",
        ] {
            assert!(parse(uri).is_err(), "accepted {uri}");
        }
    }

    #[test]
    fn shortcuts_and_unrelated_schemes() {
        for target in [
            "home",
            "library",
            "favorites",
            "history",
            "settings",
            "player",
            "queue",
            "downloads",
            "plugins",
        ] {
            assert_eq!(
                parse(&format!("bakamusic://{target}")).unwrap(),
                json!({"target":target})
            );
            assert!(parse(&format!("bakamusic://{target}?keyword=x")).is_err());
        }
        for unrelated in ["https://example.test", "other://search", "not-a-url", ""] {
            assert_eq!(parse(unrelated).unwrap(), Value::Null);
        }
    }

    #[test]
    fn raw_authority_path_and_query_attacks_are_rejected() {
        for uri in [
            "bakamusic:search",
            "bakamusic:///search",
            "bakamusic://",
            "bakamusic://search/",
            "bakamusic://search/x/..",
            "bakamusic://search/%2e",
            "bakamusic://search:80",
            "bakamusic://search:",
            "bakamusic://@search",
            "bakamusic://user@search",
            "bakamusic://%73earch",
            "bakamusic://search\\",
            "bakamusic://search#",
            "bakamusic://unknown",
            "bakamusic://search?",
            "bakamusic://search?type=",
            "bakamusic://search?platform=%20",
            "bakamusic://search?keyword=",
            "bakamusic://search?keyword=x&keyword=y",
            "bakamusic://search?keyword=x&%6beyword=y",
            "bakamusic://search?unexpected=x",
            "bakamusic://search?keyword=x&",
            "bakamusic://search?keyword",
            "bakamusic://search?keyword=%",
            "bakamusic://search?keyword=%GG",
            "bakamusic://search?keyword=%A0",
            "bakamusic://search?keyword=%C0%AF",
            "bakamusic://search?keyword=%00",
            "bakamusic://search?keyword=a\nb",
            "bakamusic://search?keyword=a b",
            "bakamusic://search?type=chart",
            "bakamusic://search?keyword=x#f",
        ] {
            assert!(parse(uri).is_err(), "accepted {uri}");
        }
        let prefix = "bakamusic://search?keyword=";
        assert!(parse(&format!("{prefix}{}", "a".repeat(8192 - prefix.len()))).is_ok());
        assert!(parse(&format!("{prefix}{}", "a".repeat(8193 - prefix.len()))).is_err());
        assert!(parse(&format!("{prefix}{}", "雪".repeat(2800))).is_err());
    }

    #[test]
    fn entity_reuses_canonical_identity_and_preserves_business_data() {
        for kind in ["music", "album", "artist", "sheet", "chart"] {
            for id in ["7", "7.0", "7e0", "\"007\"", "\" 007 \"", "-7"] {
                let reference =
                    format!(r#"{{"providerId":"test.provider","kind":"{kind}","id":{id}}}"#);
                let result =
                    entity(&reference, Some(r#"{"name":"雪","nested":{"x":[true,2]}}"#)).unwrap();
                let expected_id = if id.starts_with('"') {
                    serde_json::from_str(id).unwrap()
                } else if id == "-7" {
                    json!(-7)
                } else {
                    json!(7)
                };
                assert_eq!(
                    result,
                    json!({"target":"entity","entity":{
                    "providerId":"test.provider","kind":kind,"type":kind,"id":expected_id,
                    "name":"雪","nested":{"x":[true,2]}}})
                );
            }
        }
    }

    #[test]
    fn malformed_entity_and_identity_injection_are_rejected() {
        let valid = r#"{"providerId":"test.provider","kind":"music","id":7}"#;
        for id in [
            "null",
            "true",
            "[]",
            "{}",
            "\"\"",
            "1.5",
            "9007199254740992",
            "-9007199254740992",
        ] {
            assert!(
                entity(&valid.replace("7}", &format!("{id}}}")), None).is_err(),
                "{id}"
            );
        }
        for reference in [
            "{}",
            "null",
            "[]",
            r#"{"providerId":"Name","kind":"music","id":7}"#,
            r#"{"providerId":"test.provider","kind":"lyric","id":7}"#,
            r#"{"providerId":"test.provider","kind":"song","id":7}"#,
            r#"{"providerId":"test.provider","kind":"music","id":7,"id":8}"#,
            r#"{"providerId":"test.provider","kind":"music","id":7,"name":"x"}"#,
        ] {
            assert!(entity(reference, None).is_err(), "{reference}");
        }
        for field in ["id", "providerId", "platform", "kind", "type"] {
            assert!(entity(valid, Some(&format!(r#"{{"{field}":null}}"#))).is_err());
        }
        for data in ["[]", "null", "1", "\"text\""] {
            assert!(entity(valid, Some(data)).is_err());
        }
        assert!(parse("bakamusic://entity").is_err());
    }

    #[test]
    fn share_links_validate_provider_and_http_authority_without_resolving() {
        for share in [
            "https://example.test/path?a=1#share",
            "http://example.test:8080/a",
        ] {
            assert_eq!(
                parse(&format!(
                    "bakamusic://link?providerId=test.provider&url={}",
                    encode(share)
                ))
                .unwrap(),
                json!({"target":"link","providerId":"test.provider","url":share})
            );
        }
        for share in [
            "file:///a",
            "javascript:alert(1)",
            "https://user:pass@example.test/a",
            "https://@example.test",
            "https://example.test/\npath",
            "https://example.test/a b",
            "https:example.test",
            "https://",
        ] {
            assert!(
                parse(&format!(
                    "bakamusic://link?providerId=test.provider&url={}",
                    encode(share)
                ))
                .is_err(),
                "{share}"
            );
        }
        assert!(
            parse("bakamusic://link?providerId=Display&url=https%3A%2F%2Fexample.test").is_err()
        );
        assert!(parse("bakamusic://link?providerId=test.provider").is_err());
    }

    #[test]
    fn command_requires_exact_object() {
        for input in [
            json!(null),
            json!([]),
            json!({}),
            json!({"uri":1}),
            json!({"uri":"bakamusic://home","other":true}),
        ] {
            assert!(command(&input).is_err());
        }
        assert_eq!(
            command(&json!({"uri":"bakamusic://home"})).unwrap(),
            json!({"target":"home"})
        );
    }
}
