//! Application storage identity codec. Only known entity roots are interpreted;
//! nested provider metadata is opaque. Public plugin EntityRef stays stricter.
use crate::plugin_contract::EntityId;
use serde_json::{Value, json};

pub const LOCAL_PROVIDER_ID: &str = "__local_library__";

fn owner(value: &Value) -> Result<&str, String> {
    value
        .as_str()
        .filter(|s| !s.trim().is_empty() && s.chars().count() <= 512)
        .ok_or_else(|| "entity_snapshot_invalid_provider".into())
}

/// Validate a flat current music snapshot and normalize its typed JSON ID.
/// Application stores may retain retired provider namespaces for explicit moves.
pub fn canonicalize(value: &Value) -> Result<Value, String> {
    let (_, id) = validated_identity(value)?;
    let mut result = value.clone();
    result["id"] = Value::from(id);
    Ok(result)
}

fn validated_identity(value: &Value) -> Result<(&str, EntityId), String> {
    let object = value.as_object().ok_or("entity_snapshot_invalid_object")?;
    if object.contains_key("platform") {
        return Err("entity_snapshot_legacy_alias".into());
    }
    let provider_id = owner(&value["providerId"])?;
    if value["kind"] != "music" {
        return Err("entity_snapshot_invalid_kind".into());
    }
    let id = EntityId::try_from(value["id"].clone()).map_err(|e| e.to_string())?;
    Ok((provider_id, id))
}

/// Explicit legacy reader. A supplied SQL owner participates in conflict checks;
/// ownership is never guessed from metadata or silently reassigned.
pub fn migrate_legacy(value: &Value, stored_provider: Option<&str>) -> Result<Value, String> {
    let object = value.as_object().ok_or("entity_snapshot_invalid_object")?;
    let mut selected: Option<&str> = None;
    for candidate in [object.get("providerId"), object.get("platform")]
        .into_iter()
        .flatten()
    {
        let candidate = owner(candidate)?;
        if selected.is_some_and(|previous| previous != candidate) {
            return Err("entity_snapshot_conflicting_provider".into());
        }
        selected = Some(candidate);
    }
    if let Some(candidate) = stored_provider {
        if candidate.trim().is_empty() || candidate.chars().count() > 512 {
            return Err("entity_snapshot_invalid_provider".into());
        }
        if selected.is_some_and(|previous| previous != candidate) {
            return Err("entity_snapshot_conflicting_provider".into());
        }
        selected = Some(candidate);
    }
    let selected = selected.ok_or("entity_snapshot_missing_provider")?;
    if object.get("kind").is_some_and(|kind| kind != "music") {
        return Err("entity_snapshot_invalid_kind".into());
    }
    let mut result = object.clone();
    result.remove("platform");
    result.insert("providerId".into(), json!(selected));
    result.insert("kind".into(), json!("music"));
    canonicalize(&Value::Object(result))
}

pub fn identity(value: &Value) -> Result<(String, String), String> {
    let (provider_id, id) = validated_identity(value)?;
    Ok((
        provider_id.to_owned(),
        json!(["music", Value::from(id)]).to_string(),
    ))
}

/// Legacy playlist metadata has a separate collection owner namespace. Only
/// explicitly modeled import sources are visited; provider payloads stay opaque.
pub fn migrate_collection_metadata(value: &Value, stored_owner: &str) -> Result<Value, String> {
    let object = value
        .as_object()
        .ok_or("collection_snapshot_invalid_object")?;
    let mut metadata_owner = None;
    for field in ["ownerId", "platform"] {
        if let Some(value) = object.get(field) {
            let candidate = owner(value)?;
            if metadata_owner.is_some_and(|previous| previous != candidate) {
                return Err("collection_snapshot_conflicting_owner".into());
            }
            metadata_owner = Some(candidate);
        }
    }
    // Backup restore creates a new application-owned collection while retaining
    // the imported remote sheet metadata. Its source owner need not equal the
    // SQL collection owner; only aliases within that metadata may conflict.
    let metadata_owner = metadata_owner.unwrap_or(stored_owner);
    let mut result = object.clone();
    result.remove("platform");
    result.insert("ownerId".into(), json!(metadata_owner));
    if let Some(sources) = result.get("importSources").filter(|v| !v.is_null()) {
        let sources = migrate_import_sources(sources)?;
        result.insert("importSources".into(), sources);
    }
    Ok(Value::Object(result))
}

