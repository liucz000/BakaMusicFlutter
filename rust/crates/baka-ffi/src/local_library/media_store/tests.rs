use super::*;
use crate::local_library::Owner;

fn command(owner: &mut Owner, handle: &str, mut cmd: Value) -> Result<Value, String> {
    cmd["handle"] = json!(handle);
    owner.command(json!({"version":1,"command":cmd}))
}
fn row(id: u64) -> Value {
    json!({"uri":format!("content://media/external_primary/audio/media/{id}"),
        "name":format!("Song{id}.flac"),"size":123,"modifiedMs":1000,
        "title":"Song","artist":"Artist","album":"Album","durationMs":500,
        "volume":"external_primary","relativeDirectory":"Music/Album"})
}
fn batch(
    owner: &mut Owner,
    handle: &str,
    start: &Value,
    entries: Vec<Value>,
    sequence: &str,
    complete: bool,
) -> Result<Value, String> {
    command(
        owner,
        handle,
        json!({"op":"mediaStoreBatch","source":start["source"]["id"],
        "generation":start["source"]["generation"],"sequence":sequence,"entries":entries,"complete":complete}),
    )
}
#[test]
fn cursor_batches_index_without_opening_songs_and_preserve_identity_and_missing_collections() {
    let db = tempfile::tempdir().unwrap();
    let mut owner = Owner::default();
    let handle = owner
        .command(json!({"version":1,"command":{"op":"open","directory":db.path()}}))
        .unwrap()["handle"]
        .as_str()
        .unwrap()
        .to_owned();
    let start = command(&mut owner, &handle, json!({"op":"mediaStoreStart"})).unwrap();
    let source = start["source"]["id"].as_str().unwrap();
    let entries: Vec<_> = (1..=128).map(row).collect();
    let first = batch(&mut owner, &handle, &start, entries.clone(), "0", false).unwrap();
    assert_eq!(first["imported"], 128);
    assert_eq!(
        batch(&mut owner, &handle, &start, entries, "0", false).unwrap(),
        first
    );
    batch(&mut owner, &handle, &start, vec![row(129)], "1", true).unwrap();
    let library = owner.library(&handle).unwrap();
    let original = library
        .asset_by_locator(source, "content://media/external_primary/audio/media/1")
        .unwrap();
    assert_eq!(library.metadata_page(source, None, 256).unwrap().len(), 129);
    assert_eq!(
        library.track_details(&original.id).unwrap()["metadata"]["durationMs"],
        500
    );
    assert!(library.has_current_metadata(&original.id).unwrap());
    // System metadata is fast to publish; a later richer tag read must survive rescan.
    let mut rich = library.track_details(&original.id).unwrap()["metadata"].clone();
    rich["title"] = json!("Full native tags");
    library
        .store_metadata(
            &original,
            original.observed.modified_ms.unwrap() as u64 + 1,
            &rich,
        )
        .unwrap(); // stale generation has no effect
    let generation = start["source"]["generation"]
        .as_str()
        .unwrap()
        .parse()
        .unwrap();
    library
        .store_metadata(&original, generation, &rich)
        .unwrap();
    let refreshed = library.asset(&original.id).unwrap();
    let omitted = library
        .asset_by_locator(source, "content://media/external_primary/audio/media/129")
        .unwrap();
    library
        .set_favorite(&omitted.track_id, &omitted.id, true)
        .unwrap();
    let playlist = library.create_playlist("Keep omitted media").unwrap();
    library
        .set_playlist_track(&playlist.id, &omitted.track_id, &omitted.id, true)
        .unwrap();
    let next = command(&mut owner, &handle, json!({"op":"mediaStoreStart"})).unwrap();
    batch(&mut owner, &handle, &next, vec![row(1)], "0", true).unwrap();
    let library = owner.library(&handle).unwrap();
    assert_eq!(library.asset(&original.id).unwrap(), refreshed);
    assert_eq!(
        library.track_details(&original.id).unwrap()["metadata"]["title"],
        "Full native tags"
    );
    // A system index omission can mean an unmounted volume, so never prune records.
    let missing = library
        .asset_by_locator(source, "content://media/external_primary/audio/media/129")
        .unwrap();
    assert!(!missing.available);
    assert!(library.is_favorite(&omitted.track_id).unwrap());
    assert_eq!(library.playlist_page(&playlist.id, 0, 10).unwrap().len(), 1);
    assert_eq!(library.page(source, None, 256).unwrap().len(), 129);
    assert!(!valid_uri(
        "content://provider/external_primary/audio/media/1"
    ));
    assert!(!valid_uri("content://media/internal/audio/media/1"));
    assert!(!valid_uri("content://media/external_primary/file/1"));
}

