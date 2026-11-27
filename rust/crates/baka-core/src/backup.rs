//! Versioned, platform-independent backup boundary. Legacy aliases are read only
//! here; current backups contain canonical entity identity and collection owners.
use crate::{entity_snapshot, plugin_contract::EntityId};
use serde_json::{Map, Value, json};
use std::{
    io::{self, Write},
    time::{SystemTime, UNIX_EPOCH},
};

pub const SCHEMA: &str = "bakamusic.music-sheet-backup";
pub const VERSION: u32 = 5;
pub const MAX_BYTES: usize = 128 * 1024 * 1024;
const MAX_SHEETS: usize = 2000;
const MAX_TRACKS: usize = 200_000;
const MAX_PLUGINS: usize = 1000;

struct SizeCounter {
    size: usize,
    limit: usize,
    exceeded: bool,
}

impl Write for SizeCounter {
    fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
        let Some(size) = self.size.checked_add(bytes.len()) else {
            self.exceeded = true;
            return Err(io::Error::other("serialized value exceeds limit"));
        };
        if size > self.limit {
            self.exceeded = true;
            return Err(io::Error::other("serialized value exceeds limit"));
        }
        self.size = size;
        Ok(bytes.len())
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

fn serialized_size(value: &Value, limit: usize) -> Result<usize, String> {
    let mut counter = SizeCounter {
        size: 0,
        limit,
        exceeded: false,
    };
    if let Err(error) = serde_json::to_writer(&mut counter, value) {
        if counter.exceeded {
            return Err("Backup exceeds the size limit".into());
        }
        return Err(error.to_string());
    }
    Ok(counter.size)
}

fn text(value: &Value, max: usize, allow_empty: bool) -> Result<&str, String> {
    value
        .as_str()
        .filter(|s| (allow_empty || !s.is_empty()) && s.chars().count() <= max)
        .ok_or_else(|| "Invalid backup string".into())
}

fn legacy_text(value: &Value) -> Value {
    match value {
        Value::Number(number) => Value::String(number.to_string()),
        value => value.clone(),
    }
}

fn entity_id(value: &Value) -> Result<Value, String> {
    EntityId::try_from(value.clone())
        .map(Value::from)
        .map_err(|e| e.to_string())
}

fn owner_conflict(object: &Map<String, Value>, current: &str) -> Result<(), String> {
    if let (Some(a), Some(b)) = (object.get(current), object.get("platform"))
        && a != b
    {
        return Err("Conflicting backup identity fields".into());
    }
    Ok(())
}

fn music(value: &Value, legacy: bool, stringified: bool) -> Result<Option<Value>, String> {
    let Some(object) = value.as_object() else {
        return if legacy {
            Ok(None)
        } else {
            Err("Invalid backup music entity".into())
        };
    };
    owner_conflict(object, "providerId")?;
    let mut input = value.clone();
    if legacy {
        if stringified && let Some(id) = input["id"].as_str() {
            // V2 alone stringified numeric IDs. Do not reinterpret V3+ strings.
            if let Ok(number) = id.parse::<i64>()
                && number.to_string() == id
            {
                input["id"] = json!(number);
            }
        }
        let owner = object.get("providerId").or_else(|| object.get("platform"));
        if owner.and_then(Value::as_str).is_none_or(str::is_empty)
            || entity_id(&input["id"]).is_err()
        {
            return Ok(None);
        }
        input = entity_snapshot::migrate_legacy(&input, None)?;
    } else {
        input = entity_snapshot::canonicalize(&input)?;
    }
    if input["kind"] != "music" {
        return Err("Backup track must have kind music".into());
    }
    Ok(Some(input))
}

fn ownership(value: &Value, legacy: bool) -> Result<Value, String> {
    let entries = value.as_array().ok_or("Invalid backup import ownership")?;
    if entries.len() > MAX_TRACKS {
        return Err("Backup contains too many ownership records".into());
    }
    let mut output = Vec::with_capacity(entries.len());
    for record in entries {
        let entity = music(record, legacy, false)?.ok_or("Invalid backup import ownership")?;
        if !entity["manual"].is_boolean() || !entity["sourceKeys"].is_array() {
            return Err("Invalid backup import ownership".into());
        }
        output.push(entity);
    }
    Ok(Value::Array(output))
}

fn sheets(value: &Value, legacy: bool, stringified: bool, v1: bool) -> Result<Value, String> {
    let list = value
        .as_array()
        .filter(|s| s.len() <= MAX_SHEETS)
        .ok_or("Invalid backup music sheet list")?;
    let mut output = Vec::with_capacity(list.len());
    let mut total = 0usize;
    for sheet in list {
        let mut record = sheet
            .as_object()
            .ok_or("Invalid backup music sheet")?
            .clone();
        owner_conflict(&record, "ownerId")?;
        let id = entity_id(&sheet["id"])?;
        let owner = if legacy {
            legacy_text(
                record
                    .get("ownerId")
                    .or_else(|| record.get("platform"))
                    .unwrap_or(&if v1 { json!("本地") } else { Value::Null }),
            )
        } else {
            if record.contains_key("platform") {
                return Err("Legacy platform in current backup".into());
            }
            sheet["ownerId"].clone()
        };
        text(&owner, 512, false)?;
        let title = if sheet["title"].is_null() {
            json!("")
        } else {
            sheet["title"].clone()
        };
        text(&title, 8192, true)?;
        let empty = Vec::new();
        let items = if sheet["musicList"].is_null() {
            &empty
        } else {
            sheet["musicList"]
                .as_array()
                .ok_or("Invalid backup music list")?
        };
        total = total
            .checked_add(items.len())
            .ok_or("Backup contains too many tracks")?;
        if total > MAX_TRACKS {
            return Err("Backup contains too many tracks".into());
        }
        let mut tracks = Vec::with_capacity(items.len());
        for item in items {
            if let Some(entity) = music(item, legacy, stringified)? {
                tracks.push(entity);
            }
        }
        if let Some(value) = record.get("importOwnership").filter(|v| !v.is_null()) {
            record.insert("importOwnership".into(), ownership(value, legacy)?);
        }
        if let Some(value) = record.get("importSources").filter(|v| !v.is_null()) {
            let sources = if legacy {
                entity_snapshot::migrate_import_sources(value)?
            } else {
                crate::playlist_sync::sources(value.clone())?;
                value.clone()
            };
            record.insert("importSources".into(), sources);
        }
        record.remove("platform");
        record.insert("ownerId".into(), owner);
        record.insert("id".into(), id);
        record.insert("title".into(), title);
        record.insert("musicList".into(), Value::Array(tracks));
        output.push(Value::Object(record));
    }
    Ok(Value::Array(output))
}

fn plugins(value: &Value) -> Result<Value, String> {
    if value.is_null() {
        return Ok(json!([]));
    }
    let list = value
        .as_array()
        .filter(|p| p.len() <= MAX_PLUGINS)
        .ok_or("Invalid backup plugin list")?;
    let mut output = Vec::new();
    for plugin in list {
        let src = legacy_text(&plugin["srcUrl"]);
        let Ok(src) = text(&src, 8192, false) else {
            continue;
        };
        // Actual network admission remains in the native workspace transport.
        if !(src.starts_with("https://") || src.starts_with("http://")) {
            continue;
        }
        let version = if plugin["version"].is_null() {
            json!("0.0.0")
        } else {
            legacy_text(&plugin["version"])
        };
        if text(&version, 128, false).is_err() {
            continue;
        }
        output.push(json!({"srcUrl":src,"version":version}));
    }
    Ok(Value::Array(output))
}

pub fn parse(value: &Value) -> Result<Value, String> {
    let object = value.as_object().ok_or("Invalid backup payload")?;
    if object.get("schema").is_none() && value["musicSheets"].is_array() {
        return Ok(
            json!({"musicSheets":sheets(&value["musicSheets"],true,false,true)?,
            "plugins":plugins(&value["plugins"])?}),
        );
    }
    if value["schema"] != SCHEMA || !value["data"].is_object() {
        return Err("Unsupported backup schema or version".into());
    }
    let version = value["version"]
        .as_u64()
        .ok_or("Unsupported backup schema or version")?;
    if !(2..=u64::from(VERSION)).contains(&version) {
        return Err("Unsupported backup schema or version".into());
    }
    let data = &value["data"];
    Ok(
        json!({"musicSheets":sheets(&data["musicSheets"],version<u64::from(VERSION),version==2,false)?,
        "plugins":plugins(data.get("plugins").unwrap_or(&value["plugins"]))?}),
    )
}

fn create_envelope(request: &Value) -> Result<Value, String> {
    let now = request.get("createdAt").cloned().unwrap_or_else(|| {
        json!(
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap_or_default()
                .as_millis() as u64
        )
    });
    Ok(json!({"schema":SCHEMA,"version":VERSION,"createdAt":now,
        "data":{"musicSheets":sheets(&request["musicSheets"],false,false,false)?,
            "plugins":plugins(&request["plugins"])?}}))
}

pub fn command(request: &Value) -> Result<Value, String> {
    command_with_limit(request, MAX_BYTES)
}

fn command_with_limit(request: &Value, limit: usize) -> Result<Value, String> {
    match request["op"].as_str() {
        Some("parse") => {
            let parsed;
            let payload = if let Some(source) = request["payload"].as_str() {
                if source.len() > limit {
                    return Err("Backup exceeds the size limit".into());
                }
                parsed = serde_json::from_str::<Value>(source).map_err(|e| e.to_string())?;
                &parsed
            } else {
                &request["payload"]
            };
            serialized_size(payload, limit)?;
            parse(payload)
        }
        Some("create") => {
            let envelope = create_envelope(request)?;
            serialized_size(&envelope, limit)?;
            Ok(envelope)
        }
        _ => Err("Invalid backup codec operation".into()),
    }
}

/// Encode the public backup response directly so create does not serialize its
/// normalized envelope once for sizing and a second time for the FFI response.
pub fn command_encoded(request: &Value) -> Result<String, String> {
    command_encoded_with_limit(request, MAX_BYTES)
}

fn command_encoded_with_limit(request: &Value, limit: usize) -> Result<String, String> {
    if request["op"] == "create" {
        let envelope = create_envelope(request)?;
        let encoded = serde_json::to_string(&envelope).map_err(|error| error.to_string())?;
        if encoded.len() > limit {
            return Err("Backup exceeds the size limit".into());
        }
        return Ok(encoded);
    }
    serde_json::to_string(&command_with_limit(request, limit)?).map_err(|error| error.to_string())
}

#[cfg(test)]
#[path = "backup_performance_tests.rs"]
mod performance_tests;

#[cfg(test)]
mod tests {
    use super::*;

