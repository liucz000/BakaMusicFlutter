//! Version 2 durable command boundary.
//!
//! Envelope: `{version:2,storePath:absolute,command:{op,...}}`. Mutations
//! require commandId and commandEpoch (open returns the current epoch). Replaying
//! identical commands returns their committed response; conflicting payloads fail.
//! open/list -> {version,commandEpoch,restoreReady,jobs}. restore {ready:true}
//! releases the process restore barrier. enqueue {job:{entity,artifactKind,
//! request,track}} -> {job}. next -> {job,operation} (null when unavailable).
//! retry/cancel/remove/suspend require taskId and expectedRevision. event requires
//! eventId/taskId/generation/operationSeq/phase, optional receivedBytes/totalBytes,
//! error and dependency {key,revision}. Returned counters are canonical strings.
//! import {migrationRunId,records:[{legacyId,job,phase?,filePath?}]} stores a
//! sanitized migration mapping. Originals remain in the old preference recovery
//! source; callers must retain that source. beginRestore closes the barrier,
//! restore asserts all old platform writers have drained, fences active jobs and
//! opens it. resume requeues suspended work without resetting retry budgets.
//! Audio retry may refresh request.requestedQuality/request.qualityPolicy after
//! writers drain; already transferred audio retains its requested quality.
mod cleanup;
#[cfg(test)]
mod cleanup_tests;
use crate::download_store;
use baka_core::download::{DownloadRequestKind, JobId, ResourceIdentity};
use rusqlite::{Connection, OptionalExtension, Transaction, params};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, HashMap};
use std::sync::{Mutex, OnceLock};

static STORES: OnceLock<Mutex<HashMap<String, Connection>>> = OnceLock::new();
static READY: OnceLock<Mutex<std::collections::HashSet<String>>> = OnceLock::new();
fn err(error: impl std::fmt::Display) -> String {
    format!("download_store: {error}")
}
fn string<'a>(value: &'a Value, key: &str) -> Result<&'a str, String> {
    value[key]
        .as_str()
        .filter(|v| !v.is_empty())
        .ok_or_else(|| format!("invalid_{key}"))
}
fn number(value: &Value, key: &str) -> Result<u64, String> {
    let s = string(value, key)?;
    let n: u64 = s.parse().map_err(|_| format!("invalid_{key}"))?;
    if n.to_string() != s {
        return Err(format!("invalid_{key}"));
    }
    Ok(n)
}
fn bump(value: &mut Value, key: &str) -> Result<(), String> {
    value[key] = number(value, key)?
        .checked_add(1)
        .ok_or("counter_exhausted")?
        .to_string()
        .into();
    Ok(())
}
fn canonical(value: &Value) -> String {
    fn sorted(v: &Value) -> Value {
        match v {
            Value::Object(o) => Value::Object(
                o.iter()
                    .map(|(k, v)| (k.clone(), sorted(v)))
                    .collect::<BTreeMap<_, _>>()
                    .into_iter()
                    .collect(),
            ),
            Value::Array(a) => Value::Array(a.iter().map(sorted).collect()),
            _ => v.clone(),
        }
    }
    // Replay records retain a digest, never raw command/event payloads (imports
    // can contain old protected data and rejected patch fields are not persisted).
    Sha256::digest(sorted(value).to_string().as_bytes())
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}
fn meta(tx: &Connection, key: &str) -> Result<String, String> {
    tx.query_row("SELECT value FROM dl2_meta WHERE key=?", [key], |r| {
        r.get(0)
    })
    .map_err(err)
}
fn jobs(tx: &Connection) -> Result<Vec<Value>, String> {
    let mut q = tx
        .prepare("SELECT snapshot FROM dl2_jobs ORDER BY rowid")
        .map_err(err)?;
    q.query_map([], |r| r.get::<_, String>(0))
        .map_err(err)?
        .map(|r| serde_json::from_str(&r.map_err(err)?).map_err(err))
        .collect()
}
fn load(tx: &Connection, id: &str) -> Result<Value, String> {
    JobId::parse(id).map_err(err)?;
    let s: String = tx
        .query_row("SELECT snapshot FROM dl2_jobs WHERE id=?", [id], |r| {
            r.get(0)
        })
        .optional()
        .map_err(err)?
        .ok_or("unknown_job")?;
    serde_json::from_str(&s).map_err(err)
}
fn save(tx: &Transaction<'_>, job: &Value) -> Result<(), String> {
    tx.execute(
        "UPDATE dl2_jobs SET phase=?,snapshot=? WHERE id=?",
        params![
            string(job, "phase")?,
            job.to_string(),
            string(job, "taskId")?
        ],
    )
    .map_err(err)?;
    Ok(())
}
fn projection(input: &Value) -> Result<Value, String> {
    // Reject credential-bearing input rather than silently retaining it in JSON.
    fn safe(v: &Value) -> bool {
        match v {
            Value::Object(o) => o.iter().all(|(k, v)| {
                ![
                    "url",
                    "headers",
                    "cookie",
                    "token",
                    "ekey",
                    "permit",
                    "lease",
                    "authorization",
                    "signedurl",
                ]
                .contains(&k.to_ascii_lowercase().as_str())
                    && safe(v)
            }),
            Value::Array(a) => a.iter().all(safe),
            _ => true,
        }
    }
    let mut result = json!({});
    for key in ["entity", "artifactKind", "request", "track"] {
        if !input[key].is_null() {
            result[key] = input[key].clone();
        }
    }
    if !safe(&result) {
        return Err("unsafe_job_payload".into());
    }
    if !result["request"].is_object() || !result["track"].is_object() {
        return Err("invalid_job_payload".into());
    }
    Ok(result)
}