/// Normalize only the explicit legacy import-source list, retaining all unknown
/// source metadata and rejecting contradictory root owner aliases.
pub fn migrate_import_sources(value: &Value) -> Result<Value, String> {
    let mut sources = value.clone();
    for source in sources
        .as_array_mut()
        .ok_or("collection_snapshot_invalid_sources")?
    {
        let source = source
            .as_object_mut()
            .ok_or("collection_snapshot_invalid_source")?;
        let mut selected: Option<String> = None;
        for field in ["providerId", "pluginHash", "platform"] {
            if let Some(value) = source.get(field) {
                let candidate = owner(value)?;
                if selected
                    .as_deref()
                    .is_some_and(|previous| previous != candidate)
                {
                    return Err("collection_snapshot_conflicting_source".into());
                }
                selected = Some(candidate.into());
            }
        }
        let provider = selected.ok_or("collection_snapshot_missing_source")?;
        source.remove("platform");
        source.remove("pluginHash");
        source.insert("providerId".into(), json!(provider));
    }
    crate::playlist_sync::sources(sources.clone())?;
    Ok(sources)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn legacy_is_root_only_and_rejects_conflicting_owners() {
        let metadata = json!({"platform":"opaque","providerId":"opaque","id":null});
        let value = json!({"platform":"old","id":1.0,"nested":metadata});
        let result = migrate_legacy(&value, Some("old")).unwrap();
        assert_eq!(
            result,
            json!({"providerId":"old","kind":"music","id":1,"nested":metadata})
        );
        assert!(migrate_legacy(&value, Some("other")).is_err());
        assert!(migrate_legacy(&json!({"providerId":"a","platform":"b","id":1}), None).is_err());
        assert!(canonicalize(&value).is_err());
    }
    #[test]
    fn typed_ids_and_internal_owner_remain_distinct() {
        let numeric = json!({"providerId":LOCAL_PROVIDER_ID,"kind":"music","id":1e0});
        let text = json!({"providerId":LOCAL_PROVIDER_ID,"kind":"music","id":"1"});
        assert_ne!(identity(&numeric).unwrap(), identity(&text).unwrap());
        assert!(canonicalize(&json!({"providerId":"a","kind":"music","id":1.5})).is_err());
        assert!(
            canonicalize(&json!({"providerId":"a","kind":"music","id":9007199254740992u64}))
                .is_err()
        );
    }
    #[test]
    fn restored_collection_keeps_remote_provenance_under_application_owner() {
        let opaque = json!({"providerId":"opaque","platform":"opaque","tracks":[{"id":1}]});
        let legacy = json!({"platform":"test.remote","id":42,"extra":opaque,
            "importSources":[{"platform":"test.remote","pluginHash":"test.remote","input":"link","extra":opaque}]});
        let expected = json!({"ownerId":"test.remote","id":42,"extra":opaque,
            "importSources":[{"providerId":"test.remote","input":"link","extra":opaque}]});
        assert_eq!(
            migrate_collection_metadata(&legacy, "baka").unwrap(),
            expected
        );
        assert!(
            migrate_collection_metadata(&json!({"ownerId":"a","platform":"b"}), "baka").is_err()
        );
        assert!(
            migrate_collection_metadata(
                &json!({"importSources":[{"providerId":"a","platform":"b","input":"link"}]}),
                "baka"
            )
            .is_err()
        );
    }
    #[test]
    fn identity_borrowing_matches_canonical_snapshot_and_keeps_opaque_payload() {
        let original = json!({"providerId":"test.provider","kind":"music","id":1e0,
            "raw":{"platform":"opaque","id":999},"tracks":[{"providerId":"opaque"}]});
        let before = original.clone();
        assert_eq!(
            identity(&original).unwrap(),
            identity(&canonicalize(&original).unwrap()).unwrap()
        );
        assert_eq!(original, before);
        assert!(identity(&json!({"providerId":"a","platform":"a","kind":"music","id":1})).is_err());
    }
    #[test]
    #[ignore = "manual paired host timing; no wall-clock pass threshold"]
    fn entity_identity_borrowing_measurement() {
        use std::{hint::black_box, time::Instant};
        fn previous(value: &Value) -> (String, String) {
            let entity = canonicalize(value).unwrap();
            (
                entity["providerId"].as_str().unwrap().to_owned(),
                json!(["music", entity["id"]]).to_string(),
            )
        }
        for count in [5_000, 50_000] {
            let entities: Vec<_> = (0..count).map(|id| json!({"providerId":"test.fixture","kind":"music","id":id,
                "title":format!("Song {id}"),"artists":[{"name":"Artist"}],"album":{"name":"Album"},
                "raw":{"providerId":"opaque","platform":"opaque","qualities":["128k","320k","flac"]}})).collect();
            let expected: Vec<_> = entities.iter().map(previous).collect();
            let mut before = Vec::new();
            let mut after = Vec::new();
            for round in 0..8 {
                for optimized in if round % 2 == 0 {
                    [false, true]
                } else {
                    [true, false]
                } {
                    let start = Instant::now();
                    let result: Vec<_> = black_box(&entities)
                        .iter()
                        .map(|entity| {
                            if optimized {
                                identity(entity).unwrap()
                            } else {
                                previous(entity)
                            }
                        })
                        .collect();
                    let elapsed = start.elapsed();
                    assert_eq!(result, expected);
                    black_box(result);
                    if round != 0 {
                        if optimized {
                            after.push(elapsed)
                        } else {
                            before.push(elapsed)
                        }
                    }
                }
            }
            before.sort();
            after.sort();
            eprintln!(
                "paired entity identity {count}: clone {:.3} ms; borrowed {:.3} ms",
                before[3].as_secs_f64() * 1000.,
                after[3].as_secs_f64() * 1000.
            );
        }
    }
}
