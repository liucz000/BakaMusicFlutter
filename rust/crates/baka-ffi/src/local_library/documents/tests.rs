use super::*;
fn setup() -> (
    tempfile::TempDir,
    tempfile::TempDir,
    Owner,
    String,
    std::path::PathBuf,
) {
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
    let mut owner = Owner::default();
    let handle = owner
        .command(json!({"version":1,"command":{"op":"open","directory":db.path()}}))
        .unwrap()["handle"]
        .as_str()
        .unwrap()
        .to_owned();
    (db, media, owner, handle, path)
}
const URI: &str = "content://documents/original%2FMusic%2FOriginal.wav";
#[test]
fn original_uri_metadata_and_reimport_preserve_collections_without_copy() {
    let (db, _media, mut owner, handle, path) = setup();
    let original = std::fs::read(&path).unwrap();
    let a = owner
        .import_document(&handle, URI, "原曲.wav", File::open(&path).unwrap())
        .unwrap();
    assert_eq!(a["metadata"]["title"], "原曲");
    assert!(owner.documents.is_empty());
    let asset_id = a["asset"]["id"].as_str().unwrap();
    let track_id = a["asset"]["trackId"].as_str().unwrap();
    owner
        .library(&handle)
        .unwrap()
        .set_favorite(track_id, asset_id, true)
        .unwrap();
    let playlist = owner
        .library(&handle)
        .unwrap()
        .create_playlist("Keep order")
        .unwrap();
    owner
        .library(&handle)
        .unwrap()
        .set_playlist_track(&playlist.id, track_id, asset_id, true)
        .unwrap();
    let original_members = owner
        .library(&handle)
        .unwrap()
        .playlist_playback(&playlist.id)
        .unwrap();
    owner
        .bind_document(&handle, asset_id, File::open(&path).unwrap())
        .unwrap();
    let resolved = owner
        .command(
            json!({"version":1,"command":{"op":"resolveAsset","handle":handle,"assetId":asset_id}}),
        )
        .unwrap();
    assert_eq!(resolved["uri"], URI);
    assert_eq!(resolved["sourceId"], a["asset"]["sourceId"]);
    assert_eq!(resolved["metadata"]["sampleRate"], 16000);
    assert_eq!(
        owner
            .resolve_document(&handle, asset_id, false, false, true)
            .unwrap()["lyrics"]["source"],
        "none"
    );
    let b = owner
        .import_document(&handle, URI, "原曲.wav", File::open(&path).unwrap())
        .unwrap();
    assert_eq!(a["asset"]["id"], b["asset"]["id"]);
    assert_eq!(a["asset"]["trackId"], b["asset"]["trackId"]);
    assert_eq!(
        owner
            .library(&handle)
            .unwrap()
            .playlist_playback(&playlist.id)
            .unwrap(),
        original_members
    );
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .is_favorite(track_id)
            .unwrap()
    );
    assert_eq!(
        owner
            .resolve_document(&handle, asset_id, false, false, false)
            .unwrap_err(),
        "local_library_document_binding_expired"
    );
    owner
        .bind_document(&handle, asset_id, File::open(&path).unwrap())
        .unwrap();
    owner
        .command(json!({"version":1,"command":{"op":"close","handle":handle}}))
        .unwrap();
    assert!(owner.documents.is_empty());
    assert_eq!(std::fs::read(path).unwrap(), original);
    assert!(
        std::fs::read_dir(db.path()).unwrap().all(|e| !e
            .unwrap()
            .path()
            .extension()
            .is_some_and(|x| x == "wav"))
    );
}
#[test]
fn invalid_or_changed_resources_cannot_create_or_retarget_assets() {
    let (_db, _media, mut owner, handle, path) = setup();
    for uri in [
        "file:///original.wav",
        "https://example.test/a.wav",
        "content://",
        "content://documents/a#fragment",
    ] {
        assert!(
            owner
                .import_document(&handle, uri, "a.wav", File::open(&path).unwrap())
                .is_err()
        );
    }
    assert!(
        owner
            .import_document(&handle, URI, "../a.wav", File::open(&path).unwrap())
            .is_err()
    );
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .source_page(None, 10)
            .unwrap()
            .is_empty()
    );
    let a = owner
        .import_document(&handle, URI, "a.wav", File::open(&path).unwrap())
        .unwrap();
    let id = a["asset"]["id"].as_str().unwrap();
    assert_eq!(
        owner
            .resolve_document(&handle, id, false, false, false)
            .unwrap_err(),
        "local_library_document_unbound"
    );
    let wrong = path.with_file_name("wrong.wav");
    std::fs::write(&wrong, b"wrong file").unwrap();
    assert_eq!(
        owner
            .bind_document(&handle, id, File::open(wrong).unwrap())
            .unwrap_err(),
        "local_library_document_changed"
    );
    assert!(owner.documents.is_empty());
    assert!(open_fd(0).is_err());
    assert!(open_fd(-1).is_err());
}
#[test]
fn original_handle_lyrics_keep_rich_embedded_parity_without_neighbor_access() {
    use lofty::{
        config::WriteOptions,
        prelude::TagExt,
        tag::{ItemKey, Tag, TagType},
    };
    let raw = "[00:01.00]<00:01.00>so <00:01.80>ra<00:03.00>\n[00:01.00]<00:01.00>そ<00:01.80>ら<00:03.00>\n[00:01.00]天空";
    for (name, bytes, kind, key) in [
        (
            "audio.mp3",
            include_bytes!("../../../tests/tag_fixtures/tone.mp3").as_slice(),
            TagType::Id3v2,
            ItemKey::UnsyncLyrics,
        ),
        (
            "audio.flac",
            include_bytes!("../../../tests/tag_fixtures/tone.flac").as_slice(),
            TagType::VorbisComments,
            ItemKey::Lyrics,
        ),
    ] {
        let (_db, _media, mut owner, handle, wave) = setup();
        let path = wave.with_file_name(name);
        std::fs::write(&path, bytes).unwrap();
        let mut tag = Tag::new(kind);
        tag.insert_text(key, raw.into());
        tag.save_to_path(&path, WriteOptions::default()).unwrap();
        // Single-document permission never authorizes this adjacent sidecar.
        std::fs::write(
            path.with_extension("lrc"),
            "[00:01.00]must not read neighbor",
        )
        .unwrap();
        let original = std::fs::read(&path).unwrap();
        let a = owner
            .import_document(&handle, URI, name, File::open(&path).unwrap())
            .unwrap();
        let id = a["asset"]["id"].as_str().unwrap();
        owner
            .bind_document(&handle, id, File::open(&path).unwrap())
            .unwrap();
        let result = owner
            .resolve_document(&handle, id, false, false, true)
            .unwrap();
        let line = &result["lyrics"]["parsedLines"][0];
        assert_eq!(line["lrc"], "そら");
        assert_eq!(line["translation"], "天空");
        assert_eq!(line["romanization"], "so ra");
        assert_eq!(line["words"][1]["endTime"], 3.0);
        assert_eq!(line["hasRomanizationWordTimeline"], true);
        assert_eq!(result["lyrics"]["source"], "embedded");
        assert_eq!(std::fs::read(&path).unwrap(), original);
    }
}
#[test]
fn opaque_uris_do_not_merge_and_invalid_media_does_not_register_sources() {
    let (_db, _media, mut owner, handle, path) = setup();
    let wrong = path.with_file_name("invalid.wav");
    std::fs::write(&wrong, b"not audio").unwrap();
    assert_eq!(
        owner
            .import_document(&handle, URI, "invalid.wav", File::open(wrong).unwrap())
            .unwrap_err(),
        "local_library_document_unsupported_audio"
    );
    let header = path.with_file_name("header.flac");
    let mut bytes = include_bytes!("../../../tests/tag_fixtures/tone.flac")[..42].to_vec();
    bytes[4] |= 0x80;
    std::fs::write(&header, bytes).unwrap();
    for (file, name) in [
        (&header, "header.flac"),
        (&path, "video.mp4"),
        (&path, "cover.jpg"),
    ] {
        assert_eq!(
            owner
                .import_document(&handle, URI, name, File::open(file).unwrap())
                .unwrap_err(),
            "local_library_document_unsupported_audio"
        );
    }
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .source_page(None, 10)
            .unwrap()
            .is_empty()
    );
    let a = owner
        .import_document(&handle, URI, "a.wav", File::open(&path).unwrap())
        .unwrap();
    let other = URI.replace("%2F", "%2f");
    let b = owner
        .import_document(&handle, &other, "a.wav", File::open(&path).unwrap())
        .unwrap();
    assert_ne!(a["asset"]["id"], b["asset"]["id"]);
    assert_ne!(a["asset"]["trackId"], b["asset"]["trackId"]);
    assert_eq!(b["asset"]["observed"]["locator"], other);
    // No platform descriptor may be opened by a stale owner/envelope.
    assert!(
        owner
            .command(
                json!({"version":1,"command":{"op":"importDocument", "handle":"stale",
        "uri":URI,"name":"a.wav","fd":3}})
            )
            .is_err()
    );
    assert!(
        owner
            .command(
                json!({"version":1,"command":{"op":"importDocument", "handle":handle,
        "uri":URI,"name":"a.wav","fd":3,"directory":"arbitrary"}})
            )
            .is_err()
    );
}
#[test]
fn release_and_availability_revocation_drop_original_handles() {
    let (_db, _media, mut owner, handle, path) = setup();
    let a = owner
        .import_document(&handle, URI, "a.wav", File::open(&path).unwrap())
        .unwrap();
    let id = a["asset"]["id"].as_str().unwrap();
    owner
        .bind_document(&handle, id, File::open(&path).unwrap())
        .unwrap();
    owner
        .command(
            json!({"version":1,"command":{"op":"releaseDocument","handle":handle,"assetId":id}}),
        )
        .unwrap();
    assert!(owner.documents.is_empty());
    owner
        .bind_document(&handle, id, File::open(&path).unwrap())
        .unwrap();
    owner.command(json!({"version":1,"command":{"op":"execute","handle":handle,"action":{"op":"setSourceAvailability",
        "source":a["source"]["id"],"generation":a["source"]["generation"],"availability":"permissionRequired"}}})).unwrap();
    assert!(owner.documents.is_empty());
    assert_eq!(
        owner
            .bind_document(&handle, id, File::open(&path).unwrap())
            .unwrap_err(),
        "local_library_source_unavailable"
    );
}