    fn legacy(version: u32, tracks: Value) -> Value {
        json!({"schema":SCHEMA,"version":version,"data":{"musicSheets":[
            {"id":"list","platform":"baka","title":"List","musicList":tracks}]}})
    }

    #[test]
    fn size_counter_matches_json_utf8_and_escaped_byte_lengths_at_boundary() {
        let value = json!({"text":"音楽\n\"\\","nested":[1,true,null]});
        let encoded = value.to_string();
        assert_eq!(
            serialized_size(&value, encoded.len()).unwrap(),
            encoded.len()
        );
        assert_eq!(
            serialized_size(&value, encoded.len() - 1).unwrap_err(),
            "Backup exceeds the size limit"
        );
    }

    #[test]
    fn encoded_create_and_parse_match_the_value_response_byte_for_byte() {
        let create = json!({
            "op":"create",
            "createdAt":123,
            "musicSheets":[{"ownerId":"baka","id":"list","title":"音楽","musicList":[]}],
            "plugins":[{"srcUrl":"https://example.test/plugin.js","version":"1.2.3"}]
        });
        let expected = command(&create).unwrap().to_string();
        assert_eq!(command_encoded(&create).unwrap(), expected);

        let parse = json!({"op":"parse","payload":command(&create).unwrap()});
        let expected = command(&parse).unwrap().to_string();
        assert_eq!(command_encoded(&parse).unwrap(), expected);
    }

