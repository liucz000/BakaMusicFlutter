//! Cloud backup database publication shares the original CloudLibrary epoch.
//! SQLite writer waits never hold the policy lock; revoked staged writes roll back.
use super::{BakaEngine, playlist_sync_store};
use baka_core::workspace::{NetworkCapability, Permit};
use rusqlite::{Connection, OpenFlags, Transaction, TransactionBehavior, params};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    path::Path,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Input {
    version: u32,
    database: String,
    workspace_permit: Option<Permit>,
    sheets: Vec<Value>,
    plugins: Vec<Plugin>,
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Plugin {
    src_url: String,
    version: String,
}

pub(super) fn command(engine: &BakaEngine, value: Value) -> Result<Value, String> {
    let input: Input = serde_json::from_value(value).map_err(|_| "cloud_backup_invalid_input")?;
    let request = engine.plugin_network.workspace.admit_platform(
        NetworkCapability::CloudLibrary,
        input.workspace_permit.as_ref(),
    )?;
    let guard = request.guard();
    store(&input, |tx| {
        guard.publish(|| tx.commit().map_err(|e| e.to_string()))
    })
}

fn store(
    input: &Input,
    publish: impl for<'db> FnOnce(Transaction<'db>) -> Result<(), String>,
) -> Result<Value, String> {
    if input.version != 1
        || !Path::new(&input.database).is_absolute()
        || input.sheets.len() > 2000
        || input.plugins.len() > 1000
    {
        return Err("cloud_backup_invalid_input".into());
    }
    let total = input.sheets.iter().try_fold(0usize, |n, sheet| {
        let tracks = sheet["musicList"]
            .as_array()
            .ok_or("cloud_backup_invalid_tracks")?;
        n.checked_add(tracks.len())
            .filter(|n| *n <= 200_000)
            .ok_or("cloud_backup_too_large")
    })?;
    let _ = total;
    let now = i64::try_from(
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_err(|_| "cloud_backup_clock")?
            .as_millis(),
    )
    .map_err(|_| "cloud_backup_clock")?;
    let mut db = Connection::open_with_flags(&input.database, OpenFlags::SQLITE_OPEN_READ_WRITE)
        .map_err(|e| e.to_string())?;
    db.busy_timeout(Duration::from_secs(5))
        .map_err(|e| e.to_string())?;
    let tx = db
        .transaction_with_behavior(TransactionBehavior::Immediate)
        .map_err(|e| e.to_string())?;
    let schema: i64 = tx
        .pragma_query_value(None, "user_version", |r| r.get(0))
        .map_err(|e| e.to_string())?;
    if schema != 7 {
        return Err("cloud_backup_incompatible_database".into());
    }
    let mut favorites = false;
    for sheet in &input.sheets {
        if sheet.get("platform").is_some()
            || sheet["ownerId"]
                .as_str()
                .is_none_or(|s| s.trim().is_empty() || s.chars().count() > 512)
        {
            return Err("cloud_backup_invalid_sheet".into());
        }
        baka_core::plugin_contract::EntityId::try_from(sheet["id"].clone())
            .map_err(|_| "cloud_backup_invalid_sheet")?;
        let tracks = sheet["musicList"]
            .as_array()
            .ok_or("cloud_backup_invalid_tracks")?;
        if sheet["id"] == "favorite" {
            let previous: Option<i64> = tx
                .query_row("SELECT MAX(added_at) FROM favorites", [], |r| r.get(0))
                .map_err(|e| e.to_string())?;
            let base = now.max(
                previous
                    .unwrap_or(0)
                    .checked_add(1)
                    .ok_or("cloud_backup_rank_overflow")?,
            );
            for (i, track) in tracks.iter().enumerate() {
                let track = baka_core::entity_snapshot::canonicalize(track)?;
                let (provider_id, key) = identity(&track)?;
                let added = base
                    .checked_add((tracks.len() - i - 1) as i64)
                    .ok_or("cloud_backup_rank_overflow")?;
                tx.execute("INSERT OR IGNORE INTO favorites(provider_id,track_key,track_json,added_at) VALUES(?1,?2,?3,?4)", params![provider_id,key,track.to_string(),added]).map_err(|e| e.to_string())?;
            }
            favorites = true;
            continue;
        }
        let title = sheet["title"]
            .as_str()
            .ok_or("cloud_backup_invalid_title")?
            .trim();
        let mut nonce = [0u8; 16];
        getrandom::fill(&mut nonce).map_err(|_| "cloud_backup_identity_failed")?;
        let id = format!(
            "pl-{}",
            nonce
                .iter()
                .map(|byte| format!("{byte:02x}"))
                .collect::<String>()
        );
        let previous: Option<i64> = tx
            .query_row("SELECT MAX(sort) FROM playlists", [], |r| r.get(0))
            .map_err(|e| e.to_string())?;
        let rank = previous
            .map(|n| n.checked_add(1).ok_or("cloud_backup_rank_overflow"))
            .transpose()?
            .unwrap_or(0);
        let mut metadata = sheet
            .as_object()
            .ok_or("cloud_backup_invalid_sheet")?
            .clone();
        metadata.remove("musicList");
        metadata.remove("importOwnership");
        tx.execute("INSERT INTO playlists(id,owner_id,title,created_at,sort,metadata_json) VALUES(?1,'baka',?2,?3,?4,?5)", params![id,if title.is_empty() { "导入的歌单" } else { title },now,rank,Value::Object(metadata.clone()).to_string()]).map_err(|e| e.to_string())?;
        let mut existing = Vec::new();
        for (i, track) in tracks.iter().enumerate() {
            let track = baka_core::entity_snapshot::canonicalize(track)?;
            let (provider_id, key) = identity(&track)?;
            let position = i as i64 - tracks.len() as i64;
            let changed = tx.execute("INSERT OR IGNORE INTO playlist_tracks(playlist_id,provider_id,track_key,track_json,position,manual,source_keys) VALUES(?1,?2,?3,?4,?5,1,'[]')", params![id,provider_id,key,track.to_string(),position]).map_err(|e| e.to_string())?;
            if changed != 0 {
                existing.push(json!({"provider_id":provider_id,"track_key":key,"track_json":track.to_string(),"position":position,"manual":1,"source_keys":"[]"}));
            }
        }
        if metadata.get("importSources").is_some_and(|v| !v.is_null())
            || sheet.get("importOwnership").is_some_and(|v| !v.is_null())
        {
            let mut plan = json!({"existing":existing,"sources":metadata.get("importSources").filter(|v| !v.is_null()).cloned().unwrap_or(json!([])),"snapshots":[],"partial":false});
            if let Some(ownership) = sheet.get("importOwnership").filter(|v| !v.is_null()) {
                plan["restore"] = json!(true);
                plan["ownership"] = ownership.clone();
            }
            let plan = baka_core::playlist_sync::plan(&plan)?;
            playlist_sync_store::apply(&tx, &id, &plan)?;
        }
    }
    for plugin in &input.plugins {
        if plugin.src_url.is_empty()
            || plugin.src_url.chars().count() > 8192
            || plugin.version.chars().count() > 8192
        {
            return Err("cloud_backup_invalid_plugin".into());
        }
        tx.execute(
            "INSERT OR REPLACE INTO plugin_registry(src_url,version,updated_at) VALUES(?1,?2,?3)",
            params![plugin.src_url, plugin.version, now],
        )
        .map_err(|e| e.to_string())?;
    }
    publish(tx)?;
    Ok(json!({"playlistCount":input.sheets.len(),"favoritesChanged":favorites}))
}
fn identity(track: &Value) -> Result<(String, String), String> {
    baka_core::entity_snapshot::identity(track)
}

