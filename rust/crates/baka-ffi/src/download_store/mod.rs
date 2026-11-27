//! Private durable ledger. Connections are retained by the coordinator, never
//! reopened on progress callbacks. All externally observable mutations commit first.
use rusqlite::Connection;
use serde_json::{Value, json};

/// Identity is authoritative in the native ledger. Metadata may omit it at
/// admission, but may never contradict it. Legacy aliases exist only here.
pub(crate) fn track_snapshot(track: &Value, entity: &Value, legacy: bool) -> Result<Value, String> {
    let mut track = track.as_object().cloned().ok_or("invalid_download_track")?;
    track.entry("id").or_insert_with(|| entity["id"].clone());
    track.entry("kind").or_insert_with(|| json!("music"));
    let value = Value::Object(track);
    let result = if legacy {
        baka_core::entity_snapshot::migrate_legacy(&value, entity["providerId"].as_str())?
    } else {
        let mut value = value;
        value
            .as_object_mut()
            .unwrap()
            .entry("providerId")
            .or_insert_with(|| entity["providerId"].clone());
        baka_core::entity_snapshot::canonicalize(&value)?
    };
    if ["providerId", "kind", "id"]
        .iter()
        .any(|key| result[*key] != entity[*key])
    {
        return Err("download_track_identity_mismatch".into());
    }
    Ok(result)
}

fn migrate_track_snapshots(tx: &rusqlite::Transaction<'_>) -> Result<(), String> {
    let version: Option<String> = tx
        .query_row(
            "SELECT value FROM dl2_meta WHERE key='track_snapshot_version'",
            [],
            |r| r.get(0),
        )
        .optional()
        .map_err(|e| e.to_string())?;
    if version.as_deref() == Some("2") {
        return Ok(());
    }
    if version.is_some() {
        return Err("download_unsupported_track_snapshot_version".into());
    }
    let rows = {
        let mut q = tx
            .prepare("SELECT id,snapshot FROM dl2_jobs ORDER BY rowid")
            .map_err(|e| e.to_string())?;
        q.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))
            .map_err(|e| e.to_string())?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| e.to_string())?
    };
    for (id, snapshot) in rows {
        let mut job: Value = serde_json::from_str(&snapshot).map_err(|e| e.to_string())?;
        job["track"] = track_snapshot(&job["track"], &job["entity"], true)?;
        job["trackSnapshotVersion"] = json!(2);
        tx.execute(
            "UPDATE dl2_jobs SET snapshot=?1 WHERE id=?2",
            rusqlite::params![job.to_string(), id],
        )
        .map_err(|e| e.to_string())?;
    }
    tx.execute(
        "INSERT INTO dl2_meta(key,value) VALUES('track_snapshot_version','2')",
        [],
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}
use rusqlite::OptionalExtension;