fn refresh_retry_request(job: &mut Value, cmd: &Value) -> Result<(), String> {
    let Some(request) = cmd.get("request") else {
        return Ok(());
    };
    let fields = request.as_object().ok_or("invalid_retry_request")?;
    if job["artifactKind"] != "audio"
        || fields
            .keys()
            .any(|key| !matches!(key.as_str(), "requestedQuality" | "qualityPolicy"))
    {
        return Err("invalid_retry_request".into());
    }
    cleanup::require_drained(job)?;
    if fields.contains_key("requestedQuality") {
        let quality = string(request, "requestedQuality")?;
        if quality.len() > 256 {
            return Err("invalid_requestedQuality".into());
        }
        if job["transferComplete"] == true && job["request"]["requestedQuality"] != quality {
            return Err("download_quality_change_after_transfer".into());
        }
    }
    if fields.contains_key("qualityPolicy")
        && !matches!(
            request["qualityPolicy"].as_str(),
            Some("lower" | "higher" | "skip")
        )
    {
        return Err("invalid_qualityPolicy".into());
    }
    for (key, value) in fields {
        job["request"][key] = value.clone();
    }
    Ok(())
}
fn enqueue(tx: &Transaction<'_>, input: &Value, dedupe: bool) -> Result<Value, String> {
    let mut job = projection(input)?;
    let identity =
        ResourceIdentity::new(serde_json::from_value(job["entity"].clone()).map_err(err)?)
            .map_err(err)?;
    let kind = match string(&job, "artifactKind")? {
        "audio" => DownloadRequestKind::Audio,
        "video" => DownloadRequestKind::Video {
            quality: string(&job["request"], "requestedQuality")?.to_owned(),
        },
        _ => return Err("invalid_artifactKind".into()),
    };
    let key = identity.request_key(&kind);
    job["entity"] = serde_json::to_value(identity.entity()).map_err(err)?;
    job["track"] = download_store::track_snapshot(&job["track"], &job["entity"], false)?;
    job["trackSnapshotVersion"] = json!(2);
    let canon = identity.canonical_json();
    if dedupe {
        let existing: Option<(String,String)>=tx.query_row("SELECT snapshot,canonical FROM dl2_jobs WHERE request_key=? ORDER BY rowid LIMIT 1",[&key],|r| Ok((r.get(0)?,r.get(1)?))).optional().map_err(err)?;
        if let Some((snapshot, old)) = existing {
            if old != canon {
                return Err("identity_digest_collision".into());
            }
            return serde_json::from_str(&snapshot).map_err(err);
        }
    }
    let allocated = (0..64)
        .find_map(|_| {
            let mut entropy = [0; 16];
            if let Err(error) = getrandom::fill(&mut entropy) {
                return Some(Err(err(error)));
            }
            let id = JobId::from_entropy(entropy).as_str().to_owned();
            match tx.execute("INSERT OR IGNORE INTO dl2_allocated_ids VALUES (?)", [&id]) {
                Ok(1) => Some(Ok(id)),
                Ok(_) => None,
                Err(error) => Some(Err(err(error))),
            }
        })
        .ok_or("download_identity_exhausted")??;
    job["taskId"] = allocated.into();
    job["generation"] = "1".into();
    job["revision"] = "1".into();
    job["operationSeq"] = "0".into();
    job["phase"] = "queued".into();
    job["receivedBytes"] = 0.into();
    job["totalBytes"] = Value::Null;
    job["retryCount"] = "0".into();
    job["automaticRetryCount"] = "0".into();
    let blocked: Option<String> = tx.query_row(
        "SELECT snapshot FROM dl2_jobs WHERE phase='blocked' AND json_extract(snapshot,'$.entity.providerId')=? AND (json_extract(snapshot,'$.error.scope') IN ('provider','resolver','binding') OR (json_extract(snapshot,'$.error.scope')='capability' AND json_extract(snapshot,'$.artifactKind')=?)) ORDER BY rowid LIMIT 1",
        params![identity.entity().provider_id(),string(&job,"artifactKind")?], |r| r.get(0),
    ).optional().map_err(err)?;
    if let Some(blocked) = blocked {
        let blocked: Value = serde_json::from_str(&blocked).map_err(err)?;
        if matches!(
            blocked["error"]["scope"].as_str(),
            Some("provider" | "resolver" | "binding" | "capability")
        ) {
            job["phase"] = "blocked".into();
            job["dependency"] = blocked["dependency"].clone();
            job["error"] = blocked["error"].clone();
        }
    }
    tx.execute(
        "INSERT INTO dl2_jobs VALUES (?,?,?,?,?)",
        params![
            string(&job, "taskId")?,
            key,
            canon,
            string(&job, "phase")?,
            job.to_string()
        ],
    )
    .map_err(err)?;
    Ok(job)
}

