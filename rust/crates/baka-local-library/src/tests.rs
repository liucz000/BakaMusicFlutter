use super::*;
fn obs(locator: &str) -> Observation {
    Observation {
        locator: locator.into(),
        size: 42,
        modified_ms: Some(100),
    }
}
fn setup() -> (tempfile::TempDir, Library, String) {
    let dir = tempfile::tempdir().unwrap();
    let mut lib = Library::open(dir.path().join("local_library.db")).unwrap();
    let source = lib.create_source().unwrap();
    (dir, lib, source)
}

#[test]
fn durable_identity_and_progress_survive_reopen_and_repeat_scan() {
    let (dir, mut lib, source) = setup();
    assert!(Uuid::parse_str(&source).is_ok());
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(
        &source,
        generation,
        0,
        vec![obs("content://provider/A%2FB")],
        true,
    )
    .unwrap();
    let before = lib.page(&source, None, 10).unwrap();
    assert!(Uuid::parse_str(&before[0].id).is_ok());
    assert!(Uuid::parse_str(&before[0].track_id).is_ok());
    assert_ne!(before[0].id, before[0].track_id);
    drop(lib);
    let mut lib = Library::open(dir.path().join("local_library.db")).unwrap();
    assert_eq!(lib.page(&source, None, 10).unwrap(), before);
    assert_eq!(lib.progress(&source).unwrap().state, "complete");
    let next = lib.start_scan(&source).unwrap();
    assert!(next > generation);
    lib.commit_batch(
        &source,
        next,
        0,
        vec![obs("content://provider/A%2FB")],
        true,
    )
    .unwrap();
    assert_eq!(lib.page(&source, None, 10).unwrap(), before);
}