pub(crate) fn open(path: &str) -> Result<Connection, String> {
    let existing = std::path::Path::new(path).exists();
    let mut connection = Connection::open(path).map_err(|e| e.to_string())?;
    connection
        .busy_timeout(std::time::Duration::from_secs(5))
        .map_err(|e| e.to_string())?;
    connection.execute_batch("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL;
      CREATE TABLE IF NOT EXISTS dl2_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
      INSERT OR IGNORE INTO dl2_meta VALUES ('epoch','1');
      INSERT OR IGNORE INTO dl2_meta VALUES ('ready','false');
      INSERT OR IGNORE INTO dl2_meta VALUES ('concurrency','2');
      CREATE TABLE IF NOT EXISTS dl2_allocated_ids (id TEXT PRIMARY KEY);
      CREATE TABLE IF NOT EXISTS dl2_jobs (id TEXT PRIMARY KEY, request_key TEXT NOT NULL, canonical TEXT NOT NULL, phase TEXT NOT NULL, snapshot TEXT NOT NULL);
      CREATE INDEX IF NOT EXISTS dl2_pending ON dl2_jobs(phase);
      CREATE INDEX IF NOT EXISTS dl2_request ON dl2_jobs(request_key);
      CREATE TABLE IF NOT EXISTS dl2_commands (epoch TEXT NOT NULL, id TEXT NOT NULL, payload TEXT NOT NULL, result TEXT NOT NULL, PRIMARY KEY(epoch,id));
      CREATE TABLE IF NOT EXISTS dl2_events (id TEXT PRIMARY KEY, payload TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS dl2_legacy (run TEXT NOT NULL, legacy TEXT NOT NULL, original TEXT NOT NULL, job TEXT, PRIMARY KEY(run,legacy));
      CREATE TABLE IF NOT EXISTS dl2_blocks (key TEXT PRIMARY KEY, revision TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS dl2_artifact_cleanup (task_id TEXT PRIMARY KEY, destinations TEXT NOT NULL, discard INTEGER NOT NULL, generation TEXT NOT NULL);
    ").map_err(|e| e.to_string())?;
    {
        let tx = connection.transaction().map_err(|e| e.to_string())?;
        migrate_track_snapshots(&tx)?;
        if existing {
            let previous: String = tx
                .query_row("SELECT value FROM dl2_meta WHERE key='epoch'", [], |r| {
                    r.get(0)
                })
                .map_err(|e| e.to_string())?;
            let value: u64 = previous.parse().map_err(|_| "invalid_command_epoch")?;
            if previous != value.to_string() {
                return Err("invalid_command_epoch".into());
            }
            let next = value.checked_add(1).ok_or("counter_exhausted")?.to_string();
            tx.execute("UPDATE dl2_meta SET value=? WHERE key='epoch'", [next])
                .map_err(|e| e.to_string())?;
            tx.execute("DELETE FROM dl2_commands", [])
                .map_err(|e| e.to_string())?;
        }
        tx.commit().map_err(|e| e.to_string())?;
    }
    Ok(connection)
}

#[cfg(test)]
mod tests {
    use super::*;
    fn fixture() -> (tempfile::TempDir, String) {
        let dir = tempfile::tempdir().unwrap();
        let path = dir
            .path()
            .join("legacy.sqlite")
            .to_string_lossy()
            .into_owned();
        let db = open(&path).unwrap();
        db.execute(
            "DELETE FROM dl2_meta WHERE key='track_snapshot_version'",
            [],
        )
        .unwrap();
        (dir, path)
    }
    fn insert(db: &Connection, id: &str, track: Value) -> Value {
        let job = json!({"taskId":id,"entity":{"providerId":"org.example.music","kind":"music","id":7},
            "track":track,"generation":"18446744073709551614","revision":"9007199254740993",
            "operationSeq":"11","phase":"completed","filePath":"untouched.flac"});
        db.execute(
            "INSERT INTO dl2_jobs VALUES(?1,'old-request','old-canonical','completed',?2)",
            rusqlite::params![id, job.to_string()],
        )
        .unwrap();
        job
    }
    #[test]
    fn restart_canonicalizes_only_metadata_root_without_changing_ledger_identity() {
        let (_dir, path) = fixture();
        let db = Connection::open(&path).unwrap();
        let opaque = json!({"providerId":"business","platform":"business","raw":[1,"2"]});
        let original = insert(
            &db,
            "stable-job",
            json!({"platform":"org.example.music","id":7,"custom":opaque,"business":[1,"2"]}),
        );
        drop(db);
        let db = open(&path).unwrap();
        let (request, canon, snapshot): (String, String, String) = db
            .query_row(
                "SELECT request_key,canonical,snapshot FROM dl2_jobs",
                [],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .unwrap();
        let migrated: Value = serde_json::from_str(&snapshot).unwrap();
        assert_eq!(
            (request.as_str(), canon.as_str()),
            ("old-request", "old-canonical")
        );
        for key in [
            "taskId",
            "entity",
            "generation",
            "revision",
            "operationSeq",
            "phase",
            "filePath",
        ] {
            assert_eq!(migrated[key], original[key]);
        }
        assert_eq!(migrated["track"]["custom"], opaque);
        assert_eq!(migrated["track"]["providerId"], "org.example.music");
        assert_eq!(migrated["track"]["kind"], "music");
        assert_eq!(migrated["trackSnapshotVersion"], 2);
        assert!(migrated["track"].get("platform").is_none());
        drop(db);
        let db = open(&path).unwrap();
        assert_eq!(
            db.query_row("SELECT snapshot FROM dl2_jobs", [], |r| r
                .get::<_, String>(0))
                .unwrap(),
            snapshot
        );
    }
    #[test]
    fn conflicting_legacy_snapshot_rolls_back_all_rows_and_version_for_retry() {
        let (_dir, path) = fixture();
        let db = Connection::open(&path).unwrap();
        let first = insert(&db, "first", json!({"platform":"org.example.music","id":7}));
        insert(&db, "conflict", json!({"platform":"other","id":7}));
        drop(db);
        assert!(open(&path).is_err());
        let db = Connection::open(&path).unwrap();
        assert_eq!(
            db.query_row("SELECT snapshot FROM dl2_jobs WHERE id='first'", [], |r| {
                r.get::<_, String>(0)
            })
            .unwrap(),
            first.to_string()
        );
        assert_eq!(
            db.query_row(
                "SELECT COUNT(*) FROM dl2_meta WHERE key='track_snapshot_version'",
                [],
                |r| r.get::<_, i64>(0)
            )
            .unwrap(),
            0
        );
        db.execute("DELETE FROM dl2_jobs WHERE id='conflict'", [])
            .unwrap();
        drop(db);
        assert!(open(&path).is_ok());
    }
}