#[test]
fn invalid_batches_and_cancelled_generations_cannot_complete_or_prune() {
    let db = tempfile::tempdir().unwrap();
    let mut owner = Owner::default();
    let handle = owner
        .command(json!({"version":1,"command":{"op":"open","directory":db.path()}}))
        .unwrap()["handle"]
        .as_str()
        .unwrap()
        .to_owned();
    let start = command(&mut owner, &handle, json!({"op":"mediaStoreStart"})).unwrap();
    for mut bad in [row(1), row(2), row(3)] {
        let key = match bad["uri"].as_str().unwrap().rsplit('/').next().unwrap() {
            "1" => "uri",
            "2" => "relativeDirectory",
            _ => "volume",
        };
        bad[key] = json!("../outside");
        assert!(batch(&mut owner, &handle, &start, vec![bad], "0", true).is_err());
    }
    assert!(
        batch(
            &mut owner,
            &handle,
            &start,
            (0..257).map(row).collect(),
            "0",
            true
        )
        .is_err()
    );
    batch(&mut owner, &handle, &start, vec![row(1)], "0", false).unwrap();
    let source = start["source"]["id"].as_str().unwrap();
    owner
        .library(&handle)
        .unwrap()
        .set_source_availability(
            source,
            start["source"]["generation"]
                .as_str()
                .unwrap()
                .parse()
                .unwrap(),
            "permissionRequired",
        )
        .unwrap();
    assert!(batch(&mut owner, &handle, &start, vec![], "1", true).is_err());
    assert_eq!(
        owner
            .library(&handle)
            .unwrap()
            .page(source, None, 10)
            .unwrap()
            .len(),
        1
    );
}

#[test]
fn media_descriptor_binding_compares_second_precision_then_checks_full_stat_snapshot() {
    let db = tempfile::tempdir().unwrap();
    let original = tempfile::NamedTempFile::new().unwrap();
    std::fs::write(original.path(), b"original audio bytes").unwrap();
    let file = std::fs::File::open(original.path()).unwrap();
    let uri = "content://media/external_primary/audio/media/1";
    let observation = documents::observation(&file, uri).unwrap();
    let mut owner = Owner::default();
    let handle = owner
        .command(json!({"version":1,"command":{"op":"open","directory":db.path()}}))
        .unwrap()["handle"]
        .as_str()
        .unwrap()
        .to_owned();
    let start = command(&mut owner, &handle, json!({"op":"mediaStoreStart"})).unwrap();
    let mut entry = row(1);
    entry["size"] = json!(observation.size);
    entry["modifiedMs"] = json!(observation.modified_ms.unwrap() / 1000 * 1000);
    batch(&mut owner, &handle, &start, vec![entry], "0", true).unwrap();
    let asset = owner
        .library(&handle)
        .unwrap()
        .page(start["source"]["id"].as_str().unwrap(), None, 1)
        .unwrap()
        .remove(0);
    owner
        .bind_document_named(&handle, &asset.id, file, Some("original.flac"))
        .unwrap();
    // Reads use the same original descriptor and detect a subsequent source change.
    std::fs::write(original.path(), b"changed").unwrap();
    assert_eq!(
        owner
            .resolve_document(&handle, &asset.id, false, true, false)
            .unwrap_err(),
        "local_library_document_changed"
    );
}