    #[test]
    fn legacy_aliases_migrate_once_and_preserve_typed_ids_and_opaque_metadata() {
        for version in [2, 3, 4] {
            let input = legacy(
                version,
                json!([
                {"id":7,"platform":"org.example.music","providerId":"org.example.music","custom":{"platform":"opaque","providerId":"business"}},
                {"id":"7","platform":"org.example.music"}]),
            );
            let parsed = parse(&input).unwrap();
            let sheet = &parsed["musicSheets"][0];
            assert_eq!(sheet["ownerId"], "baka");
            assert!(sheet.get("platform").is_none());
            let tracks = &sheet["musicList"];
            assert_eq!(tracks[0]["providerId"], "org.example.music");
            assert_eq!(tracks[0]["kind"], "music");
            assert_eq!(tracks[0]["custom"]["platform"], "opaque");
            assert!(tracks[0].get("platform").is_none());
            assert_eq!(tracks[0]["id"], 7);
            assert_eq!(
                tracks[1]["id"],
                if version == 2 { json!(7) } else { json!("7") }
            );
            let created =
                command(&json!({"op":"create","musicSheets":parsed["musicSheets"],"createdAt":1}))
                    .unwrap();
            assert_eq!(created["version"], 5);
            assert_eq!(
                parse(&created).unwrap()["musicSheets"],
                parsed["musicSheets"]
            );
        }
    }

