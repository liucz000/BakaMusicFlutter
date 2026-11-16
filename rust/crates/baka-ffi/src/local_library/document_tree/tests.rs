use super::*;
use std::path::PathBuf;
const TREE: &str = "content://provider/tree/opaque%2Froot";
const PARENT: &str = "content://provider/tree/opaque%2Froot/document/not-a-path";
const ONE: &str = "content://provider/tree/opaque%2Froot/document/music%2Fone";
const TWO: &str = "content://provider/tree/opaque%2Froot/document/music%2Ftwo";
fn setup() -> (tempfile::TempDir, tempfile::TempDir, Owner, String, PathBuf) {
    let db = tempfile::tempdir().unwrap();
    let media = tempfile::tempdir().unwrap();
    let path = media.path().join("original.wav");
    let mut bytes = Vec::new();
    bytes.extend(b"RIFF");
    bytes.extend(32036u32.to_le_bytes());
    bytes.extend(b"WAVEfmt ");
    bytes.extend(16u32.to_le_bytes());
    bytes.extend(1u16.to_le_bytes());
    bytes.extend(1u16.to_le_bytes());
    bytes.extend(16000u32.to_le_bytes());
    bytes.extend(32000u32.to_le_bytes());
    bytes.extend(2u16.to_le_bytes());
    bytes.extend(16u16.to_le_bytes());
    bytes.extend(b"data");
    bytes.extend(32000u32.to_le_bytes());
    bytes.resize(bytes.len() + 32000, 0);
    std::fs::write(&path, bytes).unwrap();
    use lofty::{
        config::WriteOptions,
        prelude::TagExt,
        tag::{ItemKey, Tag, TagType},
    };
    let mut tag = Tag::new(TagType::RiffInfo);
    tag.insert_text(ItemKey::AlbumTitle, "Original Album".into());
    tag.insert_text(ItemKey::TrackArtist, "Artist".into());
    tag.save_to_path(&path, WriteOptions::default()).unwrap();
    let mut owner = Owner::default();
    let handle = owner
        .command(json!({"version":1,"command":{"op":"open","directory":db.path()}}))
        .unwrap()["handle"]
        .as_str()
        .unwrap()
        .to_owned();
    (db, media, owner, handle, path)
}
fn start(owner: &mut Owner, handle: &str) -> (String, String) {
    let start = owner.command(json!({"version":1,"command":{"op":"documentTreeStart","handle":handle,"uri":TREE,"label":"Music"}})).unwrap();
    (
        start["source"]["id"].as_str().unwrap().into(),
        start["generation"].as_str().unwrap().into(),
    )
}
fn entry(path: &Path, uri: &str, name: &str) -> Entry {
    Entry {
        uri: uri.into(),
        name: name.into(),
        parent_uri: PARENT.into(),
        relative_directory: "Album".into(),
        file: File::open(path).unwrap(),
    }
}
#[test]
fn one_tree_groups_originals_enriches_before_play_and_preserves_collections_on_rescan() {
    let (db, _media, mut owner, handle, path) = setup();
    let original = std::fs::read(&path).unwrap();
    let (source, generation) = start(&mut owner, &handle);
    let result = owner
        .import_document_tree_batch(
            &handle,
            &source,
            &generation,
            "0",
            vec![entry(&path, ONE, "One.wav"), entry(&path, TWO, "Two.wav")],
            true,
        )
        .unwrap();
    assert_eq!(result["imported"], 2);
    assert_eq!(result["metadataStored"], 2);
    assert_eq!(
        owner
            .library(&handle)
            .unwrap()
            .source_page(None, 256)
            .unwrap()
            .len(),
        1
    );
    let first = owner
        .library(&handle)
        .unwrap()
        .asset_by_locator(&source, ONE)
        .unwrap();
    let second = owner
        .library(&handle)
        .unwrap()
        .asset_by_locator(&source, TWO)
        .unwrap();
    assert_ne!(first.id, second.id);
    assert_eq!(first.source_id, second.source_id);
    let metadata = owner
        .library(&handle)
        .unwrap()
        .metadata_page(&source, None, 256)
        .unwrap();
    assert_eq!(metadata.len(), 2);
    assert!(
        metadata
            .iter()
            .all(|m| !m.stale && m.metadata.as_ref().unwrap()["status"] == "parsed")
    );
    let folders = owner
        .library(&handle)
        .unwrap()
        .folders_page(&source, None, 256)
        .unwrap();
    assert_eq!(folders.len(), 1);
    assert_eq!(folders[0].directory_id, PARENT);
    assert_eq!(folders[0].relative_directory, "Album");
    assert_eq!(folders[0].track_count, 2);
    let albums = owner
        .library(&handle)
        .unwrap()
        .album_groups_page(&source, None, 256)
        .unwrap();
    assert_eq!(albums.len(), 1);
    assert_eq!(
        owner
            .library(&handle)
            .unwrap()
            .album_group_tracks(&source, &albums[0].key, None, 256)
            .unwrap()
            .len(),
        2
    );
    owner
        .library(&handle)
        .unwrap()
        .set_favorite(&first.track_id, &first.id, true)
        .unwrap();
    let playlist = owner
        .library(&handle)
        .unwrap()
        .create_playlist("Keep")
        .unwrap();
    owner
        .library(&handle)
        .unwrap()
        .set_playlist_track(&playlist.id, &first.track_id, &first.id, true)
        .unwrap();
    owner
        .library(&handle)
        .unwrap()
        .set_playlist_track(&playlist.id, &second.track_id, &second.id, true)
        .unwrap();
    let members = owner
        .library(&handle)
        .unwrap()
        .playlist_playback(&playlist.id)
        .unwrap();
    let (again, next_generation) = start(&mut owner, &handle);
    assert_eq!(again, source);
    owner
        .import_document_tree_batch(
            &handle,
            &source,
            &next_generation,
            "0",
            vec![entry(&path, TWO, "Two.wav"), entry(&path, ONE, "One.wav")],
            true,
        )
        .unwrap();
    assert_eq!(
        owner
            .library(&handle)
            .unwrap()
            .asset_by_locator(&source, ONE)
            .unwrap()
            .id,
        first.id
    );
    assert_eq!(
        owner
            .library(&handle)
            .unwrap()
            .asset_by_locator(&source, TWO)
            .unwrap()
            .track_id,
        second.track_id
    );
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .is_favorite(&first.track_id)
            .unwrap()
    );
    assert_eq!(
        owner
            .library(&handle)
            .unwrap()
            .playlist_playback(&playlist.id)
            .unwrap(),
        members
    );
    assert!(owner.documents.is_empty());
    assert!(owner.roots.is_empty());
    assert_eq!(std::fs::read(path).unwrap(), original);
    assert!(
        std::fs::read_dir(db.path()).unwrap().all(|e| e
            .unwrap()
            .path()
            .extension()
            .is_none_or(|x| x != "wav"))
    );
}
#[test]
fn interrupted_and_cancelled_scans_keep_unseen_originals_until_a_successful_final_batch() {
    let (_db, _media, mut owner, handle, path) = setup();
    let (source, generation) = start(&mut owner, &handle);
    owner
        .import_document_tree_batch(
            &handle,
            &source,
            &generation,
            "0",
            vec![entry(&path, ONE, "One.wav"), entry(&path, TWO, "Two.wav")],
            true,
        )
        .unwrap();
    let second = owner
        .library(&handle)
        .unwrap()
        .asset_by_locator(&source, TWO)
        .unwrap();
    let (_, next) = start(&mut owner, &handle);
    owner
        .import_document_tree_batch(
            &handle,
            &source,
            &next,
            "0",
            vec![entry(&path, ONE, "One.wav")],
            false,
        )
        .unwrap();
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .asset(&second.id)
            .unwrap()
            .available
    );
    owner.command(json!({"version":1,"command":{"op":"execute","handle":handle,"action":{"op":"cancel","source":source,"generation":next}}})).unwrap();
    assert_eq!(
        owner
            .import_document_tree_batch(&handle, &source, &next, "1", vec![], true)
            .unwrap_err(),
        "local_library_document_tree_not_running"
    );
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .asset(&second.id)
            .unwrap()
            .available
    );
    let (_, last) = start(&mut owner, &handle);
    owner
        .import_document_tree_batch(
            &handle,
            &source,
            &last,
            "0",
            vec![entry(&path, ONE, "One.wav")],
            true,
        )
        .unwrap();
    assert!(matches!(
        owner.library(&handle).unwrap().asset(&second.id),
        Err(baka_local_library::Error::AssetMissing)
    ));
}
#[test]
fn bad_scope_or_descriptor_never_publishes_a_partial_batch() {
    let (_db, media, mut owner, handle, path) = setup();
    let (source, generation) = start(&mut owner, &handle);
    let outside = "content://other/tree/opaque%2Froot/document/music%2Ftwo";
    assert_eq!(
        owner
            .import_document_tree_batch(
                &handle,
                &source,
                &generation,
                "0",
                vec![
                    entry(&path, ONE, "One.wav"),
                    entry(&path, outside, "Two.wav")
                ],
                true
            )
            .unwrap_err(),
        "local_library_document_tree_invalid_batch"
    );
    let mut directory = entry(&path, TWO, "Two.wav");
    directory.file = {
        #[cfg(windows)]
        {
            use std::os::windows::fs::OpenOptionsExt;
            std::fs::OpenOptions::new()
                .read(true)
                .custom_flags(0x02000000)
                .open(media.path())
                .unwrap()
        }
        #[cfg(not(windows))]
        {
            File::open(media.path()).unwrap()
        }
    };
    assert!(
        owner
            .import_document_tree_batch(
                &handle,
                &source,
                &generation,
                "0",
                vec![entry(&path, ONE, "One.wav"), directory],
                true
            )
            .is_err()
    );
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .page(&source, None, 256)
            .unwrap()
            .is_empty()
    );
    let payload = json!({"version":1,"command":{"op":"documentTreeBatch","handle":handle,"source":source,"generation":generation,"sequence":"0","complete":true,"entries":[{"uri":outside,"name":"Two.wav","parentUri":PARENT,"relativeDirectory":"Album","fd":-1}]}});
    assert_eq!(
        owner.command(payload).unwrap_err(),
        "local_library_document_tree_invalid_batch"
    );
}
#[test]
fn batch_replay_and_empty_completion_are_durable_but_stale_or_changed_replays_are_rejected() {
    let (_db, _media, mut owner, handle, path) = setup();
    let (source, generation) = start(&mut owner, &handle);
    let first = owner
        .import_document_tree_batch(
            &handle,
            &source,
            &generation,
            "0",
            vec![entry(&path, ONE, "One.wav")],
            false,
        )
        .unwrap();
    assert_eq!(first["nextSequence"], "1");
    let replay = owner
        .import_document_tree_batch(
            &handle,
            &source,
            &generation,
            "0",
            vec![entry(&path, ONE, "One.wav")],
            false,
        )
        .unwrap();
    assert_eq!(replay["replayed"], true);
    assert!(
        owner
            .import_document_tree_batch(
                &handle,
                &source,
                &generation,
                "0",
                vec![entry(&path, TWO, "Two.wav")],
                false
            )
            .is_err()
    );
    assert_eq!(
        owner
            .import_document_tree_batch(&handle, &source, &generation, "2", vec![], true)
            .unwrap_err(),
        "local_library_document_tree_sequence_gap"
    );
    owner
        .import_document_tree_batch(&handle, &source, &generation, "1", vec![], true)
        .unwrap();
    assert_eq!(
        owner
            .import_document_tree_batch(&handle, &source, &generation, "1", vec![], true)
            .unwrap()["replayed"],
        true
    );
    let (_, next) = start(&mut owner, &handle);
    assert_ne!(next, generation);
    assert_eq!(
        owner
            .import_document_tree_batch(&handle, &source, &generation, "0", vec![], true)
            .unwrap_err(),
        "local_library_document_tree_stale"
    );
}
#[test]
fn recognized_audio_only_and_bounded_batches_do_not_turn_non_audio_into_tracks() {
    let (_db, media, mut owner, handle, path) = setup();
    let (source, generation) = start(&mut owner, &handle);
    let text = media.path().join("lyrics.lrc");
    std::fs::write(&text, b"[00:00]hello").unwrap();
    let header = media.path().join("header.flac");
    let mut bytes = include_bytes!("../../../tests/tag_fixtures/tone.flac")[..42].to_vec();
    bytes[4] |= 0x80;
    std::fs::write(&header, bytes).unwrap();
    let result = owner
        .import_document_tree_batch(
            &handle,
            &source,
            &generation,
            "0",
            vec![
                entry(&text, TWO, "fake.wav"),
                entry(&header, &format!("{TWO}-header"), "header.flac"),
                entry(&path, &format!("{TWO}-cover"), "cover.jpg"),
                entry(&path, &format!("{TWO}-video"), "video.mp4"),
                entry(&path, ONE, "One.wav"),
            ],
            true,
        )
        .unwrap();
    assert_eq!(result["imported"], 1);
    assert_eq!(result["skipped"], 4);
    let (_, generation) = start(&mut owner, &handle);
    assert_eq!(
        owner
            .import_document_tree_batch(
                &handle,
                &source,
                &generation,
                "0",
                (0..9).map(|_| entry(&path, ONE, "One.wav")).collect(),
                true
            )
            .unwrap_err(),
        "local_library_document_tree_invalid_batch"
    );
}