pub(crate) fn command(envelope: Value) -> Result<Value, String> {
    if envelope["version"] != 2 {
        return Err("unsupported_contract".into());
    }
    let path = string(&envelope, "storePath")?;
    if !std::path::Path::new(path).is_absolute() {
        return Err("invalid_storePath".into());
    }
    let location = std::path::Path::new(path);
    let normalized = std::fs::canonicalize(location.parent().ok_or("invalid_storePath")?)
        .map_err(err)?
        .join(location.file_name().ok_or("invalid_storePath")?);
    let normalized = normalized.to_str().ok_or("invalid_storePath")?.to_owned();
    let path = normalized.as_str();
    let cmd = &envelope["command"];
    let op = string(cmd, "op")?;
    let mut stores = STORES.get_or_init(Default::default).lock().map_err(err)?;
    if !stores.contains_key(path) {
        if stores.len() >= 32 {
            return Err("download_store_limit".into());
        }
        stores.insert(path.into(), download_store::open(path)?);
        READY
            .get_or_init(Default::default)
            .lock()
            .map_err(err)?
            .remove(path);
    }
    let connection = stores.get_mut(path).ok_or("store_unavailable")?;
    let tx = connection.transaction().map_err(err)?;
    let epoch = meta(&tx, "epoch")?;
    let process_ready = READY
        .get_or_init(Default::default)
        .lock()
        .map_err(err)?
        .contains(path);
    if op == "open" || op == "list" {
        return Ok(
            json!({"version":2,"commandEpoch":epoch,"restoreReady":process_ready,"jobs":jobs(&tx)?}),
        );
    }
    let id = string(cmd, "commandId")?;
    let cmd_epoch = string(cmd, "commandEpoch")?;
    number(cmd, "commandEpoch")?;
    if cmd_epoch != epoch {
        return Err("expired_unknown".into());
    }
    let payload = canonical(cmd);
    let replay: Option<(String, String)> = tx
        .query_row(
            "SELECT payload,result FROM dl2_commands WHERE epoch=? AND id=?",
            params![epoch, id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()
        .map_err(err)?;
    if let Some((old, response)) = replay {
        if old != payload {
            return Err("command_conflict".into());
        }
        return serde_json::from_str(&response).map_err(err);
    }
    let mut out = match op {
        "enqueue" => json!({"job":enqueue(&tx,&cmd["job"],true)?}),
        "beginRestore" => json!({"restoreReady":false}),
        "restore" => {
            if cmd["ready"] != true {
                return Err("invalid_ready".into());
            }
            for mut job in jobs(&tx)? {
                let draining = !job["drainingGeneration"].is_null();
                job["drainingGeneration"] = Value::Null;
                job["drainingOperationSeq"] = Value::Null;
                if matches!(
                    job["phase"].as_str(),
                    Some("admitting" | "resolving" | "transferring" | "postprocessing")
                ) {
                    bump(&mut job, "generation")?;
                    bump(&mut job, "revision")?;
                    job["phase"] = "suspended".into();
                    job["operationSeq"] = "0".into();
                    save(&tx, &job)?;
                } else if draining {
                    bump(&mut job, "revision")?;
                    save(&tx, &job)?;
                }
            }
            cleanup::seed_restored(&tx)?;
            json!({"restoreReady":true})
        }
        "configure" => {
            let n = cmd["concurrency"]
                .as_u64()
                .filter(|n| (1..=32).contains(n))
                .ok_or("invalid_concurrency")?;
            tx.execute(
                "UPDATE dl2_meta SET value=? WHERE key='concurrency'",
                [n.to_string()],
            )
            .map_err(err)?;
            json!({"concurrency":n})
        }
        "close" => {
            let active:i64=tx.query_row("SELECT COUNT(*) FROM dl2_jobs WHERE phase IN ('admitting','resolving','transferring','postprocessing') OR json_extract(snapshot,'$.drainingGeneration') IS NOT NULL",[],|r|r.get(0)).map_err(err)?;
            if active != 0 {
                return Err("workers_active".into());
            }
            json!({"closed":true})
        }
        "next" => {
            if !process_ready {
                return Err("restore_barrier".into());
            }
            let active:i64=tx.query_row("SELECT COUNT(*) FROM dl2_jobs WHERE phase IN ('admitting','resolving','transferring','postprocessing')",[],|r|r.get(0)).map_err(err)?;
            let limit: i64 = meta(&tx, "concurrency")?.parse().map_err(err)?;
            let candidate: Option<String> = if active < limit {
                tx.query_row("SELECT snapshot FROM dl2_jobs WHERE (phase='queued' OR (phase='waiting_retry' AND json_extract(snapshot,'$.nextEligibleAt')<=?)) AND json_extract(snapshot,'$.drainingGeneration') IS NULL ORDER BY rowid LIMIT 1",[i64::try_from(now_ms()).unwrap_or(i64::MAX)],|r|r.get(0)).optional().map_err(err)?
            } else {
                None
            };
            if active >= limit {
                json!({"job":null,"operation":null})
            } else if let Some(candidate) = candidate {
                let mut job: Value = serde_json::from_str(&candidate).map_err(err)?;
                if job["phase"] == "waiting_retry" {
                    bump(&mut job, "generation")?;
                    job["operationSeq"] = "0".into();
                }
                bump(&mut job, "operationSeq")?;
                bump(&mut job, "revision")?;
                job["phase"] = "admitting".into();
                save(&tx, &job)?;
                json!({"operation":{"taskId":job["taskId"],"generation":job["generation"],"operationSeq":job["operationSeq"]},"job":job})
            } else {
                json!({"job":null,"operation":null})
            }
        }
        "event" => event(&tx, cmd)?,
        "discardPartials" => {
            let job = load(&tx, string(cmd, "taskId")?)?;
            if string(cmd, "expectedRevision")? != string(&job, "revision")? {
                return Err("revision_conflict".into());
            }
            cleanup::require_drained(&job)?;
            cleanup::schedule(&tx, &job, None, true)?;
            json!({"job":job})
        }
        "retry" | "resume" | "recheck" | "cancel" | "remove" | "suspend" => {
            let mut job = load(&tx, string(cmd, "taskId")?)?;
            if string(cmd, "expectedRevision")? != string(&job, "revision")? {
                return Err("revision_conflict".into());
            }
            if op == "recheck" {
                if job["phase"] != "blocked"
                    || job["dependency"]["revision"] == cmd["dependencyRevision"]
                {
                    return Err("dependency_unchanged".into());
                }
                string(cmd, "dependencyRevision")?;
            }
            if op == "remove"
                && (!job["drainingGeneration"].is_null()
                    || matches!(
                        job["phase"].as_str(),
                        Some("admitting" | "resolving" | "transferring" | "postprocessing")
                    ))
            {
                return Err("workers_active".into());
            }
            if op == "retry"
                && !matches!(
                    job["phase"].as_str(),
                    Some("failed" | "cancelled" | "blocked" | "suspended" | "waiting_retry")
                )
            {
                return Err("invalid_transition".into());
            }
            if op == "retry" {
                refresh_retry_request(&mut job, cmd)?;
            }
            if op == "resume" && job["phase"] != "suspended" {
                return Err("invalid_transition".into());
            }
            if matches!(
                job["phase"].as_str(),
                Some("admitting" | "resolving" | "transferring" | "postprocessing")
            ) {
                job["drainingGeneration"] = job["generation"].clone();
                job["drainingOperationSeq"] = job["operationSeq"].clone();
            }
            bump(&mut job, "generation")?;
            bump(&mut job, "revision")?;
            job["operationSeq"] = "0".into();
            if op == "remove" {
                cleanup::schedule(&tx, &job, None, true)?;
                tx.execute("DELETE FROM dl2_jobs WHERE id=?", [string(&job, "taskId")?])
                    .map_err(err)?;
                json!({"removed":job["taskId"]})
            } else {
                job["phase"] = match op {
                    "retry" | "resume" | "recheck" => "queued",
                    "cancel" => "cancelled",
                    _ => "suspended",
                }
                .into();
                if op == "retry" {
                    bump(&mut job, "retryCount")?;
                    job["automaticRetryCount"] = "0".into();
                    job["error"] = Value::Null;
                }
                save(&tx, &job)?;
                json!({"job":job})
            }
        }
        "rotateEpoch" => {
            let next = number(cmd, "commandEpoch")?
                .checked_add(1)
                .ok_or("counter_exhausted")?
                .to_string();
            tx.execute("UPDATE dl2_meta SET value=? WHERE key='epoch'", [&next])
                .map_err(err)?;
            json!({"commandEpoch":next})
        }
        "import" => import(&tx, cmd)?,
        "migrateProviderIdentities" => migrate_provider_identities(&tx, cmd)?,
        _ => return Err("unsupported_operation".into()),
    };
    out["version"] = 2.into();
    tx.execute(
        "INSERT INTO dl2_commands VALUES (?,?,?,?)",
        params![epoch, id, payload, out.to_string()],
    )
    .map_err(err)?;
    let count: i64 = tx
        .query_row("SELECT COUNT(*) FROM dl2_commands", [], |r| r.get(0))
        .map_err(err)?;
    if count >= 4096 && op != "rotateEpoch" {
        let next = epoch
            .parse::<u64>()
            .map_err(err)?
            .checked_add(1)
            .ok_or("counter_exhausted")?
            .to_string();
        tx.execute("UPDATE dl2_meta SET value=? WHERE key='epoch'", [&next])
            .map_err(err)?;
        tx.execute("DELETE FROM dl2_commands WHERE epoch=?", [&epoch])
            .map_err(err)?;
        out["commandEpoch"] = next.into();
    }
    if op == "restore" {
        tx.execute("DELETE FROM dl2_events", []).map_err(err)?;
    }
    tx.commit().map_err(err)?;
    if op == "restore" {
        READY
            .get_or_init(Default::default)
            .lock()
            .map_err(err)?
            .insert(path.into());
    }
    if op == "beginRestore" || op == "close" {
        READY
            .get_or_init(Default::default)
            .lock()
            .map_err(err)?
            .remove(path);
    }
    if matches!(op, "restore" | "remove" | "discardPartials" | "close")
        || (op == "event"
            && out["accepted"] == true
            && (cmd["patch"]["transferComplete"] == true || cmd["phase"] == "drained"))
    {
        cleanup::flush(connection);
    }
    if op == "close" {
        stores.remove(path);
    }
    Ok(out)
}

fn event(tx: &Transaction<'_>, cmd: &Value) -> Result<Value, String> {
    let event_id = string(cmd, "eventId")?;
    let mut event_payload = cmd.clone();
    if let Some(o) = event_payload.as_object_mut() {
        o.remove("commandId");
        o.remove("commandEpoch");
    }
    let payload = canonical(&event_payload);
    let old: Option<String> = tx
        .query_row(
            "SELECT payload FROM dl2_events WHERE id=?",
            [event_id],
            |r| r.get(0),
        )
        .optional()
        .map_err(err)?;
    if let Some(old) = old {
        if old != payload {
            return Err("event_conflict".into());
        }
        return Ok(json!({"accepted":false,"duplicate":true}));
    }
    let mut job = load(tx, string(cmd, "taskId")?)?;
    number(cmd, "generation")?;
    number(cmd, "operationSeq")?;
    if cmd["phase"] == "drained" {
        let matches = job["drainingGeneration"] == cmd["generation"]
            && job["drainingOperationSeq"] == cmd["operationSeq"];
        if matches {
            job["drainingGeneration"] = Value::Null;
            job["drainingOperationSeq"] = Value::Null;
            bump(&mut job, "revision")?;
            save(tx, &job)?;
        }
        tx.execute(
            "INSERT INTO dl2_events VALUES (?,?)",
            params![event_id, payload],
        )
        .map_err(err)?;
        return Ok(json!({"accepted":matches,"job":job}));
    }
    if cmd["generation"] != job["generation"]
        || cmd["operationSeq"] != job["operationSeq"]
        || job["operationSeq"] == "0"
    {
        return Ok(json!({"accepted":false,"stale":true}));
    }
    let previous = job.clone();
    let old_phase = string(&job, "phase")?;
    let phase = string(cmd, "phase")?;
    if !matches!(
        old_phase,
        "admitting" | "resolving" | "transferring" | "postprocessing"
    ) {
        return Ok(json!({"accepted":false,"stale":true}));
    }
    let rank = |p: &str| match p {
        "admitting" => 0,
        "resolving" => 1,
        "transferring" => 2,
        "postprocessing" => 3,
        "completed" => 4,
        _ => -1,
    };
    if !(matches!(phase, "failed" | "blocked" | "suspended" | "waiting_retry")
        || rank(phase) >= rank(old_phase))
    {
        return Err("invalid_transition".into());
    }
    if phase == "completed" && old_phase != "postprocessing" {
        return Err("invalid_transition".into());
    }
    for key in ["receivedBytes", "totalBytes"] {
        if !cmd[key].is_null() {
            let n = cmd[key].as_u64().ok_or_else(|| format!("invalid_{key}"))?;
            job[key] = n.into();
        }
    }
    job["phase"] = phase.into();
    if matches!(phase, "failed" | "waiting_retry" | "suspended" | "blocked") {
        job["drainingGeneration"] = job["generation"].clone();
        job["drainingOperationSeq"] = job["operationSeq"].clone();
    }
    if phase == "waiting_retry" {
        let count = number(&job, "automaticRetryCount")?;
        if count >= 2 {
            job["phase"] = "failed".into();
        } else {
            bump(&mut job, "automaticRetryCount")?;
            // Retry-After cannot shorten the persisted bounded backoff.
            let delay = if count == 0 { 10_000 } else { 30_000 };
            let due = now_ms()
                .saturating_add(delay)
                .max(cmd["nextEligibleAt"].as_u64().unwrap_or(0));
            job["nextEligibleAt"] = due.into();
        }
    }
    if let Some(patch) = cmd["patch"].as_object() {
        for key in [
            "filePath",
            "actualQuality",
            "transferComplete",
            "nativePhase",
            "warnings",
            "trackMetadata",
            "sourceDependency",
        ] {
            if let Some(value) = patch.get(key) {
                // Reuse the credential filter even for nested metadata/warnings.
                projection(&json!({"request":{},"track":{key:value}}))?;
                job[key] = value.clone();
            }
        }
    }
    if !cmd["error"].is_null() {
        job["error"] = projection_error(&cmd["error"])?;
    }
    if phase == "blocked" {
        let dep = &cmd["dependency"];
        let key = string(dep, "key")?;
        let revision = string(dep, "revision")?;
        tx.execute(
            "INSERT OR REPLACE INTO dl2_blocks VALUES (?,?)",
            params![key, revision],
        )
        .map_err(err)?;
        job["dependency"] = dep.clone();
        for mut other in jobs(tx)? {
            if matches!(
                job["error"]["scope"].as_str(),
                Some("provider" | "resolver" | "binding" | "capability")
            ) && other["phase"] == "queued"
                && other["entity"]["providerId"] == job["entity"]["providerId"]
                && (job["error"]["scope"] != "capability"
                    || other["artifactKind"] == job["artifactKind"])
            {
                other["phase"] = "blocked".into();
                other["dependency"] = dep.clone();
                other["error"] = job["error"].clone();
                bump(&mut other, "revision")?;
                save(tx, &other)?;
            }
        }
    }
    bump(&mut job, "revision")?;
    save(tx, &job)?;
    if cmd["patch"]["transferComplete"] == true {
        cleanup::schedule(tx, &job, Some(&previous), false)?;
    }
    tx.execute(
        "INSERT INTO dl2_events VALUES (?,?)",
        params![event_id, payload],
    )
    .map_err(err)?;
    Ok(json!({"accepted":true,"job":job}))
}
fn projection_error(input: &Value) -> Result<Value, String> {
    let mut out = json!({});
    for k in [
        "code",
        "stage",
        "scope",
        "retryDisposition",
        "dependencyRevision",
        "retryAfter",
    ] {
        if !input[k].is_null() {
            if k == "retryAfter" {
                if !input[k].is_u64() {
                    return Err("invalid_error".into());
                }
            } else if !input[k].as_str().is_some_and(|s| s.len() <= 256) {
                return Err("invalid_error".into());
            }
            out[k] = input[k].clone();
        }
    }
    Ok(out)
}
fn import(tx: &Transaction<'_>, cmd: &Value) -> Result<Value, String> {
    let run = string(cmd, "migrationRunId")?;
    let records = cmd["records"].as_array().ok_or("invalid_records")?;
    let mut imported = vec![];
    let mut quarantined = 0;
    for record in records {
        let legacy = string(record, "legacyId")?;
        let existing: Option<Option<String>> = tx
            .query_row(
                "SELECT job FROM dl2_legacy WHERE run=? AND legacy=?",
                params![run, legacy],
                |r| r.get(0),
            )
            .optional()
            .map_err(err)?;
        if let Some(id) = existing {
            if let Some(id) = id {
                if let Ok(job) = load(tx, &id) {
                    imported.push(job);
                }
            } else {
                quarantined += 1;
            }
            continue;
        }
        // Savepoint prevents partially imported rows when validation fails.
        tx.execute_batch("SAVEPOINT legacy_record").map_err(err)?;
        let result = enqueue(tx, &record["job"], false);
        let job = match result {
            Ok(mut j) => {
                j["phase"] = match record["phase"].as_str() {
                    Some("completed") => "completed",
                    Some("failed") => "failed",
                    Some("cancelled") => "cancelled",
                    _ => "suspended",
                }
                .into();
                if let Some(path) = record["filePath"].as_str() {
                    j["filePath"] = path.into();
                }
                j["legacyReceipt"] = true.into();
                save(tx, &j)?;
                tx.execute_batch("RELEASE legacy_record").map_err(err)?;
                Some(j)
            }
            Err(_) => {
                tx.execute_batch("ROLLBACK TO legacy_record; RELEASE legacy_record")
                    .map_err(err)?;
                quarantined += 1;
                None
            }
        };
        // Originals remain in the pre-migration preference recovery source. This
        // ordinary business ledger retains only a non-secret mapping diagnostic.
        tx.execute(
            "INSERT INTO dl2_legacy VALUES (?,?,?,?)",
            params![
                run,
                legacy,
                json!({"valid":job.is_some()}).to_string(),
                job.as_ref().map(|j| j["taskId"].as_str().unwrap())
            ],
        )
        .map_err(err)?;
        if let Some(job) = job {
            imported.push(job);
        }
    }
    Ok(json!({"jobs":imported,"quarantined":quarantined}))
}
/// Explicit owner replacement retains task IDs, file paths and every artifact.
/// Two jobs can gain the same request key: neither completed file is discarded.
fn migrate_provider_identities(tx: &Transaction<'_>, cmd: &Value) -> Result<Value, String> {
    let aliases = cmd["aliases"].as_object().ok_or("invalid_aliases")?;
    for (old, target) in aliases {
        let next = target
            .as_str()
            .filter(|s| !s.is_empty())
            .ok_or("invalid_aliases")?;
        if old.is_empty() || (old != next && aliases.contains_key(next)) {
            return Err("invalid_aliases".into());
        }
    }
    let selected: Vec<_> = jobs(tx)?
        .into_iter()
        .filter(|job| {
            job["entity"]["providerId"].as_str().is_some_and(|old| {
                aliases
                    .get(old)
                    .and_then(Value::as_str)
                    .is_some_and(|next| old != next)
            })
        })
        .collect();
    if selected.iter().any(|job| {
        matches!(
            job["phase"].as_str(),
            Some("admitting" | "resolving" | "transferring" | "postprocessing")
        ) || !job["drainingGeneration"].is_null()
            || job["inFlight"] == true
            || !job["lease"].is_null()
    }) {
        return Err("identity_migration_workers_active".into());
    }
    tx.execute_batch(
        "CREATE TABLE IF NOT EXISTS dl2_identity_backup (
      task_id TEXT NOT NULL, old_provider TEXT NOT NULL, new_provider TEXT NOT NULL,
      request_key TEXT NOT NULL, canonical TEXT NOT NULL, snapshot TEXT NOT NULL,
      PRIMARY KEY(task_id,old_provider,new_provider))",
    )
    .map_err(err)?;
    let mut migrated = Vec::new();
    for mut job in selected {
        let old = string(&job["entity"], "providerId")?.to_owned();
        let next = aliases[&old].as_str().ok_or("invalid_aliases")?;
        tx.execute(
            "INSERT OR IGNORE INTO dl2_identity_backup
          SELECT id,?,?,request_key,canonical,snapshot FROM dl2_jobs WHERE id=?",
            params![old, next, string(&job, "taskId")?],
        )
        .map_err(err)?;
        job["entity"]["providerId"] = next.into();
        // Only the track root is a known entity. Nested provider fields are
        // opaque even when their names resemble an application owner field.
        job["track"]["providerId"] = next.into();
        job["track"]
            .as_object_mut()
            .ok_or("invalid_download_track")?
            .remove("platform");
        job["track"] = download_store::track_snapshot(&job["track"], &job["entity"], false)?;
        let identity =
            ResourceIdentity::new(serde_json::from_value(job["entity"].clone()).map_err(err)?)
                .map_err(err)?;
        job["entity"] = serde_json::to_value(identity.entity()).map_err(err)?;
        let kind = match string(&job, "artifactKind")? {
            "audio" => DownloadRequestKind::Audio,
            "video" => DownloadRequestKind::Video {
                quality: string(&job["request"], "requestedQuality")?.to_owned(),
            },
            _ => return Err("invalid_artifactKind".into()),
        };
        bump(&mut job, "generation")?;
        bump(&mut job, "revision")?;
        job["operationSeq"] = "0".into();
        tx.execute(
            "UPDATE dl2_jobs SET request_key=?,canonical=?,snapshot=? WHERE id=?",
            params![
                identity.request_key(&kind),
                identity.canonical_json(),
                job.to_string(),
                string(&job, "taskId")?
            ],
        )
        .map_err(err)?;
        migrated.push(job);
    }
    // The pre-V2 preference remains the recovery source. Only retry previously
    // quarantined rows (or import unseen rows); admitted legacy receipts retain
    // their mapping so retries never allocate a second job or lose a file.
    if let Some(records) = cmd["legacyRecords"].as_array() {
        tx.execute_batch(
            "CREATE TABLE IF NOT EXISTS dl2_identity_legacy_backup (
          legacy TEXT NOT NULL, old_provider TEXT NOT NULL, new_provider TEXT NOT NULL,
          original TEXT NOT NULL, job TEXT,
          PRIMARY KEY(legacy,old_provider,new_provider))",
        )
        .map_err(err)?;
        for record in records {
            let old = string(record, "oldProviderId")?;
            let next = aliases
                .get(old)
                .and_then(Value::as_str)
                .ok_or("invalid_aliases")?;
            if record["job"]["entity"]["providerId"] != next {
                return Err("invalid_legacy_owner".into());
            }
            let legacy = string(record, "legacyId")?;
            tx.execute("INSERT OR IGNORE INTO dl2_identity_legacy_backup
              SELECT legacy,?,?,original,job FROM dl2_legacy WHERE run='download.tasks.v1' AND legacy=?",
                params![old, next, legacy]).map_err(err)?;
            tx.execute(
                "DELETE FROM dl2_legacy WHERE run='download.tasks.v1' AND legacy=? AND job IS NULL",
                [legacy],
            )
            .map_err(err)?;
        }
        let existing_ids: std::collections::HashSet<_> = jobs(tx)?
            .into_iter()
            .filter_map(|job| job["taskId"].as_str().map(str::to_owned))
            .collect();
        let recovered = import(
            tx,
            &json!({"migrationRunId":"download.tasks.v1","records":records}),
        )?;
        migrated.extend(
            recovered["jobs"]
                .as_array()
                .ok_or("invalid_import_result")?
                .iter()
                .filter(|job| {
                    job["taskId"]
                        .as_str()
                        .is_some_and(|id| !existing_ids.contains(id))
                })
                .cloned(),
        );
    }
    Ok(json!({"jobs":migrated}))
}

