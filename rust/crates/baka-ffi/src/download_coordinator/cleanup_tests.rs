//! Ledger/filesystem regressions. These host tests use synthetic owned proofs;
//! they do not establish playback or Android/iOS device behavior.
use super::*;
use std::{
    fs,
    path::{Path, PathBuf},
};

struct Fixture {
    directory: tempfile::TempDir,
    path: String,
    sequence: u64,
}

impl Fixture {
    fn new() -> Self {
        let directory = tempfile::tempdir().unwrap();
        let path = fs::canonicalize(directory.path())
            .unwrap()
            .join("jobs.sqlite")
            .to_str()
            .unwrap()
            .to_owned();
        let fixture = Self {
            directory,
            path,
            sequence: 0,
        };
        fixture.exact(json!({"op":"open"})).unwrap();
        fixture
    }

    fn destination(&self, name: &str) -> PathBuf {
        fs::canonicalize(self.directory.path()).unwrap().join(name)
    }

    fn exact(&self, command_value: Value) -> Result<Value, String> {
        command(json!({"version":2,"storePath":self.path,"command":command_value}))
    }

    fn call(&mut self, mut command_value: Value) -> Result<Value, String> {
        self.sequence += 1;
        command_value["commandId"] = format!("cleanup-{}", self.sequence).into();
        command_value["commandEpoch"] = self.exact(json!({"op":"open"}))?["commandEpoch"].clone();
        self.exact(command_value)
    }

    fn enqueue(&mut self, id: &str, destination: &Path) -> Value {
        self.call(json!({"op":"enqueue","job":{
            "entity":{"providerId":"org.example.music","kind":"music","id":id},
            "artifactKind":"audio","request":{"filePath":destination},"track":{"title":"Song"}
        }}))
        .unwrap()["job"]
            .clone()
    }

    fn ready(&mut self) {
        self.call(json!({"op":"restore","ready":true})).unwrap();
    }

    fn claim(&mut self) -> Value {
        self.call(json!({"op":"next"})).unwrap()["job"].clone()
    }

    fn event(&mut self, job: &Value, id: &str, phase: &str, patch: Value) -> Result<Value, String> {
        self.call(json!({"op":"event","eventId":id,"taskId":job["taskId"],
            "generation":job["generation"],"operationSeq":job["operationSeq"],
            "phase":phase,"patch":patch}))
    }

    fn action(&mut self, op: &str, job: &Value) -> Result<Value, String> {
        self.call(json!({"op":op,"taskId":job["taskId"],"expectedRevision":job["revision"]}))
    }

    fn current(&self, job: &Value) -> Value {
        self.exact(json!({"op":"list"})).unwrap()["jobs"]
            .as_array()
            .unwrap()
            .iter()
            .find(|value| value["taskId"] == job["taskId"])
            .unwrap()
            .clone()
    }

    fn persist(&self, job: &Value) {
        let mut stores = STORES.get().unwrap().lock().unwrap();
        let tx = stores.get_mut(&self.path).unwrap().transaction().unwrap();
        save(&tx, job).unwrap();
        tx.commit().unwrap();
    }

    fn sql(&self, sql: &str) {
        STORES.get().unwrap().lock().unwrap()[&self.path]
            .execute_batch(sql)
            .unwrap();
    }

    fn pending(&self) -> i64 {
        STORES.get().unwrap().lock().unwrap()[&self.path]
            .query_row("SELECT COUNT(*) FROM dl2_artifact_cleanup", [], |row| {
                row.get(0)
            })
            .unwrap()
    }

    fn restart(&self) {
        // Simulate process exit, which can leave historical active snapshots.
        STORES.get().unwrap().lock().unwrap().remove(&self.path);
        READY
            .get_or_init(Default::default)
            .lock()
            .unwrap()
            .remove(&self.path);
        assert_eq!(
            self.exact(json!({"op":"open"})).unwrap()["restoreReady"],
            false
        );
    }
}

impl Drop for Fixture {
    fn drop(&mut self) {
        // Release SQLite handles before TempDir attempts removal on Windows.
        if let Some(stores) = STORES.get() {
            if let Ok(mut stores) = stores.lock() {
                stores.remove(&self.path);
            }
        }
        if let Some(ready) = READY.get() {
            if let Ok(mut ready) = ready.lock() {
                ready.remove(&self.path);
            }
        }
    }
}

struct Artifacts {
    part: PathBuf,
    publication: PathBuf,
    resume: PathBuf,
}