#[test]
fn tree_rescan_adds_music_and_removes_deleted_and_legacy_non_audio_records() {
    let (_db, media, mut owner, handle, path) = setup();
    let original = std::fs::read(&path).unwrap();
    let cover_path = media.path().join("cover.jpg");
    std::fs::write(&cover_path, b"legacy cover, not audio").unwrap();
    let cover_uri = format!("{TWO}-cover");
    let new_uri = format!("{ONE}-new");
    let (source, generation) = start(&mut owner, &handle);
    owner
        .import_document_tree_batch(
            &handle,
            &source,
            &generation,
            "0",
            vec![
                entry(&path, ONE, "One.wav"),
                entry(&path, TWO, "Deleted.wav"),
            ],
            true,
        )
        .unwrap();
    let keep = owner
        .library(&handle)
        .unwrap()
        .asset_by_locator(&source, ONE)
        .unwrap();
    let deleted = owner
        .library(&handle)
        .unwrap()
        .asset_by_locator(&source, TWO)
        .unwrap();
    // Simulate a historical importer that admitted image files without tags.
    let (_, legacy_generation) = start(&mut owner, &handle);
    let legacy = [&*cover_uri, ONE, TWO]
        .iter()
        .map(|uri| documents::observation(&File::open(&path).unwrap(), uri).unwrap())
        .collect();
    owner
        .library(&handle)
        .unwrap()
        .commit_batch(
            &source,
            counter(&legacy_generation).unwrap(),
            0,
            legacy,
            true,
        )
        .unwrap();
    let (_, generation) = start(&mut owner, &handle);
    let first = owner
        .import_document_tree_batch(
            &handle,
            &source,
            &generation,
            "0",
            vec![
                entry(&path, ONE, "One.wav"),
                entry(&path, &new_uri, "New.wav"),
                entry(&cover_path, &cover_uri, "cover.jpg"),
            ],
            false,
        )
        .unwrap();
    assert_eq!(first["imported"], 2);
    assert_eq!(first["skipped"], 1);
    assert!(owner.library(&handle).unwrap().asset(&deleted.id).is_ok());
    owner
        .import_document_tree_batch(&handle, &source, &generation, "1", vec![], true)
        .unwrap();
    let library = owner.library(&handle).unwrap();
    assert_eq!(library.page(&source, None, 10).unwrap().len(), 2);
    assert_eq!(library.asset_by_locator(&source, ONE).unwrap().id, keep.id);
    assert!(
        library
            .asset_by_locator(&source, &new_uri)
            .unwrap()
            .available
    );
    assert!(matches!(
        library.asset(&deleted.id),
        Err(baka_local_library::Error::AssetMissing)
    ));
    assert!(matches!(
        library.asset_by_locator(&source, &cover_uri),
        Err(baka_local_library::Error::AssetMissing)
    ));
    assert_eq!(
        library
            .metadata_page(&source, None, 10)
            .unwrap()
            .iter()
            .filter(|e| e.metadata.is_some())
            .count(),
        2
    );
    assert_eq!(std::fs::read(&path).unwrap(), original);
    assert_eq!(
        std::fs::read(&cover_path).unwrap(),
        b"legacy cover, not audio"
    );
}
#[test]
fn tree_bindings_require_the_platform_name_and_survive_database_reopen_without_audio_copies() {
    let (db, _media, mut owner, handle, path) = setup();
    let (source, generation) = start(&mut owner, &handle);
    owner
        .import_document_tree_batch(
            &handle,
            &source,
            &generation,
            "0",
            vec![entry(&path, ONE, "One.wav")],
            true,
        )
        .unwrap();
    let asset = owner
        .library(&handle)
        .unwrap()
        .asset_by_locator(&source, ONE)
        .unwrap();
    assert_eq!(
        owner
            .bind_document(&handle, &asset.id, File::open(&path).unwrap())
            .unwrap_err(),
        "local_library_document_name_required"
    );
    owner
        .bind_document_named(
            &handle,
            &asset.id,
            File::open(&path).unwrap(),
            Some("One.wav"),
        )
        .unwrap();
    assert_eq!(
        owner
            .resolve_document(&handle, &asset.id, false, false, false)
            .unwrap()["uri"],
        ONE
    );
    owner
        .command(json!({"version":1,"command":{"op":"close","handle":handle}}))
        .unwrap();
    assert!(owner.documents.is_empty());
    let handle = owner
        .command(json!({"version":1,"command":{"op":"open","directory":db.path()}}))
        .unwrap()["handle"]
        .as_str()
        .unwrap()
        .to_owned();
    owner
        .bind_document_named(
            &handle,
            &asset.id,
            File::open(&path).unwrap(),
            Some("One.wav"),
        )
        .unwrap();
    let result = owner
        .command(
            json!({"version":1,"command":{"op":"resolveAsset","handle":handle,"assetId":asset.id}}),
        )
        .unwrap();
    assert_eq!(result["uri"], ONE);
    assert_eq!(result["metadata"]["title"], "One");
}
#[test]
fn tree_uri_scope_preserves_opaque_ids_and_rejects_paths_queries_and_cross_tree_aliases() {
    assert!(contains_document(TREE, ONE));
    assert!(contains_document(TREE, PARENT));
    for bad in [
        "file:///root",
        "content://provider/tree/opaque%2Froot/",
        "content://provider/tree/root?token=1",
        "content://provider/document/root",
    ] {
        assert!(!valid_tree(bad));
    }
    for uri in [
        "content://provider/tree/opaque%2froot/document/music%2Fone",
        "content://provider/tree/opaque%2Froot/document/music/one",
        "content://provider/tree/other/document/music%2Fone",
        "content://provider/tree/opaque%2Froot/document/music?query=1",
    ] {
        assert!(!contains_document(TREE, uri));
    }
    assert!(!valid_entry(TREE, ONE, "../a.wav", PARENT, "Album"));
    assert!(!valid_entry(TREE, ONE, "a.wav", PARENT, "../Album"));
}