fn now_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis()
        .try_into()
        .unwrap_or(u64::MAX)
}

#[cfg(test)]
mod tests {
    use super::*;
    struct Fixture {
        _dir: tempfile::TempDir,
        path: String,
        seq: u64,
    }
    impl Drop for Fixture {
        fn drop(&mut self) {
            if let Some(stores) = STORES.get() {
                if let Ok(mut stores) = stores.lock() {
                    let path = std::path::Path::new(&self.path);
                    if let Ok(parent) = std::fs::canonicalize(path.parent().unwrap()) {
                        stores.remove(parent.join(path.file_name().unwrap()).to_str().unwrap());
                    }
                }
            }
            if let Some(ready) = READY.get() {
                if let Ok(mut ready) = ready.lock() {
                    ready.remove(&self.path);
                }
            }
        }
    }
    impl Fixture {
        fn new() -> Self {
            let d = tempfile::tempdir().unwrap();
            let p = std::fs::canonicalize(d.path())
                .unwrap()
                .join("jobs.sqlite")
                .to_string_lossy()
                .into_owned();
            Self {
                _dir: d,
                path: p,
                seq: 0,
            }
        }
        fn call(&mut self, mut c: Value) -> Result<Value, String> {
            self.seq += 1;
            c["commandId"] = format!("c{}", self.seq).into();
            c["commandEpoch"] = self.exact(json!({"op":"open"}))?["commandEpoch"].clone();
            self.exact(c)
        }
        fn exact(&self, c: Value) -> Result<Value, String> {
            command(json!({"version":2,"storePath":self.path,"command":c}))
        }
        fn job(&mut self, id: Value) -> Value {
            self.call(json!({"op":"enqueue","job":{"entity":{"providerId":"org.example.music","kind":"music","id":id},"artifactKind":"audio","request":{"requestedQuality":"lossless","options":{},"location":{}},"track":{"title":"Song"}}})).unwrap()["job"].clone()
        }
        fn ready(&mut self) {
            self.call(json!({"op":"restore","ready":true})).unwrap();
        }
    }
    #[test]
    fn explicit_owner_migration_preserves_typed_jobs_files_and_retry() {
        let mut f = Fixture::new();
        let numeric = f.job(json!(7));
        let text = f.job(json!("7"));
        // Persist an already finished file association without touching its file.
        {
            let mut stores = STORES.get().unwrap().lock().unwrap();
            let tx = stores.get_mut(&f.path).unwrap().transaction().unwrap();
            let mut job = numeric.clone();
            job["phase"] = "completed".into();
            job["filePath"] = "untouched/song.flac".into();
            job["track"]["title"] = "org.example.music".into();
            job["track"]["custom"] = json!({"platform":"org.example.music","providerId":"org.example.music","pluginId":"org.example.music"});
            save(&tx, &job).unwrap();
            tx.commit().unwrap();
        }
        let command =
            json!({"op":"migrateProviderIdentities","aliases":{"org.example.music":"cc.baka.qq"}});
        let changed = f.call(command.clone()).unwrap();
        assert_eq!(changed["jobs"].as_array().unwrap().len(), 2);
        let listed = f.exact(json!({"op":"list"})).unwrap();
        let jobs = listed["jobs"].as_array().unwrap();
        assert_eq!(jobs[0]["taskId"], numeric["taskId"]);
        assert_eq!(jobs[1]["taskId"], text["taskId"]);
        assert_eq!(jobs[0]["entity"]["id"], 7);
        assert_eq!(jobs[1]["entity"]["id"], "7");
        assert_eq!(jobs[0]["entity"]["providerId"], "cc.baka.qq");
        assert_eq!(jobs[0]["track"]["providerId"], "cc.baka.qq");
        assert!(jobs[0]["track"].get("platform").is_none());
        assert_eq!(
            jobs[0]["track"]["custom"],
            json!({"platform":"org.example.music","providerId":"org.example.music","pluginId":"org.example.music"})
        );
        assert_eq!(jobs[0]["track"]["title"], "org.example.music");
        assert_eq!(jobs[0]["filePath"], "untouched/song.flac");
        assert_eq!(jobs[0]["generation"], "2");
        assert_eq!(f.call(command).unwrap()["jobs"], json!([]));
        let duplicate = f.call(json!({"op":"enqueue","job":{"entity":{"providerId":"cc.baka.qq","kind":"music","id":7},"artifactKind":"audio","request":{},"track":{}}})).unwrap();
        assert_eq!(duplicate["job"]["taskId"], numeric["taskId"]);
        let stores = STORES.get().unwrap().lock().unwrap();
        let db = stores.get(&f.path).unwrap();
        assert_eq!(
            db.query_row("SELECT COUNT(*) FROM dl2_identity_backup", [], |r| r
                .get::<_, i64>(0))
                .unwrap(),
            2
        );
    }