#[cfg(test)]
mod tests {
    use super::*;
    use baka_plugin_host::workspace_transport::WorkspaceTransport;
    fn fixture() -> (tempfile::TempDir, Input) {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("library.db");
        Connection::open(&path).unwrap().execute_batch("PRAGMA user_version=7;
            CREATE TABLE playlists(id TEXT PRIMARY KEY,owner_id TEXT,title TEXT,created_at INTEGER,sort INTEGER,metadata_json TEXT);
            CREATE TABLE playlist_tracks(rowid_index INTEGER PRIMARY KEY AUTOINCREMENT,playlist_id TEXT,provider_id TEXT,track_key TEXT,track_json TEXT,position INTEGER,manual INTEGER,source_keys TEXT,UNIQUE(playlist_id,provider_id,track_key));
            CREATE TABLE favorites(provider_id TEXT,track_key TEXT,track_json TEXT,added_at INTEGER,PRIMARY KEY(provider_id,track_key));
            CREATE TABLE plugin_registry(src_url TEXT PRIMARY KEY,version TEXT,updated_at INTEGER);
            CREATE TABLE history(marker TEXT); INSERT INTO history VALUES('keep');").unwrap();
        let input = serde_json::from_value(json!({"version":1,"database":path,"workspacePermit":null,
            "sheets":[{"id":"favorite","ownerId":"baka","musicList":[{"providerId":"fixture","kind":"music","id":1}]},
                {"id":"list","ownerId":"baka","title":" Restored ","importSources":null,"importOwnership":null,"musicList":[{"providerId":"fixture","kind":"music","id":1},{"providerId":"fixture","kind":"music","id":"2"},{"providerId":"fixture","kind":"music","id":1}]}],
            "plugins":[{"srcUrl":"https://fixture/plugin","version":"1"}]})).unwrap();
        (dir, input)
    }
    fn count(input: &Input, table: &str) -> i64 {
        Connection::open(&input.database)
            .unwrap()
            .query_row(&format!("SELECT COUNT(*) FROM {table}"), [], |r| r.get(0))
            .unwrap()
    }
    #[test]
    fn cloud_backup_commits_complete_payload_and_preserves_order_scalars_and_history() {
        let (_dir, input) = fixture();
        let result = store(&input, |tx| tx.commit().map_err(|e| e.to_string())).unwrap();
        assert_eq!(result["playlistCount"], 2);
        assert_eq!(count(&input, "playlists"), 1);
        assert_eq!(count(&input, "favorites"), 1);
        assert_eq!(count(&input, "plugin_registry"), 1);
        assert_eq!(count(&input, "history"), 1);
        let db = Connection::open(&input.database).unwrap();
        let mut query = db
            .prepare("SELECT track_json FROM playlist_tracks ORDER BY position,rowid_index")
            .unwrap();
        let rows: Vec<String> = query
            .query_map([], |r| r.get(0))
            .unwrap()
            .map(Result::unwrap)
            .collect();
        assert_eq!(rows.len(), 2);
        assert_eq!(serde_json::from_str::<Value>(&rows[0]).unwrap()["id"], 1);
        assert_eq!(serde_json::from_str::<Value>(&rows[1]).unwrap()["id"], "2");
    }
    #[test]
    fn cloud_backup_failure_rolls_back_every_table() {
        let (_dir, mut input) = fixture();
        input.plugins[0].src_url.clear();
        assert!(store(&input, |tx| tx.commit().map_err(|e| e.to_string())).is_err());
        for table in [
            "playlists",
            "playlist_tracks",
            "favorites",
            "plugin_registry",
        ] {
            assert_eq!(count(&input, table), 0);
        }
        assert_eq!(count(&input, "history"), 1);
    }
    fn transition(policy: &WorkspaceTransport, change: Value) {
        let revision = policy
            .command(json!({"version":1,"command":{"op":"snapshot"}}))
            .unwrap()["revision"]
            .clone();
        policy.command(json!({"version":1,"command":{"op":"commit","revision":revision,"transition":change}})).unwrap();
    }
    #[test]
    fn cloud_backup_revoked_staged_commit_rolls_back_even_after_online_reentry() {
        let (_dir, input) = fixture();
        let policy = WorkspaceTransport::default();
        policy
            .command(json!({"version":1,"command":{"op":"restore","preferences":null}}))
            .unwrap();
        transition(&policy, json!({"type":"unlock","confirmed":true}));
        transition(&policy, json!({"type":"switch","mode":"online"}));
        let token = policy
            .command(json!({"version":1,"command":{"op":"permit","capability":"cloudLibrary"}}))
            .unwrap();
        let permit: Permit = serde_json::from_value(token).unwrap();
        let request = policy
            .admit_platform(NetworkCapability::CloudLibrary, Some(&permit))
            .unwrap();
        let guard = request.guard();
        let result = store(&input, |tx| {
            // All rows have been staged. Switching cannot be blocked by this SQLite transaction.
            transition(&policy, json!({"type":"switch","mode":"local"}));
            transition(&policy, json!({"type":"switch","mode":"online"}));
            guard.publish(|| tx.commit().map_err(|e| e.to_string()))
        });
        assert!(result.unwrap_err().contains("workspace_request_expired"));
        for table in [
            "playlists",
            "playlist_tracks",
            "favorites",
            "plugin_registry",
        ] {
            assert_eq!(count(&input, table), 0);
        }
        assert!(
            policy
                .admit_platform(NetworkCapability::CloudLibrary, Some(&permit))
                .is_err()
        );
    }
    #[test]
    fn cloud_backup_missing_database_is_not_created() {
        let (dir, mut input) = fixture();
        let missing = dir.path().join("missing.db");
        input.database = missing.to_str().unwrap().into();
        assert!(store(&input, |tx| tx.commit().map_err(|e| e.to_string())).is_err());
        assert!(!missing.exists());
    }
    #[test]
    fn cloud_backup_writer_wait_retains_revoked_original_guard() {
        let (_dir, input) = fixture();
        let policy = WorkspaceTransport::default();
        policy
            .command(json!({"version":1,"command":{"op":"restore","preferences":null}}))
            .unwrap();
        transition(&policy, json!({"type":"unlock","confirmed":true}));
        transition(&policy, json!({"type":"switch","mode":"online"}));
        let token = policy
            .command(json!({"version":1,"command":{"op":"permit","capability":"cloudLibrary"}}))
            .unwrap();
        let permit: Permit = serde_json::from_value(token).unwrap();
        let request = policy
            .admit_platform(NetworkCapability::CloudLibrary, Some(&permit))
            .unwrap();
        let guard = request.guard();
        let mut lock = Connection::open(&input.database).unwrap();
        let transaction = lock
            .transaction_with_behavior(TransactionBehavior::Immediate)
            .unwrap();
        std::thread::scope(|scope| {
            let input = &input;
            let (started, ready) = std::sync::mpsc::channel();
            let worker = scope.spawn(move || {
                started.send(()).unwrap();
                store(input, |tx| {
                    guard.publish(|| tx.commit().map_err(|e| e.to_string()))
                })
            });
            ready.recv_timeout(Duration::from_secs(2)).unwrap();
            transition(&policy, json!({"type":"switch","mode":"local"}));
            transition(&policy, json!({"type":"switch","mode":"online"}));
            transaction.rollback().unwrap();
            assert!(
                worker
                    .join()
                    .unwrap()
                    .unwrap_err()
                    .contains("workspace_request_expired")
            );
        });
        for table in [
            "playlists",
            "playlist_tracks",
            "favorites",
            "plugin_registry",
        ] {
            assert_eq!(count(&input, table), 0);
        }
    }
}