fn sidecar(part: &Path, suffix: &str) -> PathBuf {
    let mut name = part.as_os_str().to_os_string();
    name.push(suffix);
    PathBuf::from(name)
}

impl Artifacts {
    fn create(destination: &Path, result: &Path, task: &str, legacy: bool) -> Self {
        fs::create_dir_all(destination.parent().unwrap()).unwrap();
        let token = if legacy {
            let hash = task.encode_utf16().fold(0u32, |hash, code| {
                hash.wrapping_mul(31).wrapping_add(code as u32) & 0x7fffffff
            });
            format!("{hash:016x}")
        } else {
            task.to_owned()
        };
        let part = destination.with_file_name(format!(
            ".{}.{}.part",
            destination.file_name().unwrap().to_str().unwrap(),
            token
        ));
        let publication = sidecar(&part, ".publication.json");
        let resume = sidecar(&part, ".resume.json");
        fs::write(&part, b"residual fallback publication").unwrap();
        fs::write(
            &publication,
            json!({"version":1,"owner":format!("{task}:representation"),
            "destination":destination,"result":result,"size":4,
            "digest":"obsolete pre-tag digest","published":true})
            .to_string(),
        )
        .unwrap();
        let owner: String = Sha256::digest(task.as_bytes())
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        fs::write(
            &resume,
            json!({"version":1,"owner":owner,
            "representation":"representation","endpoint":"endpoint digest",
            "etag":"\"audio-v1\"","total":4})
            .to_string(),
        )
        .unwrap();
        Self {
            part,
            publication,
            resume,
        }
    }

    fn assert_present(&self) {
        assert!(
            self.part.exists(),
            "partial must survive before ownership handoff"
        );
        assert!(self.publication.exists(), "publication proof must survive");
        assert!(self.resume.exists(), "resume proof must survive");
    }

    fn assert_removed(&self) {
        assert!(
            !self.part.exists(),
            "owned residual partial was not cleaned"
        );
        assert!(
            !self.publication.exists(),
            "owned publication proof was not cleaned"
        );
        assert!(!self.resume.exists(), "owned resume proof was not cleaned");
    }
}