#[test]
fn permission_loss_preserves_assets_and_explicit_regrant_requires_a_fresh_binding() {
    let (_db, _media, mut owner, handle, path) = setup();
    let (source, generation) = start(&mut owner, &handle);
    owner
        .import_document_tree_batch(
            &handle,
            &source,
            &generation,
            "0",
            vec![entry(&path, ONE, "One.wav")],
            true,
        )
        .unwrap();
    let asset = owner
        .library(&handle)
        .unwrap()
        .asset_by_locator(&source, ONE)
        .unwrap();
    owner
        .bind_document_named(
            &handle,
            &asset.id,
            File::open(&path).unwrap(),
            Some("One.wav"),
        )
        .unwrap();
    let offline = owner
        .library(&handle)
        .unwrap()
        .set_source_availability(&source, counter(&generation).unwrap(), "permissionRequired")
        .unwrap();
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .asset(&asset.id)
            .unwrap()
            .available
    );
    assert_eq!(
        owner
            .resolve_document(&handle, &asset.id, false, false, false)
            .unwrap_err(),
        "local_library_source_unavailable"
    );
    assert!(
        owner
            .import_document_tree_batch(&handle, &source, &generation, "1", vec![], true)
            .is_err()
    );
    owner
        .library(&handle)
        .unwrap()
        .set_source_availability(&source, counter(&offline.generation).unwrap(), "available")
        .unwrap();
    assert_eq!(
        owner
            .resolve_document(&handle, &asset.id, false, false, false)
            .unwrap_err(),
        "local_library_document_binding_expired"
    );
    owner
        .bind_document_named(
            &handle,
            &asset.id,
            File::open(&path).unwrap(),
            Some("One.wav"),
        )
        .unwrap();
    assert_eq!(
        owner
            .resolve_document(&handle, &asset.id, false, false, false)
            .unwrap()["uri"],
        ONE
    );
    assert_eq!(
        owner
            .library(&handle)
            .unwrap()
            .asset_by_locator(&source, ONE)
            .unwrap()
            .track_id,
        asset.track_id
    );
}

