//! Durable handoff from publication recovery to ledger-owned artifact cleanup.
use super::*;
use std::path::{Path, PathBuf};

pub(super) fn schedule(
    tx: &Transaction<'_>,
    job: &Value,
    previous: Option<&Value>,
    discard: bool,
) -> Result<(), String> {
    if job["artifactKind"] != "audio" {
        return Ok(());
    }
    let task_id = string(job, "taskId")?;
    let existing: Option<String> = tx
        .query_row(
            "SELECT destinations FROM dl2_artifact_cleanup WHERE task_id=?",
            [task_id],
            |r| r.get(0),
        )
        .optional()
        .map_err(err)?;
    let mut destinations: Vec<PathBuf> = match existing {
        Some(raw) => serde_json::from_str(&raw).map_err(err)?,
        None => Vec::new(),
    };
    for snapshot in std::iter::once(job).chain(previous) {
        for value in [&snapshot["filePath"], &snapshot["request"]["filePath"]] {
            if let Some(path) = value.as_str().map(Path::new)
                && path.is_absolute()
                && path.file_name().is_some()
                && !destinations.iter().any(|old| old == path)
            {
                destinations.push(path.to_owned());
            }
        }
    }
    if !destinations.is_empty() {
        tx.execute(
            "INSERT OR REPLACE INTO dl2_artifact_cleanup VALUES (?,?,?,?)",
            params![
                task_id,
                serde_json::to_string(&destinations).map_err(err)?,
                discard,
                string(job, "generation")?
            ],
        )
        .map_err(err)?;
    }
    Ok(())
}

pub(super) fn seed_restored(tx: &Transaction<'_>) -> Result<(), String> {
    let migrated: bool = tx
        .query_row(
            "SELECT EXISTS(SELECT 1 FROM dl2_meta WHERE key='artifact_cleanup_version' AND value='1')",
            [],
            |r| r.get(0),
        )
        .map_err(err)?;
    if migrated {
        return Ok(());
    }
    for job in jobs(tx)? {
        if job["transferComplete"] == true || job["phase"] == "completed" {
            let pending: bool = tx
                .query_row(
                    "SELECT EXISTS(SELECT 1 FROM dl2_artifact_cleanup WHERE task_id=?)",
                    [string(&job, "taskId")?],
                    |r| r.get(0),
                )
                .map_err(err)?;
            // Preserve any explicit discard intent already awaiting retry.
            if !pending {
                schedule(tx, &job, None, false)?;
            }
        }
    }
    tx.execute(
        "INSERT OR REPLACE INTO dl2_meta VALUES ('artifact_cleanup_version','1')",
        [],
    )
    .map_err(err)?;
    Ok(())
}

fn active(job: &Value) -> bool {
    !job["drainingGeneration"].is_null()
        || matches!(
            job["phase"].as_str(),
            Some("admitting" | "resolving" | "transferring" | "postprocessing")
        )
}

pub(super) fn require_drained(job: &Value) -> Result<(), String> {
    if active(job) {
        Err("workers_active".into())
    } else {
        Ok(())
    }
}

/// Only called after the command transaction commits. Failed cleanup remains
/// durable and cannot change an already committed download into a failure.
pub(super) fn flush(db: &Connection) {
    let pending = (|| -> rusqlite::Result<Vec<(String, String, bool, String)>> {
        let mut q = db.prepare(
            "SELECT task_id,destinations,discard,generation FROM dl2_artifact_cleanup ORDER BY rowid",
        )?;
        q.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))?
            .collect()
    })();
    let Ok(pending) = pending else { return };
    let mut scan_cache = crate::audio_download::cleanup::ScanCache::default();
    for (id, paths, discard, generation) in pending {
        let job: rusqlite::Result<Option<String>> = db
            .query_row("SELECT snapshot FROM dl2_jobs WHERE id=?", [&id], |r| {
                r.get(0)
            })
            .optional();
        match job {
            Ok(Some(raw)) => {
                let Ok(job) = serde_json::from_str::<Value>(&raw) else {
                    continue;
                };
                if discard {
                    if job["generation"] != generation {
                        // A later retry owns its own partial now. An older
                        // discard intent must never erase that new progress.
                        let _ =
                            db.execute("DELETE FROM dl2_artifact_cleanup WHERE task_id=?", [&id]);
                        continue;
                    }
                    if active(&job) {
                        continue;
                    }
                } else if job["transferComplete"] != true && job["phase"] != "completed" {
                    continue;
                }
            }
            Ok(None) if discard => {}
            _ => continue,
        }
        let Ok(paths) = serde_json::from_str::<Vec<PathBuf>>(&paths) else {
            continue;
        };
        if crate::audio_download::cleanup::run_cached(&id, &paths, discard, &mut scan_cache).is_ok()
        {
            // Deleting the marker is itself idempotent. A failed database write
            // merely repeats harmless cleanup at the next restore/terminal event.
            let _ = db.execute("DELETE FROM dl2_artifact_cleanup WHERE task_id=?", [&id]);
        }
    }
}