#[test]
fn checkpoint_commit_failure_keeps_receipt_and_uncommitted_job() {
    let mut f = Fixture::new();
    let destination = f.destination("audio.mp3");
    f.enqueue("commit", &destination);
    f.ready();
    let claimed = f.claim();
    let artifacts = Artifacts::create(
        &destination,
        &destination,
        claimed["taskId"].as_str().unwrap(),
        false,
    );
    // A deferred constraint fails at COMMIT, after the event, snapshot and
    // cleanup intent were written. A trigger that aborts UPDATE is too early.
    f.sql("PRAGMA foreign_keys=ON;
        CREATE TABLE cleanup_commit_parent(id INTEGER PRIMARY KEY);
        CREATE TABLE cleanup_commit_child(parent INTEGER REFERENCES cleanup_commit_parent(id) DEFERRABLE INITIALLY DEFERRED);
        CREATE TRIGGER fail_cleanup_commit AFTER INSERT ON dl2_commands
        BEGIN INSERT INTO cleanup_commit_child VALUES(1); END;");
    let error = f
        .event(
            &claimed,
            "checkpoint",
            "postprocessing",
            json!({"filePath":destination,"transferComplete":true}),
        )
        .unwrap_err();
    assert!(error.contains("FOREIGN KEY constraint failed"), "{error}");
    artifacts.assert_present();
    let unchanged = f.current(&claimed);
    assert_ne!(unchanged["transferComplete"], true);
    assert_eq!(unchanged["phase"], claimed["phase"]);
    assert_eq!(unchanged["revision"], claimed["revision"]);
    assert_eq!(f.pending(), 0);
    f.sql(
        "DROP TRIGGER fail_cleanup_commit;
        DROP TABLE cleanup_commit_child;
        DROP TABLE cleanup_commit_parent;",
    );
    assert_eq!(
        f.event(
            &claimed,
            "checkpoint",
            "postprocessing",
            json!({"filePath":destination,"transferComplete":true})
        )
        .unwrap()["accepted"],
        true
    );
    artifacts.assert_removed();
}

#[test]
fn stale_checkpoint_and_mere_cancel_preserve_resumable_artifacts() {
    let mut f = Fixture::new();
    let destination = f.destination("cancelled.mp3");
    f.enqueue("cancel", &destination);
    f.ready();
    let claimed = f.claim();
    let artifacts = Artifacts::create(
        &destination,
        &destination,
        claimed["taskId"].as_str().unwrap(),
        false,
    );
    let cancelled = f.action("cancel", &claimed).unwrap()["job"].clone();
    let stale = f
        .event(
            &claimed,
            "stale-checkpoint",
            "postprocessing",
            json!({"filePath":destination,"transferComplete":true}),
        )
        .unwrap();
    assert_eq!(stale["accepted"], false);
    assert_eq!(stale["stale"], true);
    artifacts.assert_present();
    let drained = f
        .event(&claimed, "cancel-drained", "drained", json!({}))
        .unwrap();
    assert_eq!(drained["accepted"], true);
    assert_eq!(drained["job"]["phase"], "cancelled");
    assert_eq!(drained["job"]["generation"], cancelled["generation"]);
    assert_ne!(f.current(&claimed)["transferComplete"], true);
    assert_eq!(f.pending(), 0);
    artifacts.assert_present();
}

#[test]
fn accepted_checkpoint_cleans_previous_current_and_requested_directories_only() {
    let mut f = Fixture::new();
    let requested = f.destination("requested/title without extension");
    let previous = f.destination("previous/title (1).flac");
    let tagged = f.destination("finished/title (1).mp3");
    f.enqueue("tags-and-format", &requested);
    f.ready();
    let claimed = f.claim();
    f.event(
        &claimed,
        "old-path",
        "transferring",
        json!({"filePath":previous}),
    )
    .unwrap();
    let task = claimed["taskId"].as_str().unwrap();
    let corrected = requested.with_extension("flac");
    let artifacts = [
        Artifacts::create(&requested, &corrected, task, false),
        Artifacts::create(&previous, &previous, task, false),
        Artifacts::create(&tagged, &tagged, task, false),
    ];
    for path in [&corrected, &previous, &tagged] {
        fs::write(path, b"tagged or transcoded audio differs from receipt").unwrap();
    }
    let lyrics = tagged.with_extension("lrc");
    let user_json = tagged.with_extension("json");
    fs::write(&lyrics, b"[00:01]lyrics").unwrap();
    fs::write(&user_json, b"user metadata").unwrap();
    let accepted = f
        .event(
            &claimed,
            "accepted-checkpoint",
            "postprocessing",
            json!({"filePath":tagged,"transferComplete":true}),
        )
        .unwrap();
    assert_eq!(accepted["accepted"], true);
    assert_eq!(accepted["job"]["transferComplete"], true);
    for artifact in artifacts {
        artifact.assert_removed();
    }
    for path in [&corrected, &previous, &tagged] {
        assert_eq!(
            fs::read(path).unwrap(),
            b"tagged or transcoded audio differs from receipt"
        );
    }
    assert_eq!(fs::read(&lyrics).unwrap(), b"[00:01]lyrics");
    assert_eq!(fs::read(&user_json).unwrap(), b"user metadata");
    assert_eq!(f.pending(), 0);
}

#[test]
fn restore_seeds_historical_completed_and_transfer_complete_legacy_receipts() {
    let mut f = Fixture::new();
    let mut historical = Vec::new();
    for (id, phase, transfer_complete) in [
        ("completed", "completed", false),
        ("checkpoint", "postprocessing", true),
    ] {
        let destination = f.destination(&format!("{id}/original"));
        let result = destination.with_extension("flac");
        let mut job = f.enqueue(id, &result);
        // The historical ledger only knows the corrected/converted output;
        // directory discovery must still find the old hashed original name.
        job["filePath"] = json!(result);
        job["phase"] = phase.into();
        if transfer_complete {
            job["transferComplete"] = true.into();
        }
        f.persist(&job);
        let artifacts =
            Artifacts::create(&destination, &result, job["taskId"].as_str().unwrap(), true);
        fs::write(&result, b"historical tagged audio").unwrap();
        historical.push((job, result, artifacts));
    }
    f.restart();
    f.ready();
    for (job, result, artifacts) in historical {
        artifacts.assert_removed();
        assert_eq!(fs::read(result).unwrap(), b"historical tagged audio");
        assert_ne!(f.current(&job)["phase"], "failed");
    }
    assert_eq!(f.pending(), 0);
}

#[test]
fn cleanup_io_failure_keeps_completed_outcome_and_retries_after_reopen() {
    let mut f = Fixture::new();
    let destination = f.destination("retry.mp3");
    f.enqueue("retry-cleanup", &destination);
    f.ready();
    let claimed = f.claim();
    let artifacts = Artifacts::create(
        &destination,
        &destination,
        claimed["taskId"].as_str().unwrap(),
        false,
    );
    fs::write(&destination, b"finished audio").unwrap();
    fs::remove_file(&artifacts.part).unwrap();
    fs::create_dir(&artifacts.part).unwrap();
    let accepted = f
        .event(
            &claimed,
            "retry-checkpoint",
            "postprocessing",
            json!({"filePath":destination,"transferComplete":true}),
        )
        .unwrap();
    assert_eq!(accepted["accepted"], true);
    assert_eq!(accepted["job"]["transferComplete"], true);
    assert_eq!(f.pending(), 1);
    artifacts.assert_present();
    let completed = f
        .event(&claimed, "retry-completed", "completed", json!({}))
        .unwrap();
    assert_eq!(completed["job"]["phase"], "completed");
    assert_eq!(f.pending(), 1);
    f.call(json!({"op":"close"})).unwrap();
    fs::remove_dir(&artifacts.part).unwrap();
    fs::write(&artifacts.part, b"residual part now removable").unwrap();
    f.exact(json!({"op":"open"})).unwrap();
    f.ready();
    artifacts.assert_removed();
    assert_eq!(f.pending(), 0);
    assert_eq!(f.current(&claimed)["phase"], "completed");
    assert_eq!(fs::read(destination).unwrap(), b"finished audio");
}

#[test]
fn remove_waits_for_writer_drain_and_preserves_published_audio() {
    let mut f = Fixture::new();
    let destination = f.destination("remove.mp3");
    f.enqueue("remove", &destination);
    f.ready();
    let claimed = f.claim();
    let artifacts = Artifacts::create(
        &destination,
        &destination,
        claimed["taskId"].as_str().unwrap(),
        false,
    );
    fs::write(&destination, b"preserve audio").unwrap();
    let lyrics = destination.with_extension("lrc");
    let user_json = destination.with_extension("json");
    fs::write(&lyrics, b"lyrics").unwrap();
    fs::write(&user_json, b"user JSON").unwrap();
    assert_eq!(f.action("remove", &claimed).unwrap_err(), "workers_active");
    let cancelled = f.action("cancel", &claimed).unwrap()["job"].clone();
    assert_eq!(
        f.action("remove", &cancelled).unwrap_err(),
        "workers_active"
    );
    artifacts.assert_present();
    let drained = f
        .event(&claimed, "remove-drained", "drained", json!({}))
        .unwrap()["job"]
        .clone();
    assert_eq!(
        f.action("remove", &drained).unwrap()["removed"],
        claimed["taskId"]
    );
    artifacts.assert_removed();
    assert_eq!(f.exact(json!({"op":"list"})).unwrap()["jobs"], json!([]));
    assert_eq!(fs::read(destination).unwrap(), b"preserve audio");
    assert_eq!(fs::read(lyrics).unwrap(), b"lyrics");
    assert_eq!(fs::read(user_json).unwrap(), b"user JSON");
    assert_eq!(f.pending(), 0);
}

#[test]
fn removed_job_cleanup_intent_survives_io_failure_and_restart() {
    let mut f = Fixture::new();
    let destination = f.destination("removed-retry.mp3");
    let job = f.enqueue("removed-retry", &destination);
    let artifacts = Artifacts::create(
        &destination,
        &destination,
        job["taskId"].as_str().unwrap(),
        false,
    );
    fs::remove_file(&artifacts.part).unwrap();
    fs::create_dir(&artifacts.part).unwrap();
    assert_eq!(f.action("remove", &job).unwrap()["removed"], job["taskId"]);
    assert_eq!(f.exact(json!({"op":"list"})).unwrap()["jobs"], json!([]));
    assert_eq!(f.pending(), 1);
    artifacts.assert_present();
    f.call(json!({"op":"close"})).unwrap();
    fs::remove_dir(&artifacts.part).unwrap();
    fs::write(&artifacts.part, b"orphan cleanup retry").unwrap();
    f.exact(json!({"op":"open"})).unwrap();
    f.ready();
    artifacts.assert_removed();
    assert_eq!(f.pending(), 0);
    assert_eq!(f.exact(json!({"op":"list"})).unwrap()["jobs"], json!([]));
}

#[test]
fn discard_partials_requires_revision_and_drained_writer_without_changing_job() {
    let mut f = Fixture::new();
    let destination = f.destination("discard.mp3");
    f.enqueue("discard", &destination);
    f.ready();
    let claimed = f.claim();
    let artifacts = Artifacts::create(
        &destination,
        &destination,
        claimed["taskId"].as_str().unwrap(),
        false,
    );
    assert_eq!(
        f.action("discardPartials", &claimed).unwrap_err(),
        "workers_active"
    );
    let cancelled = f.action("cancel", &claimed).unwrap()["job"].clone();
    assert_eq!(
        f.action("discardPartials", &cancelled).unwrap_err(),
        "workers_active"
    );
    artifacts.assert_present();
    let drained = f
        .event(&claimed, "discard-drained", "drained", json!({}))
        .unwrap()["job"]
        .clone();
    assert_eq!(
        f.action("discardPartials", &cancelled).unwrap_err(),
        "revision_conflict"
    );
    assert_eq!(
        f.action("discardPartials", &drained).unwrap()["job"],
        drained
    );
    assert_eq!(f.current(&drained), drained);
    artifacts.assert_removed();
    assert_eq!(f.pending(), 0);
}

#[test]
fn obsolete_discard_generation_cannot_delete_a_new_attempts_resume_files() {
    let mut f = Fixture::new();
    let destination = f.destination("new-attempt.mp3");
    let job = f.enqueue("new-attempt", &destination);
    f.ready();
    let artifacts = Artifacts::create(
        &destination,
        &destination,
        job["taskId"].as_str().unwrap(),
        false,
    );
    fs::remove_file(&artifacts.part).unwrap();
    fs::create_dir(&artifacts.part).unwrap();
    assert_eq!(f.action("discardPartials", &job).unwrap()["job"], job);
    assert_eq!(f.pending(), 1);
    let cancelled = f.action("cancel", &job).unwrap()["job"].clone();
    let retried = f.action("retry", &cancelled).unwrap()["job"].clone();
    fs::remove_dir(&artifacts.part).unwrap();
    fs::write(&artifacts.part, b"new attempt resume bytes").unwrap();
    let claimed = f.claim();
    assert_eq!(claimed["generation"], retried["generation"]);
    f.event(&claimed, "new-attempt-failed", "failed", json!({}))
        .unwrap();
    // Accepted drain is a cleanup retry point. It must retire the obsolete
    // intent without deleting this newer generation's resumable bytes.
    assert_eq!(
        f.event(&claimed, "new-attempt-drained", "drained", json!({}))
            .unwrap()["accepted"],
        true
    );
    assert_eq!(f.pending(), 0);
    artifacts.assert_present();
    assert_eq!(
        fs::read(&artifacts.part).unwrap(),
        b"new attempt resume bytes"
    );
}

#[test]
fn historical_cleanup_migration_is_committed_once_per_store() {
    let mut f = Fixture::new();
    let destination = f.destination("migrated-once.mp3");
    let mut job = f.enqueue("migrated-once", &destination);
    job["phase"] = "completed".into();
    job["filePath"] = json!(destination);
    f.persist(&job);
    let task = job["taskId"].as_str().unwrap();
    let artifacts = Artifacts::create(&destination, &destination, task, true);
    f.ready();
    artifacts.assert_removed();
    assert_eq!(f.pending(), 0);
    // Once historical ownership has been transferred, subsequent launches use
    // queued work rather than rescanning every completed job's directory.
    let later = Artifacts::create(&destination, &destination, task, true);
    f.restart();
    f.ready();
    later.assert_present();
    assert_eq!(f.pending(), 0);
    assert_eq!(f.current(&job)["phase"], "completed");
}

#[test]
fn historical_migration_preserves_pending_discard_intent() {
    let mut f = Fixture::new();
    let destination = f.destination("pending-discard.mp3");
    let mut job = f.enqueue("pending-discard", &destination);
    job["phase"] = "completed".into();
    job["filePath"] = json!(destination);
    job["transferComplete"] = true.into();
    f.persist(&job);
    let artifacts = Artifacts::create(
        &destination,
        &destination,
        job["taskId"].as_str().unwrap(),
        false,
    );
    fs::remove_file(&artifacts.part).unwrap();
    fs::create_dir(&artifacts.part).unwrap();
    f.action("discardPartials", &job).unwrap();
    assert_eq!(f.pending(), 1);
    f.ready();
    let (discard, generation): (bool, String) = STORES.get().unwrap().lock().unwrap()[&f.path]
        .query_row(
            "SELECT discard,generation FROM dl2_artifact_cleanup WHERE task_id=?",
            [job["taskId"].as_str().unwrap()],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
        .unwrap();
    assert!(
        discard,
        "restore must preserve the stronger queued discard request"
    );
    assert_eq!(generation, job["generation"].as_str().unwrap());
    artifacts.assert_present();
    assert_eq!(f.current(&job)["phase"], "completed");
}