#[test]
fn stale_cursor_snapshot_recovers_from_stable_audio_without_renaming_or_losing_collections() {
    for (name, bytes) in [
        (
            "弥音QQ(128k)@212412592@据说真的有神@木秦.m4a",
            include_bytes!("../../../../baka-proxy/tests/fixtures/alac/tone16.m4a").as_slice(),
        ),
        (
            "忘不了就别忘了 - 水木年华、许飞.mp3",
            include_bytes!("../../../tests/tag_fixtures/tone.mp3").as_slice(),
        ),
    ] {
        for stale_size in [false, true] {
            let db = tempfile::tempdir().unwrap();
            let path = db.path().join(name);
            std::fs::write(&path, bytes).unwrap();
            let file = std::fs::File::open(&path).unwrap();
            let uri = "content://media/external_primary/audio/media/1";
            let observed = documents::observation(&file, uri).unwrap();
            let mut owner = Owner::default();
            let handle = owner
                .command(json!({"version":1,"command":{"op":"open","directory":db.path()}}))
                .unwrap()["handle"]
                .as_str()
                .unwrap()
                .to_owned();
            let start = command(&mut owner, &handle, json!({"op":"mediaStoreStart"})).unwrap();
            let mut entry = row(1);
            entry["name"] = json!(name);
            entry["size"] = json!(observed.size + u64::from(stale_size));
            entry["modifiedMs"] = json!(if stale_size {
                observed.modified_ms.unwrap() / 1000 * 1000
            } else {
                1000
            });
            batch(&mut owner, &handle, &start, vec![entry], "0", true).unwrap();
            let library = owner.library(&handle).unwrap();
            let source = start["source"]["id"].as_str().unwrap();
            let asset = library.asset_by_locator(source, uri).unwrap();
            library
                .set_favorite(&asset.track_id, &asset.id, true)
                .unwrap();
            let playlist = library.create_playlist("Keep originals").unwrap();
            library
                .set_playlist_track(&playlist.id, &asset.track_id, &asset.id, true)
                .unwrap();
            let progress = library.progress(source).unwrap();
            assert!(library.has_current_metadata(&asset.id).unwrap());
            owner
                .bind_document_named(&handle, &asset.id, file, Some(name))
                .unwrap();
            let library = owner.library(&handle).unwrap();
            let refreshed = library.asset(&asset.id).unwrap();
            assert_eq!(refreshed.observed, observed);
            assert_eq!(refreshed.track_id, asset.track_id);
            assert!(library.is_favorite(&asset.track_id).unwrap());
            assert_eq!(
                library.playlist_page(&playlist.id, 0, 10).unwrap()[0]
                    .entry
                    .asset
                    .id,
                asset.id
            );
            assert!(!library.has_current_metadata(&asset.id).unwrap());
            assert_eq!(library.progress(source).unwrap(), progress);
            let resolved = owner
                .resolve_document(&handle, &asset.id, false, false, false)
                .unwrap();
            assert_eq!(resolved["uri"], uri);
            assert_eq!(resolved["metadataPersistence"], "stored");
            assert_eq!(resolved["metadata"]["fileName"], name);
            let persisted = owner.library(&handle).unwrap().asset(&asset.id).unwrap();
            assert_eq!(std::fs::read(&path).unwrap(), bytes);
            // A change after validation still fails; recovery never weakens a binding.
            std::fs::write(&path, b"changed during playback preparation").unwrap();
            assert_eq!(
                owner
                    .resolve_document(&handle, &asset.id, false, false, false)
                    .unwrap_err(),
                "local_library_document_changed"
            );
            owner.documents.remove(&asset.id);
            assert_eq!(
                owner
                    .bind_document_named(
                        &handle,
                        &asset.id,
                        std::fs::File::open(&path).unwrap(),
                        Some(name)
                    )
                    .unwrap_err(),
                "local_library_document_changed"
            );
            assert_eq!(
                owner.library(&handle).unwrap().asset(&asset.id).unwrap(),
                persisted
            );
            assert!(!owner.documents.contains_key(&asset.id));
        }
    }
}