#[test]
fn retries_are_idempotent_including_final_batch_after_reopen() {
    let (dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    for complete in [false, true] {
        let sequence = u64::from(complete);
        let items = vec![obs(if complete { "b" } else { "a" })];
        assert_eq!(
            lib.commit_batch(&source, generation, sequence, items.clone(), complete)
                .unwrap(),
            Commit::Applied
        );
        assert_eq!(
            lib.commit_batch(&source, generation, sequence, items.clone(), complete)
                .unwrap(),
            Commit::Replayed
        );
    }
    drop(lib);
    let mut lib = Library::open(dir.path().join("local_library.db")).unwrap();
    assert_eq!(
        lib.commit_batch(&source, generation, 1, vec![obs("b")], true)
            .unwrap(),
        Commit::Replayed
    );
    assert!(matches!(
        lib.commit_batch(&source, generation, 1, vec![obs("different")], true),
        Err(Error::ReplayMismatch)
    ));
    assert_eq!(lib.page(&source, None, 10).unwrap().len(), 2);
    assert_eq!(lib.progress(&source).unwrap().committed_observations, 2);
}

#[test]
fn failed_transaction_rolls_back_assets_tracks_cursor_and_seen_markers() {
    let (_dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    lib.db.execute_batch("CREATE TRIGGER inject_failure BEFORE INSERT ON assets WHEN NEW.locator='b' BEGIN SELECT RAISE(ABORT,'test write failure'); END;").unwrap();
    assert!(
        lib.commit_batch(&source, generation, 0, vec![obs("a"), obs("b")], true)
            .is_err()
    );
    assert!(lib.page(&source, None, 10).unwrap().is_empty());
    assert_eq!(lib.progress(&source).unwrap().next_sequence, 0);
    let count: i64 = lib
        .db
        .query_row("SELECT count(*) FROM tracks", [], |r| r.get(0))
        .unwrap();
    assert_eq!(count, 0);
    lib.db.execute_batch("DROP TRIGGER inject_failure").unwrap();
    lib.commit_batch(&source, generation, 0, vec![obs("a"), obs("b")], true)
        .unwrap();
    assert_eq!(lib.page(&source, None, 10).unwrap().len(), 2);
}

#[test]
fn interrupted_cancelled_and_failed_scans_do_not_mark_unseen_missing() {
    let (dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, generation, 0, vec![obs("a"), obs("b")], true)
        .unwrap();
    for fail in [false, true] {
        let generation = lib.start_scan(&source).unwrap();
        lib.commit_batch(&source, generation, 0, vec![obs("a")], false)
            .unwrap();
        if fail {
            lib.fail(&source, generation).unwrap();
        } else {
            lib.cancel(&source, generation).unwrap();
        }
        assert!(
            lib.commit_batch(&source, generation, 1, vec![], true)
                .is_err()
        );
        assert!(
            lib.page(&source, None, 10)
                .unwrap()
                .iter()
                .all(|a| a.available)
        );
    }
    let old = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, old, 0, vec![obs("a")], false)
        .unwrap();
    drop(lib);
    let mut lib = Library::open(dir.path().join("local_library.db")).unwrap();
    assert!(
        lib.page(&source, None, 10)
            .unwrap()
            .iter()
            .all(|a| a.available)
    );
    let new = lib.start_scan(&source).unwrap();
    assert!(matches!(
        lib.commit_batch(&source, old, 1, vec![], true),
        Err(Error::Policy(ImportError::StaleGeneration))
    ));
    lib.commit_batch(&source, new, 0, vec![obs("a")], true)
        .unwrap();
    let rows = lib.page(&source, None, 10).unwrap();
    assert!(
        rows.iter()
            .find(|a| a.observed.locator == "a")
            .unwrap()
            .available
    );
    assert!(
        !rows
            .iter()
            .find(|a| a.observed.locator == "b")
            .unwrap()
            .available
    );
}

#[test]
fn refresh_and_reappearance_preserve_track_revision_and_identity() {
    let (_dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, generation, 0, vec![obs("a")], true)
        .unwrap();
    lib.db
        .execute("UPDATE tracks SET metadata_revision=7,metadata_stale=0", [])
        .unwrap();
    let before = lib.page(&source, None, 10).unwrap().remove(0);
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, generation, 0, vec![], true)
        .unwrap();
    let mut changed = obs("a");
    changed.size = 99;
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, generation, 0, vec![changed], true)
        .unwrap();
    let after = lib.page(&source, None, 10).unwrap().remove(0);
    assert_eq!(after.id, before.id);
    assert_eq!(after.track_id, before.track_id);
    assert_eq!(after.metadata_revision, 7);
    assert!(after.available);
    assert_eq!(after.observed.size, 99);
    let stale: bool = lib
        .db
        .query_row("SELECT metadata_stale FROM tracks", [], |r| r.get(0))
        .unwrap();
    assert!(stale);
}

#[test]
fn pagination_and_sources_remain_independent() {
    let (_dir, mut lib, source) = setup();
    let second = lib.create_source().unwrap();
    for s in [&source, &second] {
        let g = lib.start_scan(s).unwrap();
        lib.commit_batch(
            s,
            g,
            0,
            (0..9).map(|i| obs(&format!("{i}"))).collect(),
            true,
        )
        .unwrap();
    }
    let mut ids = Vec::new();
    let mut cursor = None;
    loop {
        let page = lib.page(&source, cursor.as_deref(), 2).unwrap();
        if page.is_empty() {
            break;
        }
        cursor = Some(page.last().unwrap().id.clone());
        ids.extend(page.into_iter().map(|a| a.id));
    }
    assert_eq!(ids.len(), 9);
    assert!(ids.windows(2).all(|w| w[0] < w[1]));
    assert!(
        lib.page(&second, None, 20)
            .unwrap()
            .iter()
            .all(|a| !ids.contains(&a.id))
    );
    let g = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, g, 0, vec![], true).unwrap();
    assert!(
        lib.page(&second, None, 20)
            .unwrap()
            .iter()
            .all(|a| a.available)
    );
    assert!(lib.page(&source, None, 0).is_err());
    assert!(lib.page(&source, None, 257).is_err());
}

