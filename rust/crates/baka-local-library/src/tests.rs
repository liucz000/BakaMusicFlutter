use super::*;
#[test]
fn simplified_traditional_search_covers_all_paths_and_existing_indexes() {
    let (dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(
        &source,
        generation,
        0,
        vec![obs("音樂/愛%_歌.flac"), obs("音乐/爱%_歌.flac")],
        true,
    )
    .unwrap();
    let assets = lib.page(&source, None, 10).unwrap();
    for (index, asset) in assets.iter().enumerate() {
        let mut metadata = parsed_metadata(if index == 0 {
            "後來頭髮 LIVE"
        } else {
            "后来头发 LIVE"
        });
        metadata["artists"] = serde_json::json!(["周杰倫"]);
        metadata["album"] = serde_json::json!("葉惠美");
        metadata["albumArtists"] = serde_json::json!(["樂團"]);
        metadata["fileName"] = serde_json::json!("愛%_歌.flac");
        lib.store_metadata(asset, generation, &metadata).unwrap();
        lib.set_favorite(&asset.track_id, &asset.id, true).unwrap();
    }
    assert_eq!(lib.search(&source, "乐团", None, 10).unwrap().len(), 2);
    lib.db
        .execute("UPDATE track_metadata SET search_text = lower(json_extract(payload, '$.title') || char(10) || json_extract(payload, '$.artists[0]') || char(10) || json_extract(payload, '$.album'))", [])
        .unwrap();
    drop(lib);
    let lib = Library::open(dir.path().join("local_library.db")).unwrap();
    for query in [
        "後來",
        "后来",
        "後来",
        "髮",
        "发",
        "周杰伦",
        "周杰倫",
        "叶惠美",
        "葉惠美",
        "音乐",
        "音樂",
        "爱%_歌",
        "愛%_歌",
        "live",
    ] {
        assert_eq!(
            lib.search(&source, query, None, 10).unwrap().len(),
            2,
            "source: {query}"
        );
        assert_eq!(
            lib.all_metadata_page(Some(query), None, 10).unwrap().len(),
            2,
            "all: {query}"
        );
        assert_eq!(
            lib.favorite_page(&source, Some(query), None, 10)
                .unwrap()
                .len(),
            2,
            "favorites: {query}"
        );
        assert_eq!(
            lib.all_favorites_page(Some(query), None, 10).unwrap().len(),
            2,
            "all favorites: {query}"
        );
        for scope in [
            serde_json::json!({"query":query}),
            serde_json::json!({"query":query,"source":source,"favorites":true}),
            serde_json::json!({"query":query,"artist":"周杰倫"}),
        ] {
            assert_eq!(
                lib.browse_index(&scope).unwrap()["entries"]
                    .as_array()
                    .unwrap()
                    .len(),
                2,
                "index: {query}"
            );
        }
    }
    let first = lib.search(&source, "後來", None, 1).unwrap();
    let second = lib
        .search(&source, "后来", Some(&first[0].asset.id), 1)
        .unwrap();
    assert_eq!(second.len(), 1);
    assert_ne!(first[0].asset.id, second[0].asset.id);
    assert_eq!(
        lib.search(&source, "爱%_歌", None, 10).unwrap()[0]
            .asset
            .observed
            .locator,
        assets[0].observed.locator
    );
    assert!(
        lib.search(&source, "爱%_不存在", None, 10)
            .unwrap()
            .is_empty()
    );
}
fn obs(locator: &str) -> Observation {
    Observation {
        locator: locator.into(),
        size: 42,
        modified_ms: Some(100),
    }
}

#[test]
fn favorites_survive_reopen_rescan_missing_files_and_isolate_sources() {
    let (dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(
        &source,
        generation,
        0,
        vec![obs("one.flac"), obs("two.flac")],
        true,
    )
    .unwrap();
    let assets = lib.page(&source, None, 10).unwrap();
    for asset in &assets {
        lib.set_favorite(&asset.track_id, &asset.id, true).unwrap();
        lib.set_favorite(&asset.track_id, &asset.id, true).unwrap();
    }
    assert!(
        lib.set_favorite(&assets[0].track_id, &assets[1].id, false)
            .is_err()
    );
    assert!(lib.set_favorite("unknown", &assets[0].id, true).is_err());
    assert!(
        lib.metadata_page(&source, None, 10)
            .unwrap()
            .iter()
            .all(|e| e.favorite)
    );
    assert_eq!(lib.favorite_page(&source, None, None, 10).unwrap().len(), 2);
    let first = lib.favorite_page(&source, None, None, 1).unwrap().remove(0);
    let second = lib
        .favorite_page(&source, None, Some(&first.asset.id), 1)
        .unwrap()
        .remove(0);
    assert_ne!(first.asset.id, second.asset.id);
    assert_eq!(
        lib.favorite_page(&source, Some("one"), None, 10)
            .unwrap()
            .len(),
        1
    );
    assert!(
        lib.favorite_page(&source, Some("%"), None, 10)
            .unwrap()
            .is_empty()
    );
    assert!(lib.favorite_page(&source, Some(""), None, 10).is_err());
    assert!(lib.favorite_page(&source, None, None, 257).is_err());
    let other = lib.create_source().unwrap();
    assert!(
        lib.favorite_page(&other, None, None, 10)
            .unwrap()
            .is_empty()
    );
    drop(lib);
    let mut lib = Library::open(dir.path().join("local_library.db")).unwrap();
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(
        &source,
        generation,
        0,
        vec![obs("one.flac"), obs("two.flac")],
        true,
    )
    .unwrap();
    assert!(lib.is_favorite(&assets[0].track_id).unwrap());
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, generation, 0, vec![], true)
        .unwrap();
    assert!(
        lib.favorite_page(&source, None, None, 10)
            .unwrap()
            .iter()
            .all(|e| !e.asset.available && e.favorite)
    );
    lib.set_source_availability(&source, generation, "offline")
        .unwrap();
    lib.set_favorite(&assets[0].track_id, &assets[0].id, false)
        .unwrap();
    lib.set_favorite(&assets[0].track_id, &assets[0].id, false)
        .unwrap();
    assert!(!lib.is_favorite(&assets[0].track_id).unwrap());
    assert_eq!(lib.favorite_page(&source, None, None, 10).unwrap().len(), 1);
}

#[test]
fn v4_favorites_migration_preserves_tracks_and_rolls_back_conflicts() {
    for conflict in [false, true] {
        let (dir, lib, source) = setup();
        lib.db
            .execute_batch("DROP VIEW favorite_assets; DROP VIEW visible_assets; DROP VIEW original_members; DROP TABLE original_assets; DROP TABLE directory_roots; DROP TABLE asset_directories; DROP TABLE album_memberships; DROP TABLE artist_memberships; DROP TABLE playlist_entries; DROP TABLE playlists; DROP TABLE favorites; PRAGMA user_version=4;")
            .unwrap();
        if conflict {
            lib.db
                .execute_batch("CREATE TABLE favorites(keep TEXT);")
                .unwrap();
        }
        drop(lib);
        let path = dir.path().join("local_library.db");
        if conflict {
            assert!(Library::open(&path).is_err());
            let db = Connection::open(path).unwrap();
            assert_eq!(
                db.pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
                    .unwrap(),
                4
            );
            assert!(db.prepare("SELECT keep FROM favorites").is_ok());
        } else {
            let lib = Library::open(path).unwrap();
            assert!(
                lib.favorite_page(&source, None, None, 10)
                    .unwrap()
                    .is_empty()
            );
            assert_eq!(lib.sources(None, 10).unwrap(), vec![source]);
        }
    }
}
#[test]
fn collection_index_spans_sources_without_merging_identity_and_preserves_offline_groups() {
    let (_dir, mut library, source) = setup();
    let second = library.create_source().unwrap();
    for current in [&source, &second] {
        let generation = library.start_scan(current).unwrap();
        library
            .commit_batch(current, generation, 0, vec![obs("song.flac")], true)
            .unwrap();
        let asset = library.page(current, None, 10).unwrap().remove(0);
        library
            .store_metadata(&asset, generation, &parsed_metadata("Song"))
            .unwrap();
        library
            .db
            .execute(
                "INSERT INTO asset_directories VALUES(?1,?2,'root','')",
                params![asset.id, current],
            )
            .unwrap();
    }
    library
        .set_source_availability(&second, 1, "offline")
        .unwrap();
    for kind in ["albums", "artists", "folders"] {
        let all = library.collection_index(kind, None, 50000).unwrap();
        assert_eq!(all.len(), 2, "{kind}");
        assert_ne!(all[0]["sourceId"], all[1]["sourceId"]);
        assert_eq!(all[0]["trackCount"], 1);
        assert!(all.iter().any(|item| item["availability"] == "offline"));
        assert_eq!(
            library
                .collection_index(kind, Some(&source), 50000)
                .unwrap()
                .len(),
            1
        );
        assert_eq!(library.collection_index(kind, None, 1).unwrap().len(), 1);
        for item in all {
            let id = item["firstAssetId"].as_str().unwrap();
            assert_eq!(library.metadata_by_ids(&[id.to_owned()]).unwrap().len(), 1);
        }
    }
    assert!(
        library
            .collection_index("albums", Some("missing"), 50000)
            .is_err()
    );
    assert!(
        library
            .collection_index("unsafe table", None, 50000)
            .is_err()
    );
    assert!(library.collection_index("albums", None, 0).is_err());
    assert!(library.collection_index("albums", None, 50001).is_err());
    library.remove_source(&source).unwrap();
    assert_eq!(
        library
            .collection_index("albums", None, 50000)
            .unwrap()
            .len(),
        1
    );
}

fn setup() -> (tempfile::TempDir, Library, String) {
    let dir = tempfile::tempdir().unwrap();
    let mut lib = Library::open(dir.path().join("local_library.db")).unwrap();
    let source = lib.create_source().unwrap();
    (dir, lib, source)
}

#[test]
fn browse_playback_covers_complete_results_in_display_order_and_skips_offline_sources() {
    let (_dir, mut library, source) = setup();
    let second = library.create_source().unwrap();
    for current in [&source, &second] {
        let generation = library.start_scan(current).unwrap();
        library
            .commit_batch(
                current,
                generation,
                0,
                (0..70).map(|index| obs(&format!("{index}.flac"))).collect(),
                true,
            )
            .unwrap();
        for (index, asset) in library.page(current, None, 100).unwrap().iter().enumerate() {
            library
                .store_metadata(
                    asset,
                    generation,
                    &parsed_metadata(&format!("Track {index:03}")),
                )
                .unwrap();
        }
    }
    let index = library.browse_index(&serde_json::json!({})).unwrap();
    let snapshot = library.browse_playback(None, None).unwrap();
    assert_eq!(snapshot["tracks"].as_array().unwrap().len(), 140);
    let expected: Vec<_> = index["entries"]
        .as_array()
        .unwrap()
        .iter()
        .map(|entry| &entry["assetId"])
        .collect();
    let actual: Vec<_> = snapshot["tracks"]
        .as_array()
        .unwrap()
        .iter()
        .map(|entry| &entry["asset"]["id"])
        .collect();
    assert_eq!(actual, expected);
    let asset = library.page(&source, None, 1).unwrap().remove(0);
    library
        .set_favorite(&asset.track_id, &asset.id, true)
        .unwrap();
    let scope = serde_json::json!({"source":source,"favorites":true,"query":"Track"});
    let filtered = library.browse_scope_playback(&scope).unwrap();
    assert_eq!(filtered["tracks"].as_array().unwrap().len(), 1);
    assert_eq!(filtered["tracks"][0]["asset"]["id"], asset.id);
    let absent = library
        .browse_scope_playback(&serde_json::json!({
            "source":source,"artist":"absent"
        }))
        .unwrap();
    assert!(absent["tracks"].as_array().unwrap().is_empty());
    library
        .set_source_availability(&second, 1, "offline")
        .unwrap();
    let snapshot = library.browse_playback(None, Some("Track 001")).unwrap();
    assert_eq!(snapshot["tracks"].as_array().unwrap().len(), 1);
    assert_eq!(snapshot["skipped"], 1);
    let snapshot = library.browse_playback(Some(&source), None).unwrap();
    assert_eq!(snapshot["tracks"].as_array().unwrap().len(), 70);
    assert_eq!(snapshot["skipped"], 0);
    assert_eq!(
        library.browse_playback(None, Some("absent")).unwrap()["tracks"],
        serde_json::json!([])
    );
    assert_eq!(library.favorite_count().unwrap(), 1);
    assert!(library.browse_playback(Some("absent"), None).is_err());
}

#[test]
fn browse_playback_budget_rejection_leaves_the_library_usable() {
    let (_dir, mut library, source) = setup();
    let generation = library.start_scan(&source).unwrap();
    for batch in 0..40 {
        library
            .commit_batch(
                &source,
                generation,
                batch,
                (0..256)
                    .map(|index| obs(&format!("song{:05}.flac", batch * 256 + index)))
                    .collect(),
                batch == 39,
            )
            .unwrap();
    }
    assert!(matches!(
        library.browse_playback(None, None),
        Err(Error::BrowseTooLarge)
    ));
    let result = library
        .browse_playback(Some(&source), Some("song00001"))
        .unwrap();
    assert_eq!(result["tracks"].as_array().unwrap().len(), 1);
    assert_eq!(library.favorite_count().unwrap(), 0);
    assert_eq!(library.progress(&source).unwrap().state, "complete");
}

#[test]
fn maintenance_removes_only_confirmed_missing_records_and_invalidates_replays() {
    let (directory, mut library, source) = setup();
    let other = library.create_source().unwrap();
    for current in [&source, &other] {
        let generation = library.start_scan(current).unwrap();
        library
            .commit_batch(
                current,
                generation,
                0,
                vec![obs("keep.flac"), obs("gone.flac")],
                true,
            )
            .unwrap();
    }
    let assets = library.page(&source, None, 10).unwrap();
    let playlist = library.create_playlist("Keep my playlist").unwrap();
    for asset in &assets {
        library
            .store_metadata(asset, 1, &parsed_metadata(&asset.observed.locator))
            .unwrap();
        library
            .set_favorite(&asset.track_id, &asset.id, true)
            .unwrap();
        library
            .set_playlist_track(&playlist.id, &asset.track_id, &asset.id, true)
            .unwrap();
    }
    let generation = library.start_scan(&source).unwrap();
    library
        .commit_batch(&source, generation, 0, vec![obs("keep.flac")], true)
        .unwrap();
    assert_eq!(library.missing_count(&source).unwrap(), 1);
    assert_eq!(library.remove_missing(&source).unwrap(), 1);
    let survivor = library.page(&source, None, 10).unwrap();
    assert_eq!(survivor.len(), 1);
    assert_eq!(survivor[0].observed.locator, "keep.flac");
    assert_eq!(library.favorite_count().unwrap(), 1);
    assert_eq!(library.playlist_page(&playlist.id, 0, 10).unwrap().len(), 1);
    assert_eq!(library.page(&other, None, 10).unwrap().len(), 2);
    assert!(
        library
            .commit_batch(&source, generation, 0, vec![obs("keep.flac")], true)
            .is_err()
    );
    let generation = library.start_scan(&source).unwrap();
    library
        .commit_batch(
            &source,
            generation,
            0,
            vec![obs("keep.flac"), obs("gone.flac")],
            true,
        )
        .unwrap();
    assert_eq!(library.page(&source, None, 10).unwrap().len(), 2);
    assert_eq!(library.favorite_count().unwrap(), 1);
    drop(library);
    let library = Library::open(directory.path().join("local_library.db")).unwrap();
    assert_eq!(library.page(&source, None, 10).unwrap().len(), 2);
    assert_eq!(library.favorite_count().unwrap(), 1);
}

#[test]
fn maintenance_never_cleans_offline_or_partial_scans() {
    let (_directory, mut library, source) = setup();
    let generation = library.start_scan(&source).unwrap();
    library
        .commit_batch(&source, generation, 0, vec![obs("keep.flac")], true)
        .unwrap();
    let generation = library.start_scan(&source).unwrap();
    assert_eq!(library.missing_count(&source).unwrap(), 0);
    assert!(library.remove_missing(&source).is_err());
    library.pause(&source, generation).unwrap();
    assert!(library.remove_missing(&source).is_err());
    library
        .set_source_availability(&source, generation, "offline")
        .unwrap();
    assert!(library.remove_missing(&source).is_err());
    assert_eq!(library.page(&source, None, 10).unwrap().len(), 1);
    assert_eq!(library.remove_source(&source).unwrap(), 1);
    assert!(library.source(&source).is_err());
}

#[test]
fn maintenance_removal_preference_survives_reopen_until_explicit_registration() {
    let (directory, mut library, _) = setup();
    let source = library
        .register_source("Copies", "directory", "android-managed-audio-v1")
        .unwrap();
    assert!(
        !library
            .was_source_removed("directory", "android-managed-audio-v1")
            .unwrap()
    );
    library
        .db
        .execute_batch(
            "CREATE TRIGGER block_remove BEFORE DELETE ON sources
        BEGIN SELECT RAISE(ABORT, 'test rollback'); END;",
        )
        .unwrap();
    assert!(library.remove_source(&source.id).is_err());
    assert!(
        !library
            .was_source_removed("directory", "android-managed-audio-v1")
            .unwrap()
    );
    library
        .db
        .execute_batch("DROP TRIGGER block_remove;")
        .unwrap();
    assert_eq!(library.remove_source(&source.id).unwrap(), 0);
    drop(library);
    let mut library = Library::open(directory.path().join("local_library.db")).unwrap();
    assert!(
        library
            .was_source_removed("directory", "android-managed-audio-v1")
            .unwrap()
    );
    assert!(
        !library
            .was_source_removed("directory", "another-directory")
            .unwrap()
    );
    let replacement = library
        .register_source("Copies", "directory", "android-managed-audio-v1")
        .unwrap();
    assert_ne!(source.id, replacement.id);
    assert!(
        !library
            .was_source_removed("directory", "android-managed-audio-v1")
            .unwrap()
    );
}

#[test]
fn maintenance_source_removal_is_atomic_and_never_deletes_originals() {
    let (directory, mut library, source) = setup();
    let original = directory.path().join("keep.flac");
    std::fs::write(&original, b"original audio").unwrap();
    let generation = library.start_scan(&source).unwrap();
    library
        .commit_batch(&source, generation, 0, vec![obs("keep.flac")], true)
        .unwrap();
    let asset = library.page(&source, None, 1).unwrap().remove(0);
    library
        .set_favorite(&asset.track_id, &asset.id, true)
        .unwrap();
    let playlist = library
        .create_playlist_with_track("Saved", &asset.track_id, &asset.id)
        .unwrap();
    library
        .db
        .execute_batch(
            "CREATE TRIGGER block_remove BEFORE DELETE ON sources
        BEGIN SELECT RAISE(ABORT, 'test rollback'); END;",
        )
        .unwrap();
    assert!(library.remove_source(&source).is_err());
    assert_eq!(library.page(&source, None, 10).unwrap().len(), 1);
    assert_eq!(library.favorite_count().unwrap(), 1);
    assert_eq!(library.playlist_page(&playlist.id, 0, 10).unwrap().len(), 1);
    library
        .db
        .execute_batch("DROP TRIGGER block_remove;")
        .unwrap();
    assert_eq!(library.remove_source(&source).unwrap(), 1);
    assert_eq!(library.favorite_count().unwrap(), 0);
    assert!(
        library
            .playlist_page(&playlist.id, 0, 10)
            .unwrap()
            .is_empty()
    );
    assert!(library.asset(&asset.id).is_err());
    assert_eq!(std::fs::read(&original).unwrap(), b"original audio");
    assert!(library.remove_source(&source).is_err());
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

#[test]
fn v1_migration_preserves_assets_and_does_not_invent_platform_grants() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("local_library.db");
    let db = Connection::open(&path).unwrap();
    db.execute_batch(include_str!("schema.sql")).unwrap();
    db.pragma_update(None, "application_id", APPLICATION_ID)
        .unwrap();
    db.pragma_update(None, "user_version", 1).unwrap();
    db.execute("INSERT INTO sources(id) VALUES('legacy')", [])
        .unwrap();
    db.execute(
        "INSERT INTO assets VALUES('a','legacy','content://opaque',42,NULL,1,1)",
        [],
    )
    .unwrap();
    db.execute(
        "INSERT INTO tracks(id,asset_id,metadata_revision) VALUES('t','a',7)",
        [],
    )
    .unwrap();
    drop(db);
    let library = Library::open(&path).unwrap();
    let source = library.source("legacy").unwrap();
    assert_eq!(source.kind, "manualBatch");
    assert_eq!(source.grant_ref, None);
    assert_eq!(source.availability, "available");
    let rows = library.page("legacy", None, 1).unwrap();
    assert_eq!(rows[0].id, "a");
    assert_eq!(rows[0].track_id, "t");
    assert_eq!(rows[0].metadata_revision, 7);
    assert_eq!(
        library
            .db
            .pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
            .unwrap(),
        14
    );
    drop(library);
    assert_eq!(
        Library::open(path).unwrap().source("legacy").unwrap(),
        source
    );
}

#[test]
fn registration_is_idempotent_and_permission_loss_invalidates_inflight_scan() {
    let (dir, mut lib, _) = setup();
    let source = lib
        .register_source("Music", "documentTree", "grant:opaque%2F1")
        .unwrap();
    assert_eq!(source.availability, "permissionRequired");
    assert_eq!(
        lib.register_source(
            "Ignored duplicate label",
            "documentTree",
            "grant:opaque%2F1"
        )
        .unwrap(),
        source
    );
    assert!(matches!(
        lib.start_scan(&source.id),
        Err(Error::SourceUnavailable)
    ));
    let ready = lib
        .set_source_availability(&source.id, 0, "available")
        .unwrap();
    assert_eq!(ready.generation, "1");
    assert_eq!(
        lib.set_source_availability(&source.id, 1, "available")
            .unwrap(),
        ready
    );
    let generation = lib.start_scan(&source.id).unwrap();
    lib.commit_batch(&source.id, generation, 0, vec![obs("one")], false)
        .unwrap();
    let asset = lib.page(&source.id, None, 1).unwrap().remove(0);
    lib.pause(&source.id, generation).unwrap();
    let lost = lib
        .set_source_availability(&source.id, generation, "permissionRequired")
        .unwrap();
    assert_eq!(lib.progress(&source.id).unwrap().state, "cancelled");
    assert!(matches!(
        lib.commit_batch(&source.id, generation, 1, vec![], true),
        Err(Error::Policy(ImportError::StaleGeneration))
    ));
    assert!(matches!(
        lib.set_source_availability(&source.id, generation, "available"),
        Err(Error::Policy(ImportError::StaleGeneration))
    ));
    assert_eq!(lib.page(&source.id, None, 1).unwrap()[0], asset);
    drop(lib);
    let mut lib = Library::open(dir.path().join("local_library.db")).unwrap();
    assert_eq!(lib.source(&source.id).unwrap(), lost);
    let ready = lib
        .set_source_availability(&source.id, lost.generation.parse().unwrap(), "available")
        .unwrap();
    assert!(
        lib.resume(&source.id, ready.generation.parse().unwrap())
            .is_err()
    );
    let generation = lib.start_scan(&source.id).unwrap();
    lib.commit_batch(&source.id, generation, 0, vec![obs("one")], true)
        .unwrap();
    assert_eq!(lib.page(&source.id, None, 1).unwrap()[0].id, asset.id);
}

#[test]
fn source_validation_pagination_and_offline_preserve_assets() {
    let (_dir, mut lib, _) = setup();
    for (label, kind, reference) in [
        ("", "directory", "ref"),
        ("Music", "webdav", "ref"),
        ("Music", "directory", ""),
        ("Music", "directory", "x\0y"),
    ] {
        assert!(matches!(
            lib.register_source(label, kind, reference),
            Err(Error::InvalidInput)
        ));
    }
    let a = lib.register_source("A", "directory", "Ref").unwrap();
    let b = lib.register_source("B", "directory", "ref").unwrap();
    let c = lib.register_source("C", "managedFiles", "Ref").unwrap();
    assert_ne!(a.id, b.id);
    assert_ne!(a.id, c.id);
    let page = lib.source_page(None, 2).unwrap();
    assert_eq!(page.len(), 2);
    assert_eq!(lib.source_page(Some(&page[1].id), 2).unwrap().len(), 2);
    assert!(lib.source_page(None, 257).is_err());
    let ready = lib.set_source_availability(&a.id, 0, "available").unwrap();
    let g = lib.start_scan(&a.id).unwrap();
    lib.commit_batch(&a.id, g, 0, vec![obs("a")], true).unwrap();
    lib.set_source_availability(&a.id, g, "offline").unwrap();
    assert!(lib.page(&a.id, None, 1).unwrap()[0].available);
    assert!(matches!(
        lib.start_scan(&a.id),
        Err(Error::SourceUnavailable)
    ));
    assert!(
        lib.set_source_availability(&a.id, ready.generation.parse().unwrap(), "available")
            .is_err()
    );
}

#[test]
fn availability_failure_rolls_back_status_generation_and_cancellation() {
    let (_dir, mut lib, source) = setup();
    let g = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, g, 0, vec![obs("a")], false)
        .unwrap();
    lib.db.execute_batch("CREATE TRIGGER stop_delete BEFORE DELETE ON batches BEGIN SELECT RAISE(ABORT,'failure'); END;").unwrap();
    assert!(lib.set_source_availability(&source, g, "offline").is_err());
    assert_eq!(lib.source(&source).unwrap().availability, "available");
    assert_eq!(lib.progress(&source).unwrap().generation, g);
    assert_eq!(lib.progress(&source).unwrap().state, "running");
    lib.db.execute_batch("DROP TRIGGER stop_delete").unwrap();
    lib.commit_batch(&source, g, 1, vec![], true).unwrap();
}