#[test]
fn media_store_reads_real_quality_from_original_and_reuses_old_folder_metadata() {
    let db = tempfile::tempdir().unwrap();
    let file_path = db.path().join("original.wav");
    let data = vec![0u8; 576];
    let mut wav = Vec::new();
    wav.extend(b"RIFF");
    wav.extend((36u32 + data.len() as u32).to_le_bytes());
    wav.extend(b"WAVEfmt ");
    wav.extend(16u32.to_le_bytes());
    wav.extend(1u16.to_le_bytes());
    wav.extend(2u16.to_le_bytes());
    wav.extend(96000u32.to_le_bytes());
    wav.extend(576000u32.to_le_bytes());
    wav.extend(6u16.to_le_bytes());
    wav.extend(24u16.to_le_bytes());
    wav.extend(b"data");
    wav.extend((data.len() as u32).to_le_bytes());
    wav.extend(data);
    std::fs::write(&file_path, wav).unwrap();
    let file = std::fs::File::open(&file_path).unwrap();
    let uri = "content://media/external_primary/audio/media/1";
    let observed = documents::observation(&file, uri).unwrap();
    let mut owner = Owner::default();
    let handle = owner
        .command(json!({"version":1,"command":{"op":"open","directory":db.path()}}))
        .unwrap()["handle"]
        .as_str()
        .unwrap()
        .to_owned();
    let start = command(&mut owner, &handle, json!({"op":"mediaStoreStart"})).unwrap();
    let mut entry = row(1);
    entry["size"] = json!(observed.size);
    entry["modifiedMs"] = json!(observed.modified_ms.unwrap() / 1000 * 1000);
    batch(&mut owner, &handle, &start, vec![entry.clone()], "0", true).unwrap();
    let source = start["source"]["id"].as_str().unwrap();
    let asset = owner
        .library(&handle)
        .unwrap()
        .asset_by_locator(source, uri)
        .unwrap();
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .track_details(&asset.id)
            .unwrap()["metadata"]["quality"]
            .is_null()
    );
    owner
        .bind_document_named(&handle, &asset.id, file, Some("original.wav"))
        .unwrap();
    let parsed = command(
        &mut owner,
        &handle,
        json!({"op":"resolveMetadata","assetId":asset.id}),
    )
    .unwrap();
    assert_eq!(parsed["metadataPersistence"], "stored");
    assert_eq!(parsed["metadata"]["sampleRate"], 96000);
    assert_eq!(parsed["metadata"]["bitDepth"], 24);
    assert_eq!(parsed["metadata"]["quality"], "HR");
    let library = owner.library(&handle).unwrap();
    let old = library
        .register_source("Old folder", "documentTree", "old-grant")
        .unwrap();
    library
        .set_source_availability(&old.id, 0, "available")
        .unwrap();
    let generation = library.start_scan(&old.id).unwrap();
    let old_uri = "content://documents/old-song";
    library
        .commit_batch(
            &old.id,
            generation,
            0,
            vec![Observation {
                locator: old_uri.into(),
                size: observed.size,
                modified_ms: observed.modified_ms,
            }],
            true,
        )
        .unwrap();
    let old_asset = library.page(&old.id, None, 1).unwrap().remove(0);
    library
        .store_metadata(&old_asset, generation, &parsed["metadata"])
        .unwrap();
    library
        .set_favorite(&old_asset.track_id, &old_asset.id, true)
        .unwrap();
    // Correspondence also repairs duplicates already created by a prior scan.
    command(&mut owner,&handle,json!({"op":"mediaStoreOriginals","source":source,
      "generation":start["source"]["generation"],"entries":[{"assetId":old_asset.id,"locator":old_uri,
      "mediaUri":uri,"size":observed.size,"modifiedMs":observed.modified_ms.unwrap()/1000*1000}]})).unwrap();
    assert_eq!(
        owner
            .library(&handle)
            .unwrap()
            .all_metadata_page(None, None, 10)
            .unwrap()
            .len(),
        1
    );
    let next = command(&mut owner, &handle, json!({"op":"mediaStoreStart"})).unwrap();
    batch(&mut owner, &handle, &next, vec![entry], "0", true).unwrap();
    assert_eq!(
        owner
            .library(&handle)
            .unwrap()
            .track_details(&asset.id)
            .unwrap()["metadata"]["quality"],
        "HR"
    );
    assert!(
        command(
            &mut owner,
            &handle,
            json!({"op":"mediaStoreOriginals","source":source,
      "generation":start["source"]["generation"],"entries":[]})
        )
        .is_err()
    );
}