#[test]
fn invalid_parent_labels_and_duplicate_observations_cannot_publish_partial_entries() {
    let (_db, _media, mut owner, handle, path) = setup();
    let (source, generation) = start(&mut owner, &handle);
    for (parent, relative) in [
        ("content://other/tree/opaque%2Froot/document/root", "Album"),
        (PARENT, "../Album"),
        (PARENT, "/Album"),
    ] {
        let mut invalid = entry(&path, TWO, "Two.wav");
        invalid.parent_uri = parent.into();
        invalid.relative_directory = relative.into();
        assert!(
            owner
                .import_document_tree_batch(
                    &handle,
                    &source,
                    &generation,
                    "0",
                    vec![entry(&path, ONE, "One.wav"), invalid],
                    true
                )
                .is_err()
        );
        assert!(
            owner
                .library(&handle)
                .unwrap()
                .page(&source, None, 256)
                .unwrap()
                .is_empty()
        );
    }
    assert!(
        owner
            .import_document_tree_batch(
                &handle,
                &source,
                &generation,
                "0",
                vec![entry(&path, ONE, "One.wav"), entry(&path, ONE, "One.wav")],
                true
            )
            .is_err()
    );
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .page(&source, None, 256)
            .unwrap()
            .is_empty()
    );
    assert_eq!(
        owner
            .library(&handle)
            .unwrap()
            .progress(&source)
            .unwrap()
            .next_sequence,
        0
    );
}