#[test]
fn failed_v2_migration_rolls_back_all_alterations_and_version() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("local_library.db");
    let db = Connection::open(&path).unwrap();
    db.execute_batch(include_str!("schema.sql")).unwrap();
    db.pragma_update(None, "application_id", APPLICATION_ID)
        .unwrap();
    db.pragma_update(None, "user_version", 1).unwrap();
    db.execute("INSERT INTO sources(id) VALUES('keep')", [])
        .unwrap();
    // Simulate an incompatible partial external alteration: first ALTER in the
    // migration succeeds, second fails; neither version nor first ALTER survives.
    db.execute_batch("ALTER TABLE sources ADD COLUMN kind TEXT")
        .unwrap();
    drop(db);
    assert!(Library::open(&path).is_err());
    let db = Connection::open(&path).unwrap();
    assert_eq!(
        db.pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
            .unwrap(),
        1
    );
    assert!(db.prepare("SELECT label FROM sources").is_err());
    let id: String = db
        .query_row("SELECT id FROM sources", [], |r| r.get(0))
        .unwrap();
    assert_eq!(id, "keep");
}
fn parsed_metadata(title: &str) -> serde_json::Value {
    serde_json::json!({"status":"parsed","title":title,"artists":["Artist"],
        "album":"Album","durationMs":1000,"sampleRate":8000,"channels":1,"bitDepth":16})
}

