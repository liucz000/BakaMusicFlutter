//! Rust transaction for the existing application playlist database. It never
//! creates, migrates, retargets or copies an audio source.
use rusqlite::{
    Connection, OpenFlags, OptionalExtension, Transaction, TransactionBehavior, params,
};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{path::Path, time::Duration};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Input {
    pub version: u32,
    pub session: String,
    pub database: String,
    pub playlist: String,
    pub sources: Value,
    pub snapshots: Value,
}

#[derive(Deserialize)]
struct Key {
    provider_id: String,
    track_key: String,
}

#[derive(Deserialize)]
struct Row {
    provider_id: String,
    track_key: String,
    track_json: String,
    position: i64,
    manual: i64,
    source_keys: String,
}

/// SQLite takes its writer lock outside the policy lock. Stage changes in an
/// IMMEDIATE transaction; the supplied publisher linearizes COMMIT with mode
/// changes. Rejection drops the transaction and rolls back every staged row.
pub(super) fn commit(
    input: &Input,
    publish: impl for<'db> FnOnce(Transaction<'db>) -> Result<(), String>,
) -> Result<Value, String> {
    if input.version != 1
        || input.playlist.is_empty()
        || input.playlist.len() > 4000
        || !Path::new(&input.database).is_absolute()
    {
        return Err("playlist_sync_invalid_input".into());
    }
    let mut db = Connection::open_with_flags(
        &input.database,
        OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )
    .map_err(|e| e.to_string())?;
    db.busy_timeout(Duration::from_secs(5))
        .map_err(|e| e.to_string())?;
    let version: i64 = db
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .map_err(|e| e.to_string())?;
    if version != 7 {
        return Err("playlist_sync_incompatible_database".into());
    }
    let tx = db
        .transaction_with_behavior(TransactionBehavior::Immediate)
        .map_err(|e| e.to_string())?;
    let metadata: Option<String> = tx
        .query_row(
            "SELECT COALESCE(metadata_json,'{}') FROM playlists WHERE id=?1",
            [&input.playlist],
            |row| row.get(0),
        )
        .optional()
        .map_err(|e| e.to_string())?;
    let metadata: Value = serde_json::from_str(&metadata.ok_or("Playlist was deleted")?)
        .map_err(|e| e.to_string())?;
    if metadata.get("importSources") != Some(&input.sources) {
        return Err("Import sources changed; retry sync".into());
    }
    let existing = {
        let mut statement = tx.prepare("SELECT provider_id,track_key,track_json,position,manual,source_keys FROM playlist_tracks WHERE playlist_id=?1 ORDER BY position,rowid_index").map_err(|e| e.to_string())?;
        statement
            .query_map([&input.playlist], |row| {
                Ok(json!({
                    "provider_id":row.get::<_,String>(0)?,"track_key":row.get::<_,String>(1)?,
                    "track_json":row.get::<_,String>(2)?,"position":row.get::<_,i64>(3)?,
                    "manual":row.get::<_,i64>(4)?,"source_keys":row.get::<_,String>(5)?
                }))
            })
            .map_err(|e| e.to_string())?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| e.to_string())?
    };
    let plan = baka_core::playlist_sync::plan(
        &json!({"existing":existing,"sources":input.sources,"snapshots":input.snapshots}),
    )?;
    apply(&tx, &input.playlist, &plan)?;
    publish(tx)?;
    Ok(plan)
}

pub(super) fn apply(tx: &Transaction<'_>, playlist: &str, plan: &Value) -> Result<(), String> {
    for row in plan["deleted"].as_array().ok_or("invalid delete plan")? {
        let row: Key = serde_json::from_value(row.clone()).map_err(|e| e.to_string())?;
        tx.execute(
            "DELETE FROM playlist_tracks WHERE playlist_id=?1 AND provider_id=?2 AND track_key=?3",
            params![playlist, row.provider_id, row.track_key],
        )
        .map_err(|e| e.to_string())?;
    }
    for row in plan["inserted"].as_array().ok_or("invalid insert plan")? {
        let row: Row = serde_json::from_value(row.clone()).map_err(|e| e.to_string())?;
        tx.execute("INSERT INTO playlist_tracks (playlist_id,provider_id,track_key,track_json,position,manual,source_keys) VALUES (?1,?2,?3,?4,?5,?6,?7)",
            params![playlist,row.provider_id,row.track_key,row.track_json,row.position,row.manual,row.source_keys]).map_err(|e| e.to_string())?;
    }
    for row in plan["updated"].as_array().ok_or("invalid update plan")? {
        let row: Row = serde_json::from_value(row.clone()).map_err(|e| e.to_string())?;
        tx.execute("UPDATE playlist_tracks SET track_json=?4,position=?5,manual=?6,source_keys=?7 WHERE playlist_id=?1 AND provider_id=?2 AND track_key=?3",
            params![playlist,row.provider_id,row.track_key,row.track_json,row.position,row.manual,row.source_keys]).map_err(|e| e.to_string())?;
    }
    Ok(())
}