#[test]
fn changing_flac_is_reread_and_committed_without_manual_resume() {
    use std::io::Write;
    let (_db, _media, mut owner, handle, path) = setup();
    std::fs::write(
        &path,
        include_bytes!("../../../tests/tag_fixtures/tone.flac"),
    )
    .unwrap();
    let (source, generation) = start(&mut owner, &handle);
    let mut observations = 0;
    let result = owner
        .import_document_tree_batch_observed(
            &handle,
            &source,
            &generation,
            "0",
            vec![entry(&path, ONE, "One.flac")],
            true,
            |file, uri| {
                observations += 1;
                if observations == 2 {
                    // An external writer changes the original during the first read.
                    std::fs::OpenOptions::new()
                        .append(true)
                        .open(&path)
                        .unwrap()
                        .write_all(&[0])
                        .unwrap();
                }
                documents::observation(file, uri)
            },
        )
        .unwrap();
    assert_eq!(observations, 5); // Failed read, fresh read, final whole-batch check.
    assert_eq!(result["imported"], 1);
    assert_eq!(result["metadataStored"], 1);
    assert_eq!(result["complete"], true);
    assert_eq!(result["nextSequence"], "1");
    let asset = owner
        .library(&handle)
        .unwrap()
        .asset_by_locator(&source, ONE)
        .unwrap();
    assert_eq!(asset.observed.size, std::fs::metadata(&path).unwrap().len());
}