#[test]
fn pause_persists_and_second_owner_cannot_revive_old_generation() {
    let (dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    lib.pause(&source, generation).unwrap();
    let mut other = Library::open(dir.path().join("local_library.db")).unwrap();
    assert_eq!(other.progress(&source).unwrap().state, "paused");
    assert!(
        other
            .commit_batch(&source, generation, 0, vec![obs("a")], true)
            .is_err()
    );
    other.resume(&source, generation).unwrap();
    let next = other.start_scan(&source).unwrap();
    assert!(lib.cancel(&source, generation).is_err());
    assert!(
        lib.commit_batch(&source, generation, 0, vec![obs("a")], true)
            .is_err()
    );
    lib.commit_batch(&source, next, 0, vec![obs("a")], true)
        .unwrap();
}

#[test]
fn incompatible_and_foreign_databases_are_not_migrated() {
    let dir = tempfile::tempdir().unwrap();
    for (name, sql) in [
        (
            "future",
            "PRAGMA application_id=1111575372; PRAGMA user_version=99;",
        ),
        (
            "foreign",
            "CREATE TABLE online_tracks(id TEXT); INSERT INTO online_tracks VALUES('keep');",
        ),
    ] {
        let path = dir.path().join(name);
        let db = Connection::open(&path).unwrap();
        db.execute_batch(sql).unwrap();
        drop(db);
        assert!(matches!(
            Library::open(&path),
            Err(Error::IncompatibleDatabase)
        ));
        let db = Connection::open(&path).unwrap();
        if name == "foreign" {
            let value: String = db
                .query_row("SELECT id FROM online_tracks", [], |r| r.get(0))
                .unwrap();
            assert_eq!(value, "keep");
        } else {
            assert_eq!(
                db.pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
                    .unwrap(),
                99
            );
        }
    }
}

#[test]
fn invalid_batches_do_not_advance_checkpoint() {
    let (_dir, mut lib, source) = setup();
    let g = lib.start_scan(&source).unwrap();
    for rows in [
        vec![obs("a"), obs("a")],
        vec![obs("")],
        vec![],
        vec![Observation {
            size: u64::MAX,
            ..obs("huge")
        }],
    ] {
        assert!(lib.commit_batch(&source, g, 0, rows, false).is_err());
        assert_eq!(lib.progress(&source).unwrap().next_sequence, 0);
        assert!(lib.page(&source, None, 10).unwrap().is_empty());
    }
}

#[test]
fn final_checkpoint_failure_rolls_back_missing_flags_and_can_resume_after_reopen() {
    let (dir, mut lib, source) = setup();
    let g = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, g, 0, vec![obs("a"), obs("b")], true)
        .unwrap();
    let g = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, g, 0, vec![obs("a")], false)
        .unwrap();
    lib.db.execute_batch("CREATE TRIGGER late_failure BEFORE UPDATE OF sequence ON sources BEGIN SELECT RAISE(ABORT,'late failure'); END;").unwrap();
    assert!(lib.commit_batch(&source, g, 1, vec![], true).is_err());
    assert!(
        lib.page(&source, None, 10)
            .unwrap()
            .iter()
            .all(|a| a.available)
    );
    assert_eq!(lib.progress(&source).unwrap().next_sequence, 1);
    lib.db.execute_batch("DROP TRIGGER late_failure").unwrap();
    drop(lib);
    let mut lib = Library::open(dir.path().join("local_library.db")).unwrap();
    assert_eq!(lib.progress(&source).unwrap().committed_observations, 1);
    lib.commit_batch(&source, g, 1, vec![], true).unwrap();
    let rows = lib.page(&source, None, 10).unwrap();
    assert!(
        !rows
            .iter()
            .find(|a| a.observed.locator == "b")
            .unwrap()
            .available
    );
}

#[test]
fn sources_are_bounded_and_keyset_paginated_after_reopen() {
    let (dir, mut library, first) = setup();
    let second = library.create_source().unwrap();
    let third = library.create_source().unwrap();
    let mut expected = [first, second, third];
    expected.sort();
    drop(library);
    let library = Library::open(dir.path().join("local_library.db")).unwrap();
    assert_eq!(library.sources(None, 2).unwrap(), expected[..2]);
    assert_eq!(
        library.sources(Some(&expected[1]), 2).unwrap(),
        expected[2..]
    );
    assert!(library.sources(Some(&expected[2]), 2).unwrap().is_empty());
    assert!(library.sources(None, 0).is_err());
    assert!(library.sources(None, 257).is_err());
}
