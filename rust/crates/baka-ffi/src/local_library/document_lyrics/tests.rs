use super::*;
use std::fs::File;
const TREE: &str = "content://provider/tree/opaque";
const MUSIC: &str = "content://provider/tree/opaque/document/music";
const PARENT: &str = "content://provider/tree/opaque/document/actual-parent";
fn setup() -> (tempfile::TempDir, Owner, String, String, std::path::PathBuf) {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("music.mp3");
    std::fs::write(
        &path,
        include_bytes!("../../../tests/tag_fixtures/tone.mp3"),
    )
    .unwrap();
    std::fs::create_dir(dir.path().join("db")).unwrap();
    let mut owner = Owner::default();
    let handle = owner
        .command(json!({"version":1,"command":{"op":"open","directory":dir.path().join("db")}}))
        .unwrap()["handle"]
        .as_str()
        .unwrap()
        .to_owned();
    let start = owner.start_document_tree(&handle, TREE, "Music").unwrap();
    let source = start["source"]["id"].as_str().unwrap();
    let generation = start["generation"].as_str().unwrap();
    owner
        .import_document_tree_batch(
            &handle,
            source,
            generation,
            "0",
            vec![document_tree::Entry {
                uri: MUSIC.into(),
                name: "そら.mp3".into(),
                parent_uri: PARENT.into(),
                relative_directory: "Album".into(),
                file: File::open(&path).unwrap(),
            }],
            true,
        )
        .unwrap();
    let asset = owner
        .library(&handle)
        .unwrap()
        .asset_by_locator(source, MUSIC)
        .unwrap();
    owner
        .bind_document_named(
            &handle,
            &asset.id,
            File::open(&path).unwrap(),
            Some("そら.mp3"),
        )
        .unwrap();
    (dir, owner, handle, asset.id, path)
}
fn name(id: &str, name: &str) -> Name {
    Name {
        uri: format!("{TREE}/document/{id}"),
        name: name.into(),
    }
}
#[test]
fn indexed_parent_exact_stem_extension_case_and_duplicate_names() {
    let (_dir, mut owner, handle, id, _) = setup();
    let context = owner
        .command(json!({"version":1,"command":{
            "op":"documentLyricsContext", "handle":handle, "assetId":id,
        }}))
        .unwrap();
    assert_eq!(context["parentUri"], PARENT);
    let selected = owner
        .select_document_lyrics(
            &handle,
            &id,
            PARENT,
            vec![
                name("upper", "そら.LRC"),
                name("lower", "そら.lrc"),
                name("trans", "そら.translation.LRC"),
                name("other", "そら-other.lrc"),
                name("roma1", "そら.romalrc"),
                name("roma2", "そら.romalrc"),
            ],
        )
        .unwrap();
    assert_eq!(selected.as_array().unwrap().len(), 2);
    assert!(selected.to_string().contains("lower"));
    assert!(selected.to_string().contains("trans"));
    assert!(!selected.to_string().contains("upper"));
    let ambiguous = owner
        .select_document_lyrics(
            &handle,
            &id,
            PARENT,
            vec![name("one", "そら.Lrc"), name("two", "そら.LRC")],
        )
        .unwrap();
    assert!(ambiguous.as_array().unwrap().is_empty());
}
#[test]
fn invalid_listing_unselected_handles_stale_generation_and_single_grant_rejected() {
    let (_dir, mut owner, handle, id, path) = setup();
    owner
        .select_document_lyrics(&handle, &id, PARENT, vec![name("lyric", "そら.lrc")])
        .unwrap();
    assert!(
        owner
            .select_document_lyrics(
                &handle,
                &id,
                "content://provider/tree/opaque/document/guessed",
                vec![]
            )
            .is_err()
    );
    assert!(owner.documents[&id].lyric_choices.is_empty());
    assert!(
        owner
            .select_document_lyrics(
                &handle,
                &id,
                PARENT,
                vec![Name {
                    uri: "content://other/tree/opaque/document/lyric".into(),
                    name: "そら.lrc".into()
                }]
            )
            .is_err()
    );
    assert!(
        owner
            .select_document_lyrics(
                &handle,
                &id,
                PARENT,
                vec![name("same", "そら.lrc"), name("same", "そら.yrc")]
            )
            .is_err()
    );
    assert_eq!(
        owner
            .resolve_document_lyrics(
                &handle,
                &id,
                vec![Input {
                    uri: MUSIC.into(),
                    fd: 3
                }]
            )
            .unwrap_err(),
        "local_library_document_lyrics_invalid_handles"
    );
    owner.start_document_tree(&handle, TREE, "Music").unwrap();
    assert_eq!(
        owner.document_lyrics_context(&handle, &id).unwrap_err(),
        "local_library_document_binding_expired"
    );
    let imported = owner
        .import_document(
            &handle,
            "content://provider/document/single",
            "single.mp3",
            File::open(&path).unwrap(),
        )
        .unwrap();
    let single = imported["asset"]["id"].as_str().unwrap();
    owner
        .bind_document(&handle, single, File::open(path).unwrap())
        .unwrap();
    assert_eq!(
        owner.document_lyrics_context(&handle, single).unwrap_err(),
        "local_library_document_tree_required"
    );
}
#[test]
fn tree_lyrics_equal_path_rules_unicode_rich_companions_and_fallback() {
    use lofty::{
        config::WriteOptions,
        prelude::TagExt,
        tag::{ItemKey, Tag, TagType},
    };
    let dir = tempfile::tempdir().unwrap();
    let media = dir.path().join("song.mp3");
    std::fs::write(
        &media,
        include_bytes!("../../../tests/tag_fixtures/tone.mp3"),
    )
    .unwrap();
    let mut tag = Tag::new(TagType::Id3v2);
    tag.insert_text(ItemKey::UnsyncLyrics, "[00:01.00]embedded".into());
    tag.save_to_path(&media, WriteOptions::default()).unwrap();
    let files = [
        ("lrc", "[00:01.00]そら"),
        ("yrc", "[1000,2000](1000,800,0)そ(1800,1200,0)ら"),
        ("translation.lrc", "[00:01.00]天空"),
        (
            "romanization.yrc",
            "[1000,2000](1000,800,0)so (1800,1200,0)ra",
        ),
        ("ttml", "<tt><body>"),
    ];
    for (suffix, raw) in files {
        std::fs::write(media.with_extension(suffix), raw).unwrap();
    }
    let opened = || {
        files
            .iter()
            .map(|(suffix, _)| {
                (
                    suffix.to_string(),
                    File::open(media.with_extension(suffix)).unwrap(),
                )
            })
            .collect()
    };
    let before = std::fs::read(&media).unwrap();
    let tree = lyrics::read_tree_document(File::open(&media), opened());
    assert_eq!(
        tree,
        lyrics::read(&media, &dir.path().canonicalize().unwrap())
    );
    assert_eq!(tree["source"], "sidecar");
    assert_eq!(tree["parsedLines"][0]["translation"], "天空");
    assert_eq!(tree["parsedLines"][0]["hasWordTimeline"], true);
    let lyric = dir.path().join("utf16");
    let mut bytes = vec![0xff, 0xfe];
    for unit in "[00:02.00]Unicode歌詞".encode_utf16() {
        bytes.extend(unit.to_le_bytes());
    }
    std::fs::write(&lyric, bytes).unwrap();
    assert_eq!(
        lyrics::read_tree_document(
            File::open(&media),
            vec![("lrc".into(), File::open(&lyric).unwrap())]
        )["parsedLines"][0]["lrc"],
        "Unicode歌詞"
    );
    std::fs::write(&lyric, [0xff, 0xfe, 0, 0xd8]).unwrap();
    assert_eq!(
        lyrics::read_tree_document(
            File::open(&media),
            vec![("lrc".into(), File::open(&lyric).unwrap())]
        )["source"],
        "embedded"
    );
    std::fs::write(&lyric, vec![b'a'; lyrics::BYTE_LIMIT + 1]).unwrap();
    assert_eq!(
        lyrics::read_tree_document(
            File::open(&media),
            vec![("lrc".into(), File::open(&lyric).unwrap())]
        )["source"],
        "embedded"
    );
    assert_eq!(std::fs::read(media).unwrap(), before);
}