    #[test]
    fn owner_migration_recovers_quarantined_legacy_receipt_once() {
        let mut f = Fixture::new();
        let old = json!({"legacyId":"0:old-job","job":{"entity":{"providerId":"QQ Music","kind":"music","id":7},"artifactKind":"audio","request":{},"track":{"id":7}},"phase":"completed","filePath":"original.mp3"});
        let first = f
            .call(
                json!({"op":"import","migrationRunId":"download.tasks.v1","records":[old.clone()]}),
            )
            .unwrap();
        assert_eq!(first["quarantined"], 1);
        let mut converted = old;
        converted["oldProviderId"] = "QQ Music".into();
        converted["job"]["entity"]["providerId"] = "cc.baka.qq".into();
        let command = json!({"op":"migrateProviderIdentities","aliases":{"QQ Music":"cc.baka.qq"},"legacyRecords":[converted]});
        let changed = f.call(command.clone()).unwrap();
        assert_eq!(changed["jobs"].as_array().unwrap().len(), 1);
        assert_eq!(changed["jobs"][0]["filePath"], "original.mp3");
        assert_eq!(changed["jobs"][0]["phase"], "completed");
        let retried = f.call(command).unwrap();
        assert_eq!(retried["jobs"], json!([]));
        assert_eq!(
            f.exact(json!({"op":"list"})).unwrap()["jobs"][0]["taskId"],
            changed["jobs"][0]["taskId"]
        );
        let stores = STORES.get().unwrap().lock().unwrap();
        let db = stores.get(&f.path).unwrap();
        assert_eq!(
            db.query_row("SELECT COUNT(*) FROM dl2_jobs", [], |r| r.get::<_, i64>(0))
                .unwrap(),
            1
        );
        assert_eq!(
            db.query_row("SELECT COUNT(*) FROM dl2_identity_legacy_backup", [], |r| r
                .get::<_, i64>(0))
                .unwrap(),
            1
        );
    }