#[test]
fn held_resources_are_bounded_and_explicit_release_allows_rebinding() {
    let (_db, _media, mut owner, handle, path) = setup();
    let mut ids = vec![];
    for index in 0..=MAX_BINDINGS {
        let a = owner
            .import_document(
                &handle,
                &format!("content://documents/{index}"),
                "a.wav",
                File::open(&path).unwrap(),
            )
            .unwrap();
        let id = a["asset"]["id"].as_str().unwrap().to_owned();
        let result = owner.bind_document(&handle, &id, File::open(&path).unwrap());
        if index < MAX_BINDINGS {
            result.unwrap();
        } else {
            assert_eq!(result.unwrap_err(), "local_library_document_handle_limit");
        }
        ids.push(id);
    }
    assert_eq!(owner.documents.len(), MAX_BINDINGS);
    owner.command(json!({"version":1,"command":{"op":"releaseDocument","handle":handle,"assetId":ids[0]}})).unwrap();
    owner
        .bind_document(&handle, ids.last().unwrap(), File::open(&path).unwrap())
        .unwrap();
    assert_eq!(owner.documents.len(), MAX_BINDINGS);
}

#[cfg(any(target_os = "android", target_os = "linux"))]
#[test]
fn platform_descriptor_is_duplicated_without_reopening_or_closing_the_original() {
    use std::{
        io::{Read, Seek, SeekFrom},
        os::fd::{AsRawFd, FromRawFd},
    };
    let (_db, _media, _owner, _handle, path) = setup();
    let original = File::open(&path).unwrap();
    let mut duplicated = open_fd(original.as_raw_fd()).unwrap();
    assert_ne!(duplicated.as_raw_fd(), original.as_raw_fd());
    drop(original);
    duplicated.seek(SeekFrom::Start(0)).unwrap();
    let mut header = [0; 4];
    duplicated.read_exact(&mut header).unwrap();
    assert_eq!(&header, b"RIFF");
    assert!(open_fd(i32::MAX).is_err());
    let mut pipe = [-1; 2];
    // SAFETY: pipe receives two owned descriptors on success.
    assert_eq!(unsafe { libc::pipe(pipe.as_mut_ptr()) }, 0);
    // SAFETY: each freshly allocated descriptor receives exactly one File owner.
    let read_end = unsafe { File::from_raw_fd(pipe[0]) };
    let _write_end = unsafe { File::from_raw_fd(pipe[1]) };
    assert_eq!(
        open_fd(read_end.as_raw_fd()).unwrap_err(),
        "local_library_document_unseekable"
    );
    assert!(read_end.metadata().is_ok());
}