#[test]
fn unicode_lyric_artifacts_are_not_indexed_as_music() {
    let (dir, mut owner, handle, original_id, _) = setup();
    let mut utf16 = vec![0xff, 0xfe];
    for unit in "[00:00.00]Original tree lyric".encode_utf16() {
        utf16.extend(unit.to_le_bytes());
    }
    let lyric = dir.path().join("original.LRC");
    std::fs::write(&lyric, utf16).unwrap();
    let start = owner.start_document_tree(&handle, TREE, "Music").unwrap();
    let source = start["source"]["id"].as_str().unwrap();
    let generation = start["generation"].as_str().unwrap();
    let step = owner
        .import_document_tree_batch(
            &handle,
            source,
            generation,
            "0",
            vec![document_tree::Entry {
                uri: format!("{TREE}/document/lyrics"),
                name: "original.LRC".into(),
                parent_uri: PARENT.into(),
                relative_directory: "Album".into(),
                file: File::open(&lyric).unwrap(),
            }],
            false,
        )
        .unwrap();
    assert_eq!(step["imported"], 0);
    assert_eq!(step["skipped"], 1);
    assert_eq!(step["nextSequence"], "1");
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .asset(&original_id)
            .unwrap()
            .available
    );
    assert_eq!(
        owner
            .library(&handle)
            .unwrap()
            .progress(source)
            .unwrap()
            .state,
        "running"
    );
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .page(source, None, 8)
            .unwrap()
            .iter()
            .all(|a| a.available)
    );
    let empty = owner
        .import_document_tree_batch(&handle, source, generation, "1", vec![], false)
        .unwrap();
    assert_eq!(empty["nextSequence"], "2");
    let replay = owner
        .import_document_tree_batch(&handle, source, generation, "1", vec![], false)
        .unwrap();
    assert_eq!(replay["replayed"], true);
    assert_eq!(replay["nextSequence"], "2");
    owner
        .library(&handle)
        .unwrap()
        .cancel(source, super::super::counter(generation).unwrap())
        .unwrap();
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .page(source, None, 8)
            .unwrap()
            .iter()
            .all(|a| a.available)
    );
    assert_eq!(
        owner
            .import_document(
                &handle,
                "content://provider/document/lyric",
                "original.LRC",
                File::open(&lyric).unwrap()
            )
            .unwrap_err(),
        "local_library_document_unsupported_audio"
    );
    for name in [
        "song.LRC",
        "song.translation.lrc",
        "song.romalrc",
        "song.TTML",
        "song.YRC",
        "song.qrc",
        "song.krc",
        "song.lys",
        "song.lqe",
    ] {
        assert!(lyrics::is_sidecar_name(name));
    }
    assert!(!lyrics::is_sidecar_name("song.mp3"));
    assert!(!lyrics::is_sidecar_name("song.wav"));
}