    #[test]
    fn owner_migration_refuses_active_jobs_without_partial_updates() {
        let mut f = Fixture::new();
        let first = f.job(json!(7));
        let second = f.job(json!("7"));
        f.ready();
        let active = f.call(json!({"op":"next"})).unwrap();
        assert_eq!(active["job"]["taskId"], first["taskId"]);
        assert_eq!(f.call(json!({"op":"migrateProviderIdentities","aliases":{"org.example.music":"cc.baka.qq"}})).unwrap_err(), "identity_migration_workers_active");
        let listed = f.exact(json!({"op":"list"})).unwrap();
        assert_eq!(
            listed["jobs"][0]["entity"]["providerId"],
            "org.example.music"
        );
        assert_eq!(listed["jobs"][1]["taskId"], second["taskId"]);
        assert_eq!(listed["jobs"][1]["generation"], "1");
    }

    #[test]
    fn durable_typed_identity_and_replay() {
        let mut f = Fixture::new();
        let a = f.job(json!("x".repeat(3000)));
        assert_eq!(a["taskId"].as_str().unwrap().len(), 36);
        let b = f.job(json!(7));
        let c = f.job(json!("7"));
        assert_ne!(b["taskId"], c["taskId"]);
        let command =
            json!({"op":"configure","concurrency":1,"commandId":"stable","commandEpoch":"1"});
        assert_eq!(
            f.exact(command.clone()).unwrap(),
            f.exact(command.clone()).unwrap()
        );
        let mut changed = command;
        changed["concurrency"] = 2.into();
        assert_eq!(f.exact(changed).unwrap_err(), "command_conflict");
        STORES.get().unwrap().lock().unwrap().remove(&f.path);
        assert_eq!(
            f.exact(json!({"op":"list"})).unwrap()["jobs"]
                .as_array()
                .unwrap()
                .len(),
            3
        );
        f.call(json!({"op":"rotateEpoch"})).unwrap();
        assert_eq!(
            f.exact(
                json!({"op":"configure","concurrency":2,"commandId":"expired","commandEpoch":"1"})
            )
            .unwrap_err(),
            "expired_unknown"
        );
    }
    #[test]
    fn retry_refreshes_audio_request_after_drain_and_survives_reopen() {
        let mut f = Fixture::new();
        let original = f.job(json!("quality-retry"));
        f.ready();
        let claimed = f.call(json!({"op":"next"})).unwrap()["job"].clone();
        let failed = f
            .call(json!({
                "op":"event","eventId":"quality-failed","taskId":claimed["taskId"],
                "generation":claimed["generation"],"operationSeq":claimed["operationSeq"],
                "phase":"failed","receivedBytes":123,
                "patch":{"actualQuality":"flac","filePath":"retained-partial"}
            }))
            .unwrap()["job"]
            .clone();
        let request = json!({"requestedQuality":"hires","qualityPolicy":"lower"});
        assert_eq!(
            f.call(json!({"op":"retry","taskId":failed["taskId"],
            "expectedRevision":failed["revision"],"request":request}))
                .unwrap_err(),
            "workers_active"
        );
        let drained = f
            .call(
                json!({"op":"event","eventId":"quality-drained", "phase":"drained",
            "taskId":claimed["taskId"],"generation":claimed["generation"],
            "operationSeq":claimed["operationSeq"]}),
            )
            .unwrap()["job"]
            .clone();
        let command = json!({"op":"retry","taskId":drained["taskId"],
            "expectedRevision":drained["revision"],"request":request});
        let retried = f.call(command.clone()).unwrap()["job"].clone();
        assert_eq!(retried["taskId"], original["taskId"]);
        assert_eq!(retried["generation"], "2");
        assert_eq!(retried["operationSeq"], "0");
        assert_eq!(retried["request"]["requestedQuality"], "hires");
        assert_eq!(retried["request"]["qualityPolicy"], "lower");
        assert_eq!(retried["request"]["options"], json!({}));
        assert_eq!(retried["actualQuality"], "flac");
        assert_eq!(retried["receivedBytes"], 123);
        assert_eq!(retried["filePath"], "retained-partial");
        assert_eq!(f.call(command).unwrap_err(), "revision_conflict");
        f.call(json!({"op":"close"})).unwrap();
        let restored = f.exact(json!({"op":"open"})).unwrap();
        assert_eq!(restored["jobs"][0], retried);
    }