#[test]
fn late_change_restarts_the_entire_batch_including_earlier_metadata() {
    use std::io::Write;
    let (_db, _media, mut owner, handle, path) = setup();
    let later = path.with_file_name("later.wav");
    std::fs::copy(&path, &later).unwrap();
    let (source, generation) = start(&mut owner, &handle);
    let mut observations = 0;
    let result = owner
        .import_document_tree_batch_observed(
            &handle,
            &source,
            &generation,
            "0",
            vec![entry(&path, ONE, "One.wav"), entry(&later, TWO, "Two.wav")],
            true,
            |file, uri| {
                observations += 1;
                if observations == 5 {
                    std::fs::OpenOptions::new()
                        .append(true)
                        .open(&path)
                        .unwrap()
                        .write_all(&[0])
                        .unwrap();
                }
                documents::observation(file, uri)
            },
        )
        .unwrap();
    assert_eq!(observations, 11);
    assert_eq!(result["imported"], 2);
    assert_eq!(result["metadataStored"], 2);
    let asset = owner
        .library(&handle)
        .unwrap()
        .asset_by_locator(&source, ONE)
        .unwrap();
    assert_eq!(asset.observed.size, std::fs::metadata(&path).unwrap().len());
}

#[test]
fn persistent_changes_are_bounded_and_never_publish_or_prune_existing_tracks() {
    let (_db, _media, mut owner, handle, path) = setup();
    let (source, generation) = start(&mut owner, &handle);
    owner
        .import_document_tree_batch(
            &handle,
            &source,
            &generation,
            "0",
            vec![entry(&path, TWO, "Keep.wav")],
            true,
        )
        .unwrap();
    let (_, generation) = start(&mut owner, &handle);
    let mut observations = 0;
    let error = owner
        .import_document_tree_batch_observed(
            &handle,
            &source,
            &generation,
            "0",
            vec![entry(&path, ONE, "One.wav")],
            true,
            |file, uri| {
                observations += 1;
                let mut observed = documents::observation(file, uri)?;
                observed.size += observations;
                Ok(observed)
            },
        )
        .unwrap_err();
    assert_eq!(error, "local_library_document_changed");
    assert_eq!(observations, 2 * READ_ATTEMPTS as u64);
    let library = owner.library(&handle).unwrap();
    assert!(library.asset_by_locator(&source, ONE).is_err());
    assert!(library.asset_by_locator(&source, TWO).unwrap().available);
    assert_eq!(library.progress(&source).unwrap().next_sequence, 0);
    assert_eq!(library.progress(&source).unwrap().state, "running");
    // Explicit retry still uses the unchanged sequence and original batch.
    let result = owner
        .import_document_tree_batch(
            &handle,
            &source,
            &generation,
            "0",
            vec![entry(&path, ONE, "One.wav")],
            true,
        )
        .unwrap();
    assert_eq!(result["imported"], 1);
}

#[test]
fn unavailable_documents_do_not_enter_the_change_retry_loop() {
    let (_db, _media, _owner, _handle, path) = setup();
    let mut reads = 0;
    let result = read_stable_batch(&[entry(&path, ONE, "One.wav")], |_, _| {
        reads += 1;
        Err("local_library_document_unavailable".into())
    });
    assert_eq!(result.err().unwrap(), "local_library_document_unavailable");
    assert_eq!(reads, 1);
}