#[test]
fn bounded_metadata_failure_keeps_a_recognized_original_audio_candidate() {
    use lofty::{
        config::WriteOptions,
        prelude::TagExt,
        tag::{ItemKey, Tag, TagType},
    };
    let (_db, _media, mut owner, handle, wave) = setup();
    let path = wave.with_file_name("large-tags.mp3");
    std::fs::write(
        &path,
        include_bytes!("../../../tests/tag_fixtures/tone.mp3"),
    )
    .unwrap();
    let mut tag = Tag::new(TagType::Id3v2);
    tag.insert_text(ItemKey::Comment, "x".repeat(9 * 1024 * 1024));
    tag.save_to_path(&path, WriteOptions::default()).unwrap();
    let a = owner
        .import_document(&handle, URI, "large-tags.mp3", File::open(&path).unwrap())
        .unwrap();
    assert_eq!(a["metadata"]["status"], "limited");
    assert_eq!(a["metadataPersistence"], "skipped");
    assert_eq!(a["metadata"]["title"], "large-tags");
    let id = a["asset"]["id"].as_str().unwrap();
    owner
        .bind_document(&handle, id, File::open(&path).unwrap())
        .unwrap();
    assert_eq!(
        owner
            .resolve_document(&handle, id, false, false, false)
            .unwrap()["uri"],
        URI
    );
}