    #[test]
    fn retry_request_rejects_unsafe_changes_and_keeps_transferred_audio() {
        let mut f = Fixture::new();
        let original = f.job(json!("finished-audio"));
        let mut job = f
            .call(json!({"op":"cancel","taskId":original["taskId"],
            "expectedRevision":original["revision"]}))
            .unwrap()["job"]
            .clone();
        job["transferComplete"] = true.into();
        job["actualQuality"] = "flac".into();
        job["filePath"] = "published.flac".into();
        {
            let mut stores = STORES.get().unwrap().lock().unwrap();
            let tx = stores.get_mut(&f.path).unwrap().transaction().unwrap();
            save(&tx, &job).unwrap();
            tx.commit().unwrap();
        }
        for request in [
            json!(null),
            json!({"qualityPolicy":"other"}),
            json!({"requestedQuality":""}),
            json!({"filePath":"replacement"}),
            json!({"url":"https://secret.test"}),
            json!({"requestedQuality":"hires"}),
        ] {
            assert!(
                f.call(json!({"op":"retry","taskId":job["taskId"],
                "expectedRevision":job["revision"],"request":request}))
                    .is_err()
            );
            assert_eq!(f.exact(json!({"op":"list"})).unwrap()["jobs"][0], job);
        }
        let retried = f
            .call(json!({"op":"retry","taskId":job["taskId"],
            "expectedRevision":job["revision"],"request":{"qualityPolicy":"higher"}}))
            .unwrap()["job"]
            .clone();
        assert_eq!(
            retried["request"]["requestedQuality"],
            job["request"]["requestedQuality"]
        );
        assert_eq!(retried["request"]["qualityPolicy"], "higher");
        assert_eq!(retried["transferComplete"], true);
        assert_eq!(retried["actualQuality"], "flac");
        assert_eq!(retried["filePath"], "published.flac");

        let video = f
            .call(json!({"op":"enqueue","job":{
            "entity":{"providerId":"org.example.music","kind":"music","id":"video"},
            "artifactKind":"video","request":{"requestedQuality":"1080p"},"track":{}}}))
            .unwrap()["job"]
            .clone();
        let video = f
            .call(json!({"op":"cancel","taskId":video["taskId"],
            "expectedRevision":video["revision"]}))
            .unwrap()["job"]
            .clone();
        assert_eq!(
            f.call(json!({"op":"retry","taskId":video["taskId"],
            "expectedRevision":video["revision"],"request":{"requestedQuality":"720p"}}))
                .unwrap_err(),
            "invalid_retry_request"
        );
    }

