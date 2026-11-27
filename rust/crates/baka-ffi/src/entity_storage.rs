//! Pure batch normalization for the Dart-owned SQLite upgrade transaction.
//! This command never opens SQLite or takes a second database writer lock.
use serde::Deserialize;
use serde_json::{Value, json};

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Input {
    version: u32,
    op: String,
    entities: Vec<Value>,
    provider_ids: Option<Vec<Option<String>>>,
}
pub(super) fn command(value: Value) -> Result<Value, String> {
    let input: Input = serde_json::from_value(value).map_err(|e| e.to_string())?;
    if input.version != 1
        || input.entities.len() > 200_000
        || input
            .provider_ids
            .as_ref()
            .is_some_and(|ids| ids.len() != input.entities.len())
    {
        return Err("entity_storage_invalid_input".into());
    }
    match input.op.as_str() {
        "canonicalize" => input
            .entities
            .iter()
            .map(baka_core::entity_snapshot::canonicalize)
            .collect::<Result<Vec<_>, _>>()
            .map(|entities| json!(entities)),
        "migrateLegacy" | "migrateCollections" => Ok(json!(
            input
                .entities
                .iter()
                .enumerate()
                .map(|(i, entity)| {
                    let provider = input
                        .provider_ids
                        .as_ref()
                        .and_then(|ids| ids[i].as_deref());
                    let result = if input.op == "migrateCollections" {
                        provider
                            .ok_or_else(|| "collection_snapshot_missing_owner".into())
                            .and_then(|owner| {
                                baka_core::entity_snapshot::migrate_collection_metadata(
                                    entity, owner,
                                )
                            })
                    } else {
                        baka_core::entity_snapshot::migrate_legacy(entity, provider)
                    };
                    match result {
                        Ok(entity) => json!({"entity":entity}),
                        Err(error) => json!({"error":error}),
                    }
                })
                .collect::<Vec<_>>()
        )),
        _ => Err("entity_storage_invalid_operation".into()),
    }
}