#[test]
fn metadata_is_durable_bounded_idempotent_and_stale_after_refresh() {
    let (dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, generation, 0, vec![obs("one"), obs("two")], true)
        .unwrap();
    let initial = lib.metadata_page(&source, None, 1).unwrap().remove(0);
    assert!(initial.stale && initial.metadata.is_none());
    assert!(
        lib.store_metadata(&initial.asset, generation, &parsed_metadata("Title"))
            .unwrap()
    );
    let stored = lib.metadata_page(&source, None, 1).unwrap().remove(0);
    assert!(!stored.stale);
    assert_eq!(stored.asset.metadata_revision, 1);
    assert!(
        lib.store_metadata(&stored.asset, generation, &parsed_metadata("Title"))
            .unwrap()
    );
    assert!(
        !lib.store_metadata(&initial.asset, generation, &parsed_metadata("Older"))
            .unwrap()
    );
    assert_eq!(lib.asset(&stored.asset.id).unwrap().metadata_revision, 1);
    assert_eq!(
        lib.metadata_page(&source, Some(&stored.asset.id), 1)
            .unwrap()
            .len(),
        1
    );
    assert!(lib.metadata_page(&source, None, 257).is_err());
    drop(lib);
    let mut lib = Library::open(dir.path().join("local_library.db")).unwrap();
    assert_eq!(
        lib.metadata_page(&source, None, 1).unwrap()[0].metadata,
        Some(parsed_metadata("Title"))
    );
    let next = lib.start_scan(&source).unwrap();
    let mut changed = stored.asset.observed.clone();
    changed.size += 1;
    lib.commit_batch(&source, next, 0, vec![changed], true)
        .unwrap();
    assert!(
        !lib.store_metadata(&stored.asset, generation, &parsed_metadata("Late"))
            .unwrap()
    );
    let entry = lib.metadata_page(&source, None, 1).unwrap().remove(0);
    assert!(entry.stale);
    assert_eq!(entry.metadata.unwrap()["title"], "Title");
    assert!(
        lib.store_metadata(&entry.asset, next, &parsed_metadata("New"))
            .unwrap()
    );
    assert_eq!(lib.asset(&entry.asset.id).unwrap().metadata_revision, 2);
}