    #[test]
    fn current_contract_rejects_aliases_conflicts_and_invalid_ids_without_silent_loss() {
        let conflicting = legacy(
            4,
            json!([{"id":7,"platform":"org.example.a","providerId":"org.example.b"}]),
        );
        assert!(parse(&conflicting).unwrap_err().contains("Conflicting"));
        for track in [
            json!({"providerId":"org.example.a","kind":"music","id":1,"platform":"org.example.a"}),
            json!({"providerId":"org.example.a","kind":"music","id":1.5}),
            json!({"providerId":"org.example.a","kind":"music","id":null}),
            json!({"providerId":"org.example.a","kind":"album","id":1}),
        ] {
            let input = json!({"op":"create","musicSheets":[{"ownerId":"baka","id":"list","musicList":[track]}]});
            assert!(command(&input).is_err());
        }
    }

    #[test]
    fn import_provenance_retains_membership_and_only_migrates_known_identity_root() {
        let mut input = legacy(4, json!([{"platform":"org.example.a","id":"7"}]));
        input["data"]["musicSheets"][0]["importOwnership"] = json!([
            {"platform":"org.example.a","id":"7","manual":false,"sourceKeys":["original-key"]}]);
        input["data"]["musicSheets"][0]["importSources"] = json!([
            {"providerId":"org.example.a","input":"opaque-source"}]);
        let sheet = &parse(&input).unwrap()["musicSheets"][0];
        assert_eq!(sheet["importOwnership"][0]["providerId"], "org.example.a");
        assert_eq!(sheet["importOwnership"][0]["kind"], "music");
        assert_eq!(
            sheet["importOwnership"][0]["sourceKeys"],
            json!(["original-key"])
        );
        assert_eq!(
            sheet["importSources"],
            input["data"]["musicSheets"][0]["importSources"]
        );
    }

    #[test]
    fn legacy_source_aliases_migrate_before_current_restore_validation() {
        let opaque = json!({"platform":"business","providerId":"payload"});
        let mut input = legacy(4, json!([{"platform":"p","id":7}]));
        input["data"]["musicSheets"][0]["importSources"] = json!([
            {"platform":"p","pluginHash":"p","input":"link","extra":opaque}]);
        let parsed = parse(&input).unwrap();
        let sources = &parsed["musicSheets"][0]["importSources"];
        assert_eq!(
            sources,
            &json!([{"providerId":"p","input":"link","extra":opaque}])
        );
        assert!(crate::playlist_sync::sources(sources.clone()).is_ok());
        let current = command(&json!({"op":"create","musicSheets":parsed["musicSheets"]})).unwrap();
        assert_eq!(parse(&current).unwrap(), parsed);
        for alias in ["platform", "pluginHash"] {
            let mut invalid = current.clone();
            invalid["data"]["musicSheets"][0]["importSources"][0][alias] = json!("p");
            assert!(parse(&invalid).is_err());
            assert!(
                command(&json!({"op":"create","musicSheets":invalid["data"]["musicSheets"]}))
                    .is_err()
            );
        }
        input["data"]["musicSheets"][0]["importSources"][0]["providerId"] = json!("other");
        assert!(parse(&input).is_err());
    }
}
