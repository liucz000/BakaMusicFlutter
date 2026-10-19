use super::*;
use directory::DirectoryLocation;

fn observation(name: &str) -> Observation {
    Observation {
        locator: name.into(),
        size: 42,
        modified_ms: Some(100),
    }
}

fn commit(
    lib: &mut Library,
    source: &str,
    generation: u64,
    sequence: u64,
    names: &[&str],
    complete: bool,
) -> Result<Commit> {
    let observations = names
        .iter()
        .map(|name| observation(name))
        .collect::<Vec<_>>();
    let locations = names
        .iter()
        .map(|name| DirectoryLocation {
            locator: (*name).into(),
            directory_id: "original-parent".into(),
            relative_directory: "Album".into(),
        })
        .collect::<Vec<_>>();
    lib.commit_directory_batch(
        source,
        generation,
        sequence,
        observations,
        complete,
        &locations,
    )
}

#[test]
fn completed_rescan_adds_new_prunes_old_and_cascades_only_its_source_atomically() {
    let storage = tempfile::tempdir().unwrap();
    let path = storage.path().join("library.db");
    let mut lib = Library::open(&path).unwrap();
    let source = lib.create_source().unwrap();
    let other = lib.create_source().unwrap();
    for id in [&source, &other] {
        let generation = lib.start_scan(id).unwrap();
        commit(
            &mut lib,
            id,
            generation,
            0,
            &["keep.flac", "deleted.flac", "cover.jpg"],
            true,
        )
        .unwrap();
    }
    let keep = lib.asset_by_locator(&source, "keep.flac").unwrap();
    let deleted = lib.asset_by_locator(&source, "deleted.flac").unwrap();
    let cover = lib.asset_by_locator(&source, "cover.jpg").unwrap();
    let other_asset = lib.asset_by_locator(&other, "deleted.flac").unwrap();
    let playlist = lib.create_playlist("Keep this playlist").unwrap();
    for asset in [&keep, &deleted, &other_asset] {
        lib.store_metadata(asset, 1, &serde_json::json!({
            "status":"parsed", "title":asset.observed.locator, "artists":["Artist"], "album":"Album"
        })).unwrap();
        lib.set_favorite(&asset.track_id, &asset.id, true).unwrap();
        lib.set_playlist_track(&playlist.id, &asset.track_id, &asset.id, true)
            .unwrap();
    }
    // Include a previously marked missing image, as on the reported device.
    lib.db
        .execute("UPDATE assets SET available=0 WHERE id=?1", [&cover.id])
        .unwrap();
    let generation = lib.start_scan(&source).unwrap();
    commit(
        &mut lib,
        &source,
        generation,
        0,
        &["keep.flac", "added.flac"],
        false,
    )
    .unwrap();
    assert!(lib.asset(&deleted.id).unwrap().available);
    assert_eq!(lib.page(&source, None, 10).unwrap().len(), 4);
    lib.db.execute_batch("CREATE TRIGGER deny_prune BEFORE DELETE ON assets BEGIN SELECT RAISE(ABORT,'fixture'); END;").unwrap();
    assert!(commit(&mut lib, &source, generation, 1, &[], true).is_err());
    assert_eq!(lib.progress(&source).unwrap().state, "running");
    assert_eq!(lib.progress(&source).unwrap().next_sequence, 1);
    assert!(lib.is_favorite(&deleted.track_id).unwrap());
    assert_eq!(lib.playlist_page(&playlist.id, 0, 10).unwrap().len(), 3);
    assert!(lib.asset(&deleted.id).is_ok());
    lib.db.execute_batch("DROP TRIGGER deny_prune;").unwrap();
    assert_eq!(
        commit(&mut lib, &source, generation, 1, &[], true).unwrap(),
        Commit::Applied
    );
    assert_eq!(
        commit(&mut lib, &source, generation, 1, &[], true).unwrap(),
        Commit::Replayed
    );
    drop(lib);
    let mut lib = Library::open(&path).unwrap();
    assert_eq!(lib.page(&source, None, 10).unwrap().len(), 2);
    assert_eq!(
        lib.asset_by_locator(&source, "keep.flac").unwrap().id,
        keep.id
    );
    assert!(
        lib.asset_by_locator(&source, "added.flac")
            .unwrap()
            .available
    );
    assert!(matches!(lib.asset(&deleted.id), Err(Error::AssetMissing)));
    assert!(matches!(lib.asset(&cover.id), Err(Error::AssetMissing)));
    assert_eq!(lib.page(&other, None, 10).unwrap().len(), 3);
    assert_eq!(lib.playlist_page(&playlist.id, 0, 10).unwrap().len(), 2);
    assert_eq!(lib.all_favorites_page(None, None, 10).unwrap().len(), 2);
    assert_eq!(
        lib.folders_page(&source, None, 10).unwrap()[0].track_count,
        2
    );
    for table in [
        "track_metadata",
        "artist_memberships",
        "album_memberships",
        "asset_directories",
    ] {
        let count: i64 = lib
            .db
            .query_row(
                &format!("SELECT count(*) FROM {table} WHERE asset_id=?1"),
                [&deleted.id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(count, 0, "{table}");
    }
    // A genuinely empty, successful scan also synchronizes removals.
    let generation = lib.start_scan(&source).unwrap();
    commit(&mut lib, &source, generation, 0, &[], true).unwrap();
    assert!(lib.page(&source, None, 10).unwrap().is_empty());
    assert_eq!(lib.playlist_page(&playlist.id, 0, 10).unwrap().len(), 1);
    assert_eq!(lib.playlists(None, 10).unwrap().len(), 1);
}

#[test]
fn incomplete_denied_failed_and_stale_scans_cannot_prune_old_tracks() {
    let storage = tempfile::tempdir().unwrap();
    let path = storage.path().join("library.db");
    let mut lib = Library::open(&path).unwrap();
    let source = lib.create_source().unwrap();
    let generation = lib.start_scan(&source).unwrap();
    commit(&mut lib, &source, generation, 0, &["old.flac"], true).unwrap();
    for terminal in [
        "paused",
        "cancelled",
        "failed",
        "offline",
        "permissionRequired",
    ] {
        let generation = lib.start_scan(&source).unwrap();
        commit(&mut lib, &source, generation, 0, &[], false).unwrap();
        match terminal {
            "paused" => lib.pause(&source, generation).unwrap(),
            "cancelled" => lib.cancel(&source, generation).unwrap(),
            "failed" => lib.fail(&source, generation).unwrap(),
            availability => {
                lib.set_source_availability(&source, generation, availability)
                    .unwrap();
            }
        }
        assert!(
            commit(&mut lib, &source, generation, 1, &[], true).is_err(),
            "{terminal}"
        );
        assert!(lib.asset_by_locator(&source, "old.flac").unwrap().available);
        let current = lib.progress(&source).unwrap().generation;
        lib.set_source_availability(&source, current, "available")
            .unwrap();
    }
    let stale = lib.start_scan(&source).unwrap();
    let current = lib.start_scan(&source).unwrap();
    assert!(commit(&mut lib, &source, stale, 0, &[], true).is_err());
    drop(lib);
    let mut lib = Library::open(&path).unwrap();
    assert!(lib.asset_by_locator(&source, "old.flac").unwrap().available);
    commit(&mut lib, &source, current, 0, &[], true).unwrap();
    assert!(lib.page(&source, None, 10).unwrap().is_empty());
}