#[test]
fn metadata_payload_revision_and_stale_flag_roll_back_together() {
    let (_dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, generation, 0, vec![obs("one")], true)
        .unwrap();
    let asset = lib.page(&source, None, 1).unwrap().remove(0);
    lib.db
        .execute_batch(
            "CREATE TRIGGER fail_metadata BEFORE UPDATE OF metadata_stale ON tracks
        BEGIN SELECT RAISE(ABORT,'fixture'); END;",
        )
        .unwrap();
    assert!(
        lib.store_metadata(&asset, generation, &parsed_metadata("Title"))
            .is_err()
    );
    let entry = lib.metadata_page(&source, None, 1).unwrap().remove(0);
    assert!(entry.metadata.is_none() && entry.stale);
    assert_eq!(entry.asset.metadata_revision, 0);
    lib.db.execute_batch("DROP TRIGGER fail_metadata;").unwrap();
    let mut invalid = parsed_metadata("Title");
    invalid["status"] = serde_json::json!("unavailable");
    assert!(lib.store_metadata(&asset, generation, &invalid).is_err());
    lib.set_source_availability(&source, generation, "offline")
        .unwrap();
    assert!(
        !lib.store_metadata(&asset, generation, &parsed_metadata("Title"))
            .unwrap()
    );
    assert!(
        lib.metadata_page(&source, None, 1).unwrap()[0]
            .metadata
            .is_none()
    );
}