    #[test]
    fn claims_fences_terminal_and_new_job() {
        let mut f = Fixture::new();
        let original = f.job(json!("one"));
        assert_eq!(f.call(json!({"op":"next"})).unwrap_err(), "restore_barrier");
        f.ready();
        let claimed = f.call(json!({"op":"next"})).unwrap()["job"].clone();
        assert_eq!(claimed["operationSeq"], "1");
        assert!(f.call(json!({"op":"next"})).unwrap()["job"].is_null());
        let cancelled=f.call(json!({"op":"cancel","taskId":claimed["taskId"],"expectedRevision":claimed["revision"]})).unwrap()["job"].clone();
        let stale=f.call(json!({"op":"event","eventId":"old","taskId":claimed["taskId"],"generation":"1","operationSeq":"1","phase":"transferring"})).unwrap();
        assert_eq!(stale["stale"], true);
        assert_eq!(f.call(json!({"op":"remove","taskId":cancelled["taskId"],"expectedRevision":cancelled["revision"]})).unwrap_err(),"workers_active");
        let cancelled=f.call(json!({"op":"event","eventId":"cancel-drain","phase":"drained","taskId":claimed["taskId"],"generation":claimed["generation"],"operationSeq":claimed["operationSeq"]})).unwrap()["job"].clone();
        let retry=f.call(json!({"op":"retry","taskId":cancelled["taskId"],"expectedRevision":cancelled["revision"]})).unwrap()["job"].clone();
        assert_eq!(retry["generation"], "3");
        assert_eq!(retry["retryCount"], "1");
        f.call(
            json!({"op":"remove","taskId":retry["taskId"],"expectedRevision":retry["revision"]}),
        )
        .unwrap();
        assert_ne!(original["taskId"], f.job(json!("one"))["taskId"]);
    }
    #[test]
    fn failed_does_not_autoqueue_and_event_replay_is_idempotent() {
        let mut f = Fixture::new();
        f.job(json!(1));
        f.ready();
        let j = f.call(json!({"op":"next"})).unwrap()["job"].clone();
        let event = json!({"op":"event","eventId":"failed","taskId":j["taskId"],"generation":j["generation"],"operationSeq":j["operationSeq"],"phase":"failed","error":{"code":"timeout","stage":"transfer","scope":"job","retryDisposition":"manual","retryAfter":123}});
        assert_eq!(f.call(event.clone()).unwrap()["accepted"], true);
        assert_eq!(f.call(event).unwrap()["duplicate"], true);
        assert!(f.call(json!({"op":"next"})).unwrap()["job"].is_null());
        STORES.get().unwrap().lock().unwrap().remove(&f.path);
        let all = f.exact(json!({"op":"list"})).unwrap();
        assert_eq!(all["jobs"][0]["error"]["retryAfter"], 123);
    }
    #[test]
    fn migration_preserves_malformed_and_mapping() {
        let mut f = Fixture::new();
        let import = json!({"op":"import","migrationRunId":"run","records":[{"legacyId":"bad","job":{"url":"secret"},"original":"untouched"}]});
        assert_eq!(f.call(import.clone()).unwrap()["quarantined"], 1);
        assert_eq!(f.call(import).unwrap()["quarantined"], 1);
        let stores = STORES.get().unwrap().lock().unwrap();
        let db = &stores[&f.path];
        let diagnostic: String = db
            .query_row("SELECT original FROM dl2_legacy", [], |r| r.get(0))
            .unwrap();
        assert!(!diagnostic.contains("secret"));
        assert!(!diagnostic.contains("untouched"));
    }
    #[test]
    fn counter_overflow_is_transactional() {
        let mut f = Fixture::new();
        let mut j = f.job(json!(2));
        j["revision"] = u64::MAX.to_string().into();
        {
            let mut stores = STORES.get().unwrap().lock().unwrap();
            let tx = stores.get_mut(&f.path).unwrap().transaction().unwrap();
            save(&tx, &j).unwrap();
            tx.commit().unwrap();
        }
        assert_eq!(
            f.call(json!({"op":"cancel","taskId":j["taskId"],"expectedRevision":j["revision"]}))
                .unwrap_err(),
            "counter_exhausted"
        );
        assert_eq!(
            f.exact(json!({"op":"list"})).unwrap()["jobs"][0]["generation"],
            "1"
        );
    }
    #[test]
    fn drain_barrier_and_retry_budget_survive_reopen() {
        let mut f = Fixture::new();
        f.job(json!("retry"));
        f.ready();
        let j = f.call(json!({"op":"next"})).unwrap()["job"].clone();
        let waiting=f.call(json!({"op":"event","eventId":"transient","taskId":j["taskId"],"generation":j["generation"],"operationSeq":j["operationSeq"],"phase":"waiting_retry"})).unwrap()["job"].clone();
        assert_eq!(waiting["automaticRetryCount"], "1");
        assert!(waiting["nextEligibleAt"].as_u64().unwrap() > now_ms());
        assert!(f.call(json!({"op":"next"})).unwrap()["job"].is_null());
        STORES.get().unwrap().lock().unwrap().remove(&f.path);
        assert_eq!(
            f.exact(json!({"op":"list"})).unwrap()["restoreReady"],
            false
        );
        assert_eq!(f.call(json!({"op":"next"})).unwrap_err(), "restore_barrier");
        f.ready();
        let mut latest = f.exact(json!({"op":"list"})).unwrap()["jobs"][0].clone();
        assert_eq!(latest["automaticRetryCount"], "1");
        latest["nextEligibleAt"] = 0.into();
        latest["automaticRetryCount"] = "2".into();
        {
            let mut stores = STORES.get().unwrap().lock().unwrap();
            let tx = stores.get_mut(&f.path).unwrap().transaction().unwrap();
            save(&tx, &latest).unwrap();
            tx.commit().unwrap();
        }
        let current = f.call(json!({"op":"next"})).unwrap()["job"].clone();
        assert_eq!(current["generation"], "2");
        let failed=f.call(json!({"op":"event","eventId":"exhausted","taskId":current["taskId"],"generation":current["generation"],"operationSeq":current["operationSeq"],"phase":"waiting_retry"})).unwrap()["job"].clone();
        assert_eq!(failed["phase"], "failed");
        let retry=f.call(json!({"op":"retry","taskId":failed["taskId"],"expectedRevision":failed["revision"]})).unwrap()["job"].clone();
        assert!(f.call(json!({"op":"next"})).unwrap()["job"].is_null());
        let drained=f.call(json!({"op":"event","eventId":"drain","phase":"drained","taskId":current["taskId"],"generation":current["generation"],"operationSeq":current["operationSeq"]})).unwrap();
        assert_eq!(drained["accepted"], true);
        assert_eq!(
            f.call(json!({"op":"next"})).unwrap()["job"]["taskId"],
            retry["taskId"]
        );
    }
    #[test]
    fn restore_fences_interrupted_execution_and_keeps_budget() {
        let mut f = Fixture::new();
        f.job(json!("restore"));
        f.ready();
        let j = f.call(json!({"op":"next"})).unwrap()["job"].clone();
        f.call(json!({"op":"beginRestore"})).unwrap();
        assert_eq!(f.call(json!({"op":"next"})).unwrap_err(), "restore_barrier");
        f.ready();
        let suspended = f.exact(json!({"op":"list"})).unwrap()["jobs"][0].clone();
        assert_eq!(suspended["phase"], "suspended");
        assert_ne!(suspended["generation"], j["generation"]);
        f.call(json!({"op":"resume","taskId":suspended["taskId"],"expectedRevision":suspended["revision"]})).unwrap();
        assert_eq!(
            f.call(json!({"op":"next"})).unwrap()["job"]["automaticRetryCount"],
            "0"
        );
    }
    #[test]
    fn failed_durable_write_never_returns_claim() {
        let mut f = Fixture::new();
        f.job(json!("write"));
        f.ready();
        {
            let stores = STORES.get().unwrap().lock().unwrap();
            stores[&f.path].execute_batch("CREATE TRIGGER fail_claim BEFORE UPDATE ON dl2_jobs BEGIN SELECT RAISE(ABORT,'simulated disk failure'); END;").unwrap();
        }
        assert!(f.call(json!({"op":"next"})).is_err());
        let job = f.exact(json!({"op":"list"})).unwrap()["jobs"][0].clone();
        assert_eq!(job["phase"], "queued");
        assert_eq!(job["operationSeq"], "0");
    }
    #[test]
    fn close_requires_drained_workers_and_reopen_requires_restore() {
        let mut f = Fixture::new();
        f.job(json!("close"));
        f.ready();
        f.call(json!({"op":"next"})).unwrap();
        assert_eq!(f.call(json!({"op":"close"})).unwrap_err(), "workers_active");
        f.call(json!({"op":"beginRestore"})).unwrap();
        f.ready();
        assert_eq!(f.call(json!({"op":"close"})).unwrap()["closed"], true);
        assert!(!STORES.get().unwrap().lock().unwrap().contains_key(&f.path));
        assert_eq!(
            f.exact(json!({"op":"open"})).unwrap()["restoreReady"],
            false
        );
    }
    #[test]
    fn provider_block_stops_bulk_and_new_jobs_until_dependency_changes() {
        let mut f = Fixture::new();
        f.job(json!(1));
        for id in 2..=100 {
            f.job(json!(id));
        }
        f.ready();
        let first = f.call(json!({"op":"next"})).unwrap()["job"].clone();
        let blocked = f.call(json!({"op":"event","eventId":"block","taskId":first["taskId"],"generation":first["generation"],"operationSeq":first["operationSeq"],"phase":"blocked","error":{"code":"provider_missing","scope":"provider"},"dependency":{"key":"provider","revision":"old"}})).unwrap()["job"].clone();
        assert!(f.call(json!({"op":"next"})).unwrap()["job"].is_null());
        let third = f.job(json!(101));
        assert_eq!(third["phase"], "blocked");
        assert_eq!(f.call(json!({"op":"recheck","taskId":third["taskId"],"expectedRevision":third["revision"],"dependencyRevision":"old"})).unwrap_err(), "dependency_unchanged");
        f.call(json!({"op":"recheck","taskId":third["taskId"],"expectedRevision":third["revision"],"dependencyRevision":"new"})).unwrap();
        let next = f.call(json!({"op":"next"})).unwrap()["job"].clone();
        assert_eq!(next["taskId"], third["taskId"]);
        assert_ne!(next["generation"], third["generation"]);
        assert_eq!(blocked["phase"], "blocked");
    }
    #[test]
    fn missing_video_capability_does_not_block_audio() {
        let mut f = Fixture::new();
        let video = |id| json!({"entity":{"providerId":"org.example.music","kind":"music","id":id},"artifactKind":"video","request":{"requestedQuality":"1080p"},"track":{"title":"MV"}});
        let first = f.call(json!({"op":"enqueue","job":video(1)})).unwrap()["job"].clone();
        f.call(json!({"op":"enqueue","job":video(2)})).unwrap();
        let audio = f.job(json!(1));
        f.ready();
        let claimed = f.call(json!({"op":"next"})).unwrap()["job"].clone();
        assert_eq!(claimed["taskId"], first["taskId"]);
        f.call(json!({"op":"event","eventId":"capability","taskId":claimed["taskId"],"generation":claimed["generation"],"operationSeq":claimed["operationSeq"],"phase":"blocked","error":{"code":"capability_missing","scope":"capability"},"dependency":{"key":"video","revision":"v1"}})).unwrap();
        assert_eq!(
            f.call(json!({"op":"next"})).unwrap()["job"]["taskId"],
            audio["taskId"]
        );
        assert_eq!(f.job(json!(3))["phase"], "queued");
        assert_eq!(
            f.call(json!({"op":"enqueue","job":video(3)})).unwrap()["job"]["phase"],
            "blocked"
        );
    }
}