#[test]
fn metadata_never_accepts_unknown_mtime_or_a_missing_asset() {
    let (_dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    let mut observed = obs("one");
    observed.modified_ms = None;
    lib.commit_batch(&source, generation, 0, vec![observed], true)
        .unwrap();
    let asset = lib.page(&source, None, 1).unwrap().remove(0);
    assert!(
        !lib.store_metadata(&asset, generation, &parsed_metadata("Title"))
            .unwrap()
    );
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, generation, 0, vec![], true)
        .unwrap();
    assert!(
        !lib.store_metadata(&asset, generation, &parsed_metadata("Title"))
            .unwrap()
    );
}

#[test]
fn v2_metadata_migration_and_failure_preserve_existing_database() {
    for conflicting in [false, true] {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("old.db");
        let db = Connection::open(&path).unwrap();
        db.execute_batch(include_str!("schema.sql")).unwrap();
        db.execute_batch(include_str!("migration_v2.sql")).unwrap();
        db.pragma_update(None, "application_id", APPLICATION_ID)
            .unwrap();
        db.pragma_update(None, "user_version", 2).unwrap();
        db.execute_batch("INSERT INTO sources(id) VALUES('legacy');
            INSERT INTO assets(id,source_id,locator,size,available,seen_generation) VALUES('a','legacy','song',42,1,1);
            INSERT INTO tracks(id,asset_id,metadata_revision) VALUES('t','a',7);").unwrap();
        if conflicting {
            db.execute_batch("CREATE TABLE track_metadata(untouched INTEGER);")
                .unwrap();
        }
        drop(db);
        if conflicting {
            assert!(Library::open(&path).is_err());
            let db = Connection::open(path).unwrap();
            assert_eq!(
                db.pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
                    .unwrap(),
                2
            );
            assert_eq!(
                db.query_row::<i64, _, _>("SELECT metadata_revision FROM tracks", [], |r| r.get(0))
                    .unwrap(),
                7
            );
        } else {
            let lib = Library::open(path).unwrap();
            let entry = lib.metadata_page("legacy", None, 1).unwrap().remove(0);
            assert_eq!(entry.asset.track_id, "t");
            assert_eq!(entry.asset.metadata_revision, 7);
            assert!(entry.metadata.is_none());
            assert_eq!(
                lib.db
                    .pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
                    .unwrap(),
                14
            );
        }
    }
}

#[test]
fn search_matches_indexed_metadata_and_locator_with_keyset() {
    let (_dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(
        &source,
        generation,
        0,
        vec![
            obs("Music/Alpha.flac"),
            obs("Music/Beta.flac"),
            obs("Other/Untouched.flac"),
        ],
        true,
    )
    .unwrap();
    let assets = lib.page(&source, None, 10).unwrap();
    for asset in &assets {
        let title = match asset.observed.locator.as_str() {
            "Music/Alpha.flac" => "Song One",
            "Music/Beta.flac" => "Song Two",
            _ => "Night Flight",
        };
        let mut payload = parsed_metadata(title);
        payload["artists"] = if title == "Night Flight" {
            serde_json::json!(["Another Singer"])
        } else {
            serde_json::json!(["The Singer"])
        };
        lib.store_metadata(asset, generation, &payload).unwrap();
    }

    let first = lib.search(&source, "song", None, 1).unwrap();
    assert_eq!(first.len(), 1);
    let second = lib
        .search(&source, "song", Some(&first[0].asset.id), 1)
        .unwrap();
    assert_eq!(second.len(), 1);
    assert_ne!(first[0].asset.id, second[0].asset.id);
    assert_eq!(
        first[0].metadata.as_ref().unwrap()["artists"],
        serde_json::json!(["The Singer"])
    );
    assert_eq!(
        lib.search(&source, "the singer", None, 10).unwrap().len(),
        2
    );
    assert_eq!(lib.search(&source, "album", None, 10).unwrap().len(), 3);

    let by_path = lib.search(&source, "untouched", None, 10).unwrap();
    assert_eq!(by_path.len(), 1);
    assert!(by_path[0].metadata.is_some());
    assert!(lib.search(&source, "missing", None, 10).unwrap().is_empty());
    assert!(lib.search(&source, "", None, 10).is_err());
    assert!(lib.search(&source, "song", None, 257).is_err());
}

#[test]
fn metadata_rejects_old_generation_even_when_file_observation_is_unchanged() {
    let (dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, generation, 0, vec![obs("one")], true)
        .unwrap();
    let snapshot = lib.page(&source, None, 1).unwrap().remove(0);
    let mut other = Library::open(dir.path().join("local_library.db")).unwrap();
    other.start_scan(&source).unwrap();
    assert_eq!(lib.asset(&snapshot.id).unwrap(), snapshot);
    assert!(
        !lib.store_metadata(&snapshot, generation, &parsed_metadata("Late"))
            .unwrap()
    );
    assert!(
        lib.metadata_page(&source, None, 1).unwrap()[0]
            .metadata
            .is_none()
    );
}

#[test]
fn artist_categories_use_exact_membership_and_bounded_keysets() {
    let (_dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(
        &source,
        generation,
        0,
        vec![obs("one.flac"), obs("two.flac"), obs("three.flac")],
        true,
    )
    .unwrap();
    let assets = lib.page(&source, None, 10).unwrap();
    for (i, asset) in assets.iter().enumerate() {
        let mut payload = parsed_metadata("Title");
        payload["artists"] = match i {
            0 => serde_json::json!(["Ann", "Ann", "Bob"]),
            1 => serde_json::json!(["Ann", "Anna"]),
            _ => serde_json::json!([]),
        };
        lib.store_metadata(asset, generation, &payload).unwrap();
    }
    let first = lib.artists_page(&source, None, 1).unwrap();
    assert_eq!(
        first,
        vec![ArtistSummary {
            name: "Ann".into(),
            track_count: 2
        }]
    );
    let rest = lib.artists_page(&source, Some(&first[0].name), 10).unwrap();
    assert_eq!(
        rest.iter().map(|a| a.name.as_str()).collect::<Vec<_>>(),
        ["Anna", "Bob"]
    );
    assert!(rest.iter().all(|a| a.track_count == 1));
    let tracks = lib.artist_tracks(&source, "Ann", None, 1).unwrap();
    let next = lib
        .artist_tracks(&source, "Ann", Some(&tracks[0].asset.id), 1)
        .unwrap();
    assert_eq!(next.len(), 1);
    assert_ne!(tracks[0].asset.id, next[0].asset.id);
    assert_eq!(
        lib.artist_tracks(&source, "Anna", None, 10).unwrap().len(),
        1
    );
    assert!(
        lib.artist_tracks(&source, "ann", None, 10)
            .unwrap()
            .is_empty()
    );
    assert!(
        lib.artist_tracks(&source, "%", None, 10)
            .unwrap()
            .is_empty()
    );
    assert!(
        lib.artists_page("other-source", None, 10)
            .unwrap()
            .is_empty()
    );
    assert!(
        lib.artist_tracks("other-source", "Ann", None, 10)
            .unwrap()
            .is_empty()
    );
    assert!(lib.artists_page(&source, None, 0).is_err());
    assert!(lib.artists_page(&source, None, 257).is_err());
    assert!(lib.artist_tracks(&source, "", None, 10).is_err());
    assert!(lib.artist_tracks(&source, "Ann", None, 257).is_err());

    // A metadata edit changes both category counts and exact membership.
    let current = lib.page(&source, None, 10).unwrap();
    let mut payload = parsed_metadata("Edited");
    payload["artists"] = serde_json::json!(["王菲"]);
    lib.store_metadata(&current[0], generation, &payload)
        .unwrap();
    assert_eq!(
        lib.artist_tracks(&source, "Ann", None, 10).unwrap().len(),
        1
    );
    assert_eq!(
        lib.artist_tracks(&source, "王菲", None, 10).unwrap().len(),
        1
    );
    // Missing files remain browsable; classification must not destroy references.
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, generation, 0, vec![], true)
        .unwrap();
    let offline = lib.artist_tracks(&source, "王菲", None, 10).unwrap();
    assert!(!offline[0].asset.available);
    assert_eq!(lib.artists_page(&source, None, 10).unwrap().len(), 3);
}

#[test]
fn artist_index_migration_backfills_and_rolls_back_on_failure() {
    for conflict in [false, true] {
        let (dir, mut lib, source) = setup();
        let generation = lib.start_scan(&source).unwrap();
        lib.commit_batch(&source, generation, 0, vec![obs("one.flac")], true)
            .unwrap();
        let asset = lib.page(&source, None, 1).unwrap().remove(0);
        let mut payload = parsed_metadata("Saved");
        payload["artists"] = serde_json::json!(["Same", "Same", "Other"]);
        lib.store_metadata(&asset, generation, &payload).unwrap();
        lib.set_favorite(&asset.track_id, &asset.id, true).unwrap();
        lib.db.execute_batch("DROP INDEX playlists_library_order; ALTER TABLE playlists DROP COLUMN library_position; DROP VIEW favorite_assets; DROP VIEW visible_assets; DROP VIEW original_members; DROP TABLE original_assets; DROP TABLE directory_roots; DROP TABLE asset_directories; DROP TABLE album_memberships; DROP TABLE artist_memberships; PRAGMA user_version=6;").unwrap();
        if conflict {
            lib.db
                .execute_batch("CREATE INDEX artist_memberships_asset ON assets(id);")
                .unwrap();
        }
        drop(lib);
        let path = dir.path().join("local_library.db");
        if conflict {
            assert!(Library::open(&path).is_err());
            let db = Connection::open(&path).unwrap();
            assert_eq!(
                db.pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
                    .unwrap(),
                6
            );
            assert_eq!(db.query_row("SELECT count(*) FROM sqlite_master WHERE type='table' AND name='artist_memberships'", [], |r| r.get::<_, i64>(0)).unwrap(), 0);
            db.execute_batch("DROP INDEX artist_memberships_asset;")
                .unwrap();
        }
        let lib = Library::open(&path).unwrap();
        let artists = lib.artists_page(&source, None, 10).unwrap();
        assert_eq!(artists.len(), 2);
        assert!(artists.iter().all(|a| a.track_count == 1));
        let tracks = lib.artist_tracks(&source, "Same", None, 10).unwrap();
        assert_eq!(tracks[0].asset.id, asset.id);
        assert!(tracks[0].favorite);
        assert_eq!(
            lib.db
                .pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
                .unwrap(),
            14
        );
        drop(lib);
        assert_eq!(
            Library::open(&path)
                .unwrap()
                .artists_page(&source, None, 10)
                .unwrap(),
            artists
        );
    }
}

#[test]
fn artist_index_and_metadata_change_atomically() {
    let (_dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, generation, 0, vec![obs("one.flac")], true)
        .unwrap();
    let asset = lib.page(&source, None, 1).unwrap().remove(0);
    lib.store_metadata(&asset, generation, &parsed_metadata("Old"))
        .unwrap();
    let current = lib.page(&source, None, 1).unwrap().remove(0);
    lib.db
        .execute_batch(
            "CREATE TRIGGER reject_artist BEFORE INSERT ON artist_memberships
        BEGIN SELECT RAISE(ABORT,'index failure'); END;",
        )
        .unwrap();
    let mut changed = parsed_metadata("New");
    changed["artists"] = serde_json::json!(["New Artist"]);
    assert!(lib.store_metadata(&current, generation, &changed).is_err());
    assert_eq!(lib.page(&source, None, 1).unwrap()[0], current);
    assert_eq!(
        lib.artist_tracks(&source, "Artist", None, 10).unwrap()[0]
            .metadata
            .as_ref()
            .unwrap()["title"],
        "Old"
    );
    assert!(
        lib.artist_tracks(&source, "New Artist", None, 10)
            .unwrap()
            .is_empty()
    );
    lib.db.execute_batch("DROP TRIGGER reject_artist;").unwrap();
    lib.store_metadata(&current, generation, &changed).unwrap();
    assert!(
        lib.artist_tracks(&source, "Artist", None, 10)
            .unwrap()
            .is_empty()
    );
    assert_eq!(
        lib.artist_tracks(&source, "New Artist", None, 10)
            .unwrap()
            .len(),
        1
    );
    lib.db
        .execute("DELETE FROM tracks WHERE asset_id=?1", [&asset.id])
        .unwrap();
    lib.db
        .execute("DELETE FROM assets WHERE id=?1", [&asset.id])
        .unwrap();
    assert!(lib.artists_page(&source, None, 10).unwrap().is_empty());
}

#[test]
fn album_context_is_optional_validated_and_durable() {
    let (dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, generation, 0, vec![obs("album")], true)
        .unwrap();
    let initial = lib.metadata_page(&source, None, 1).unwrap().remove(0);
    let mut payload = parsed_metadata("Song");
    assert!(
        lib.store_metadata(&initial.asset, generation, &payload)
            .unwrap()
    );
    let before = lib.metadata_page(&source, None, 1).unwrap().remove(0);
    payload["albumArtists"] = serde_json::json!(["Various Artists"]);
    payload["releaseDate"] = serde_json::json!("2026-09-28");
    payload["recordingDate"] = serde_json::json!("1999");
    payload["originalReleaseDate"] = serde_json::json!("2000-01");
    payload["discNumber"] = serde_json::json!(2);
    payload["trackNumber"] = serde_json::json!(7);
    assert!(
        lib.store_metadata(&before.asset, generation, &payload)
            .unwrap()
    );
    let stored = lib.metadata_page(&source, None, 1).unwrap().remove(0);
    assert_eq!(stored.asset.track_id, before.asset.track_id);
    assert_eq!(
        stored.asset.metadata_revision,
        before.asset.metadata_revision + 1
    );
    assert!(
        lib.store_metadata(&stored.asset, generation, &payload)
            .unwrap()
    );
    for (key, value) in [
        ("albumArtists", serde_json::json!([" "])),
        ("albumArtists", serde_json::json!(["x".repeat(4097)])),
        ("albumArtists", serde_json::json!(vec!["a"; 33])),
        ("releaseDate", serde_json::json!(" ")),
        ("recordingDate", serde_json::json!("x".repeat(4097))),
        ("originalReleaseDate", serde_json::json!(2026)),
        ("discNumber", serde_json::json!(0)),
        ("trackNumber", serde_json::json!(-1)),
        ("trackNumber", serde_json::json!(4294967296u64)),
    ] {
        let mut invalid = payload.clone();
        invalid[key] = value;
        assert!(
            lib.store_metadata(&stored.asset, generation, &invalid)
                .is_err()
        );
    }
    drop(lib);
    let reopened = Library::open(dir.path().join("local_library.db")).unwrap();
    let after = reopened.metadata_page(&source, None, 1).unwrap().remove(0);
    assert_eq!(after.metadata, Some(payload));
    assert_eq!(after.asset, stored.asset);
    assert_eq!(
        reopened.artists_page(&source, None, 10).unwrap()[0].name,
        "Artist"
    );
}

#[test]
fn all_metadata_search_is_bounded_cross_source_and_retains_offline_identity() {
    let (dir, mut lib, first_source) = setup();
    let second_source = lib.create_source().unwrap();
    let mut expected = vec![];
    for source in [&first_source, &second_source] {
        let generation = lib.start_scan(source).unwrap();
        lib.commit_batch(
            source,
            generation,
            0,
            vec![obs("same.flac"), obs("100%_literal.flac")],
            true,
        )
        .unwrap();
        let assets = lib.page(source, None, 10).unwrap();
        for asset in assets {
            lib.store_metadata(&asset, generation, &parsed_metadata("Shared song"))
                .unwrap();
            expected.push(asset.id);
        }
        if source == &second_source {
            lib.set_source_availability(source, generation, "offline")
                .unwrap();
        }
    }
    expected.sort();
    let all = lib.all_metadata_page(None, None, 10).unwrap();
    assert_eq!(
        all.iter()
            .map(|entry| entry.asset.id.clone())
            .collect::<Vec<_>>(),
        expected
    );
    assert_eq!(
        all.iter()
            .filter(|entry| entry.asset.source_id == second_source)
            .count(),
        2
    );
    assert_ne!(all[0].asset.track_id, all[1].asset.track_id);
    lib.set_favorite(&all[0].asset.track_id, &all[0].asset.id, true)
        .unwrap();
    let first = lib.all_metadata_page(Some("SHARED"), None, 1).unwrap();
    assert_eq!(first.len(), 1);
    assert!(first[0].favorite);
    let mut paged = vec![first[0].asset.id.clone()];
    while let Some(next) = lib
        .all_metadata_page(Some("shared"), paged.last().map(String::as_str), 1)
        .unwrap()
        .pop()
    {
        paged.push(next.asset.id);
    }
    assert_eq!(paged, expected);
    assert_eq!(
        lib.all_metadata_page(Some("%_"), None, 10).unwrap().len(),
        2
    );
    assert!(
        lib.all_metadata_page(Some("not found"), None, 10)
            .unwrap()
            .is_empty()
    );
    assert!(lib.all_metadata_page(Some(""), None, 10).is_err());
    assert!(lib.all_metadata_page(None, None, 0).is_err());
    assert!(lib.all_metadata_page(None, None, 257).is_err());
    drop(lib);
    let reopened = Library::open(dir.path().join("local_library.db")).unwrap();
    assert_eq!(
        reopened
            .all_metadata_page(Some("shared"), None, 10)
            .unwrap()
            .len(),
        4
    );
}

#[test]
fn track_details_retain_offline_asset_and_exact_album_membership() {
    let (_dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    lib.commit_batch(&source, generation, 0, vec![obs("one.flac")], true)
        .unwrap();
    let asset = lib.page(&source, None, 1).unwrap().remove(0);
    let mut metadata = parsed_metadata("Title");
    metadata["fileName"] = serde_json::json!("one.flac");
    metadata["format"] = serde_json::json!("FLAC");
    metadata["codec"] = serde_json::json!("FLAC");
    metadata["quality"] = serde_json::json!("SQ");
    assert!(lib.store_metadata(&asset, generation, &metadata).unwrap());
    let details = lib.track_details(&asset.id).unwrap();
    assert_eq!(details["asset"]["trackId"], asset.track_id);
    assert_eq!(details["metadata"]["fileName"], "one.flac");
    assert_eq!(details["albumGroup"]["trackCount"], 1);
    assert_eq!(details["albumGroup"]["displayAlbum"], "Album");
    lib.set_source_availability(&source, generation, "offline")
        .unwrap();
    assert_eq!(lib.track_details(&asset.id).unwrap()["metadata"], metadata);
    assert!(lib.track_details("missing").is_err());
    metadata["quality"] = serde_json::json!("invented-tier");
    assert!(lib.store_metadata(&asset, generation, &metadata).is_err());
}

#[test]
fn compact_alphabetic_index_covers_later_pages_and_exact_scopes() {
    let (_dir, mut lib, source) = setup();
    let generation = lib.start_scan(&source).unwrap();
    let files: Vec<_> = (0..125).map(|i| obs(&format!("{i}.flac"))).collect();
    lib.commit_batch(&source, generation, 0, files, true)
        .unwrap();
    let assets = lib.page(&source, None, 256).unwrap();
    for (i, asset) in assets.iter().enumerate() {
        let title = if i == 0 {
            "张三".into()
        } else {
            format!("Alpha {i:03}")
        };
        lib.store_metadata(asset, generation, &parsed_metadata(&title))
            .unwrap();
    }
    let index = lib
        .browse_index(&serde_json::json!({"source":source}))
        .unwrap();
    assert_eq!(index["entries"].as_array().unwrap().len(), 125);
    assert_eq!(index["sections"]["Z"], 124);
    let last = index["entries"][124]["assetId"]
        .as_str()
        .unwrap()
        .to_owned();
    let rows = lib.metadata_by_ids(std::slice::from_ref(&last)).unwrap();
    assert_eq!(rows[0].metadata.as_ref().unwrap()["title"], "张三");
    assert!(lib.metadata_by_ids(&vec![last; 65]).is_err());
    assert_eq!(
        lib.browse_index(&serde_json::json!({"source":source,"query":"张三"}))
            .unwrap()["entries"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
    assert!(
        lib.browse_index(&serde_json::json!({"source":source,"artist":"missing"}))
            .unwrap()["entries"]
            .as_array()
            .unwrap()
            .is_empty()
    );
    lib.set_source_availability(&source, generation, "offline")
        .unwrap();
    assert_eq!(
        lib.browse_index(&serde_json::json!({"source":source}))
            .unwrap()["entries"]
            .as_array()
            .unwrap()
            .len(),
        125
    );
}
