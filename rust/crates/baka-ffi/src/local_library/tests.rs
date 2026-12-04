use super::*;
use std::ffi::CString;

fn request(command: Value) -> Value {
    json!({"version":1,"command":command})
}
fn action(handle: &str, action: Value) -> Value {
    request(json!({"op":"execute","handle":handle,"action":action}))
}
fn open(owner: &mut Owner, path: &Path) -> String {
    owner
        .command(request(json!({"op":"open","directory":path})))
        .unwrap()["handle"]
        .as_str()
        .unwrap()
        .to_owned()
}

#[test]
fn explicit_removal_json_checks_identity_and_content_completion_kind() {
    let directory = tempfile::tempdir().unwrap();
    let mut owner = Owner::default();
    let handle = open(&mut owner, directory.path());
    for kind in ["directory", "mediaStore", "documentTree"] {
        let library = owner.library(&handle).unwrap();
        let source = library.register_source("Music", kind, kind).unwrap();
        library
            .set_source_availability(&source.id, 0, "available")
            .unwrap();
        let generation = library.start_scan(&source.id).unwrap();
        library
            .commit_batch(
                &source.id,
                generation,
                0,
                vec![Observation {
                    locator: "content://media/song".into(),
                    size: 10,
                    modified_ms: Some(1000),
                }],
                true,
            )
            .unwrap();
        let asset = library.page(&source.id, None, 1).unwrap().remove(0);
        assert!(
            owner
                .command(action(
                    &handle,
                    json!({"op":"removeAsset","assetId":asset.id,"trackId":"wrong"})
                ))
                .is_err()
        );
        let completion = owner.command(action(
            &handle,
            json!({"op":"completeExternalDeletion","assetId":asset.id,"trackId":asset.track_id}),
        ));
        if kind == "directory" {
            assert!(completion.is_err());
            assert_eq!(
                owner
                    .command(action(
                        &handle,
                        json!({"op":"removeAsset","assetId":asset.id,"trackId":asset.track_id})
                    ))
                    .unwrap(),
                true
            );
        } else {
            assert_eq!(completion.unwrap(), true);
        }
        assert!(owner.library(&handle).unwrap().asset(&asset.id).is_err());
        assert!(
            owner
                .library(&handle)
                .unwrap()
                .is_asset_excluded(&source.id, "content://media/song")
                .unwrap()
        );
    }
}

#[test]
fn directory_deletion_json_requires_live_binding_and_removes_exact_file() {
    let directory = tempfile::tempdir().unwrap();
    let root = directory.path().canonicalize().unwrap();
    let file = root.join("song.flac");
    std::fs::write(&file, b"audio").unwrap();
    let mut owner = Owner::default();
    let handle = open(&mut owner, directory.path());
    let library = owner.library(&handle).unwrap();
    let source = library
        .register_source("Music", "directory", "grant")
        .unwrap();
    library
        .set_source_availability(&source.id, 0, "available")
        .unwrap();
    let generation = library.start_scan(&source.id).unwrap();
    let observation =
        documents::observation(&std::fs::File::open(&file).unwrap(), file.to_str().unwrap())
            .unwrap();
    library
        .commit_batch(&source.id, generation, 0, vec![observation], true)
        .unwrap();
    let asset = library.page(&source.id, None, 1).unwrap().remove(0);
    let deletion = request(
        json!({"op":"deleteAsset","handle":handle,"assetId":asset.id,"trackId":asset.track_id}),
    );
    assert!(owner.command(deletion.clone()).is_err());
    assert!(file.is_file());
    owner.roots.insert(
        source.id.clone(),
        RootBinding {
            directory: root,
            grant_ref: "grant".into(),
            generation,
        },
    );
    assert_eq!(owner.command(deletion).unwrap(), true);
    assert!(!file.exists());
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .page(&source.id, None, 1)
            .unwrap()
            .is_empty()
    );
}

#[test]
fn metadata_batch_json_preserves_requested_occurrences_and_bounds() {
    let directory = tempfile::tempdir().unwrap();
    let mut owner = Owner::default();
    let handle = open(&mut owner, directory.path());
    let source = owner
        .command(action(&handle, json!({"op":"createSource"})))
        .unwrap()["sourceId"]
        .clone();
    let generation = owner
        .command(action(&handle, json!({"op":"startScan","source":source})))
        .unwrap()["generation"]
        .clone();
    owner
        .command(action(
            &handle,
            json!({"op":"commitBatch","source":source,"generation":generation,
                "sequence":"0","complete":true,"observations":[
                    {"locator":"a.flac","size":1,"modifiedMs":1},
                    {"locator":"b.flac","size":2,"modifiedMs":1}]}),
        ))
        .unwrap();
    let assets = owner
        .command(action(
            &handle,
            json!({"op":"page","source":source,"limit":2}),
        ))
        .unwrap();
    for count in [0, 1, 2, 50, 64] {
        let requested: Vec<_> = (0..count)
            .map(|i| assets[(i + 1) % 2]["id"].clone())
            .collect();
        let rows = owner
            .command(action(
                &handle,
                json!({"op":"metadataByIds","assetIds":requested}),
            ))
            .unwrap();
        assert_eq!(rows.as_array().unwrap().len(), count);
        for (row, id) in rows.as_array().unwrap().iter().zip(requested) {
            assert_eq!(row["asset"]["id"], id);
            assert!(row["metadata"].is_null());
        }
    }
    let mixed = owner
        .command(action(
            &handle,
            json!({"op":"metadataByIds","assetIds":[assets[1]["id"],"missing",assets[0]["id"]]}),
        ))
        .unwrap();
    assert_eq!(mixed[0]["asset"]["id"], assets[1]["id"]);
    assert_eq!(mixed[1]["asset"]["id"], assets[0]["id"]);
    assert_eq!(mixed.as_array().unwrap().len(), 2);
    assert_eq!(
        owner
            .command(action(
                &handle,
                json!({"op":"metadataByIds","assetIds":vec![assets[0]["id"].clone();65]}),
            ))
            .unwrap_err(),
        "local_library_invalid_input"
    );
}

#[test]
fn removing_source_releases_binding_and_rejects_late_scan_steps() {
    let database = tempfile::tempdir().unwrap();
    let music = tempfile::tempdir().unwrap();
    let original = music.path().join("song.mp3");
    std::fs::write(
        &original,
        include_bytes!("../../tests/tag_fixtures/tone.mp3"),
    )
    .unwrap();
    let mut owner = Owner::default();
    let handle = open(&mut owner, database.path());
    let source = owner
        .command(action(
            &handle,
            json!({"op":"registerSource",
        "label":"Music","kind":"directory","grantRef":"fixture"}),
        ))
        .unwrap()["id"]
        .clone();
    owner
        .command(action(
            &handle,
            json!({"op":"setSourceAvailability","source":source,
        "generation":"0","availability":"available"}),
        ))
        .unwrap();
    let bound = owner
        .command(request(json!({"op":"directoryBind","handle":handle,
        "source":source,"directory":music.path(),"generation":"1","grantRef":"fixture"})))
        .unwrap();
    let started = owner
        .command(request(json!({"op":"directoryStart","handle":handle,
        "source":source,"directory":bound["directory"]})))
        .unwrap();
    let step = request(json!({"op":"directoryStep","handle":handle,
        "session":started["session"],"budget":1,"sequence":"0"}));
    owner.command(step.clone()).unwrap();
    assert!(
        owner
            .command(action(
                "wrong",
                json!({"op":"removeSource","source":source})
            ))
            .is_err()
    );
    assert!(!owner.roots.is_empty());
    assert_eq!(
        owner
            .command(action(
                &handle,
                json!({"op":"removeSource","source":source})
            ))
            .unwrap(),
        json!(1)
    );
    assert!(owner.roots.is_empty());
    assert!(owner.scan.is_none());
    assert!(owner.command(step).is_err());
    assert!(
        owner
            .command(action(&handle, json!({"op":"source","source":source})))
            .is_err()
    );
    assert!(original.exists());
    let replacement = owner
        .command(action(
            &handle,
            json!({"op":"registerSource",
        "label":"Music","kind":"directory","grantRef":"fixture"}),
        ))
        .unwrap();
    assert_ne!(replacement["id"], source);
}

#[test]
fn strict_protocol_and_handles_protect_open_owner() {
    let dir = tempfile::tempdir().unwrap();
    let mut owner = Owner::default();
    for value in [
        json!({"version":2,"command":{"op":"open","directory":dir.path()}}),
        json!({"version":1,"command":{"op":"open","directory":dir.path()},"extra":true}),
        request(json!({"op":"open","directory":dir.path(),"extra":true})),
        request(json!({"op":"open","directory":"relative"})),
    ] {
        assert!(owner.command(value).is_err());
        assert!(owner.opened.is_none());
    }
    assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 0);
    let handle = open(&mut owner, dir.path());
    assert!(
        owner
            .command(request(json!({"op":"open","directory":dir.path()})))
            .is_err()
    );
    assert!(
        owner
            .command(action(&handle, json!({"op":"createSource","extra":1})))
            .is_err()
    );
    assert!(
        owner
            .command(request(json!({"op":"close","handle":"wrong"})))
            .is_err()
    );
    assert_eq!(
        owner
            .command(action(&handle, json!({"op":"sources","limit":20})))
            .unwrap(),
        json!([])
    );
    owner
        .command(request(json!({"op":"close","handle":handle})))
        .unwrap();
    let next = open(&mut owner, dir.path());
    assert_ne!(handle, next);
    assert!(
        owner
            .command(action(&handle, json!({"op":"createSource"})))
            .is_err()
    );
    let mut other = Owner::default();
    let second = open(&mut other, dir.path());
    assert_ne!(second, next);
    assert!(
        other
            .command(action(&next, json!({"op":"createSource"})))
            .is_err()
    );
}

#[test]
fn batch_protocol_reopens_persisted_sources_and_rejects_invalid_nested_inputs() {
    let dir = tempfile::tempdir().unwrap();
    let mut owner = Owner::default();
    let handle = open(&mut owner, dir.path());
    let source = owner
        .command(action(&handle, json!({"op":"createSource"})))
        .unwrap()["sourceId"]
        .as_str()
        .unwrap()
        .to_owned();
    let generation = owner
        .command(action(&handle, json!({"op":"startScan","source":source})))
        .unwrap()["generation"]
        .clone();
    let batch = json!({"op":"commitBatch","source":source,"generation":generation,"sequence":"0",
        "observations":[{"locator":"content://provider/A%2FB","size":7,"modifiedMs":null}],"complete":true});
    let mut invalid = batch.clone();
    invalid["observations"][0]["extra"] = json!(true);
    assert!(owner.command(action(&handle, invalid)).is_err());
    invalid = batch.clone();
    invalid["sequence"] = json!(0);
    assert!(owner.command(action(&handle, invalid)).is_err());
    invalid = batch.clone();
    invalid["sequence"] = json!("00");
    assert!(owner.command(action(&handle, invalid)).is_err());
    assert_eq!(
        owner.command(action(&handle, batch.clone())).unwrap()["replayed"],
        false
    );
    assert_eq!(
        owner.command(action(&handle, batch)).unwrap()["replayed"],
        true
    );
    let before = owner
        .command(action(
            &handle,
            json!({"op":"page","source":source,"limit":1}),
        ))
        .unwrap();
    drop(owner);
    let mut owner = Owner::default();
    let handle = open(&mut owner, dir.path());
    assert_eq!(
        owner
            .command(action(&handle, json!({"op":"sources","limit":1})))
            .unwrap(),
        json!([source])
    );
    assert_eq!(
        owner
            .command(action(
                &handle,
                json!({"op":"page","source":source,"limit":1})
            ))
            .unwrap(),
        before
    );
    assert_eq!(
        owner
            .command(action(&handle, json!({"op":"progress","source":source})))
            .unwrap()["nextSequence"],
        "1"
    );
}

#[test]
fn search_protocol_supports_keyset_pages_and_rejects_invalid_queries() {
    let dir = tempfile::tempdir().unwrap();
    let mut owner = Owner::default();
    let handle = open(&mut owner, dir.path());
    let source = owner
        .command(action(&handle, json!({"op":"createSource"})))
        .unwrap()["sourceId"]
        .as_str()
        .unwrap()
        .to_owned();
    let generation = owner
        .command(action(&handle, json!({"op":"startScan","source":source})))
        .unwrap()["generation"]
        .clone();
    owner
        .command(action(
            &handle,
            json!({"op":"commitBatch","source":source,"generation":generation,
            "sequence":"0","complete":true,"observations":[
                {"locator":"Music/Alpha.flac","size":1,"modifiedMs":1},
                {"locator":"Music/Beta.flac","size":2,"modifiedMs":1},
                {"locator":"Other/Untouched.flac","size":3,"modifiedMs":1}
            ]}),
        ))
        .unwrap();

    let first = owner
        .command(action(
            &handle,
            json!({"op":"search","source":source,"query":"MUSIC","limit":1}),
        ))
        .unwrap();
    assert_eq!(first.as_array().unwrap().len(), 1);
    let first_locator = first[0]["asset"]["observed"]["locator"].as_str().unwrap();
    assert!(matches!(
        first_locator,
        "Music/Alpha.flac" | "Music/Beta.flac"
    ));
    let second = owner
        .command(action(
            &handle,
            json!({"op":"search","source":source,"query":"music",
                "afterId":first[0]["asset"]["id"],"limit":1}),
        ))
        .unwrap();
    let second_locator = second[0]["asset"]["observed"]["locator"].as_str().unwrap();
    assert!(matches!(
        second_locator,
        "Music/Alpha.flac" | "Music/Beta.flac"
    ));
    assert_ne!(first_locator, second_locator);
    let by_path = owner
        .command(action(
            &handle,
            json!({"op":"search","source":source,"query":"untouched","limit":10}),
        ))
        .unwrap();
    assert_eq!(
        by_path[0]["asset"]["observed"]["locator"],
        "Other/Untouched.flac"
    );

    assert!(
        owner
            .command(action(
                &handle,
                json!({"op":"search","source":source,"query":"music","limit":0}),
            ))
            .is_err()
    );
    assert!(
        owner
            .command(action(
                &handle,
                json!({"op":"search","source":source,"query":"","limit":10}),
            ))
            .is_err()
    );
    assert!(
        owner
            .command(action(
                &handle,
                json!({"op":"search","source":source,"query":"music","limit":10,"extra":true}),
            ))
            .is_err()
    );
}

#[test]
fn browse_track_ids_dispatches_through_versioned_c_abi_and_keeps_protocol_errors() {
    unsafe {
        let directory = tempfile::tempdir().unwrap();
        let sources = CString::new("{}").unwrap();
        let engine = crate::baka_engine_new(sources.as_ptr());
        assert!(!engine.is_null());
        struct Guard(*mut crate::BakaEngine);
        impl Drop for Guard {
            fn drop(&mut self) {
                unsafe { crate::baka_engine_free(self.0) }
            }
        }
        let guard = Guard(engine);
        let platform = CString::new("").unwrap();
        let entry = CString::new("__localLibrary").unwrap();
        let call = |command: Value| -> Result<Value, String> {
            let args = CString::new(json!([command]).to_string()).unwrap();
            let response =
                crate::baka_call(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr());
            if response.is_null() {
                return Err(crate::take_last_error());
            }
            let decoded = serde_json::from_slice(std::ffi::CStr::from_ptr(response).to_bytes());
            crate::baka_string_free(response);
            Ok(decoded.unwrap())
        };
        let handle =
            call(request(json!({"op":"open","directory":directory.path()}))).unwrap()["handle"]
                .as_str()
                .unwrap()
                .to_owned();
        assert_eq!(
            call(action(&handle, json!({"op":"browseTrackIds","scope":{}}))).unwrap(),
            json!([])
        );
        let source =
            call(action(&handle, json!({"op":"createSource"}))).unwrap()["sourceId"].clone();
        let generation = call(action(&handle, json!({"op":"startScan","source":source}))).unwrap()
            ["generation"]
            .clone();
        call(action(
            &handle,
            json!({"op":"commitBatch","source":source,"generation":generation,
            "sequence":"0","complete":true,"observations":[
                {"locator":"Music/曲%_.flac","size":1,"modifiedMs":1},
                {"locator":"Music/Other.flac","size":20,"modifiedMs":1}]}),
        ))
        .unwrap();
        let assets = call(action(
            &handle,
            json!({"op":"page","source":source,"limit":2}),
        ))
        .unwrap();
        call(action(&handle, json!({"op":"setFavorite","assetId":assets[0]["id"],"trackId":assets[0]["trackId"],"favorite":true}))).unwrap();
        for scope in [
            json!({}),
            json!({"source":source}),
            json!({"favorites":true}),
            json!({"query":"曲%_"}),
            json!({"source":"unknown"}),
            json!({"source":3,"favorites":"true","query":false}),
            json!({"sort":false,"playCounts":{"bad":-1}}),
        ] {
            let compact = call(action(
                &handle,
                json!({"op":"browseTrackIds","scope":scope}),
            ))
            .unwrap();
            let mut preflight = scope.clone();
            preflight["sort"] = json!("sizeDesc");
            let full = call(action(
                &handle,
                json!({"op":"browseIndex","scope":preflight}),
            ))
            .unwrap();
            let expected: std::collections::BTreeSet<_> = full["entries"]
                .as_array()
                .unwrap()
                .iter()
                .map(|row| row["trackId"].as_str().unwrap())
                .collect();
            let actual: std::collections::BTreeSet<_> = compact
                .as_array()
                .unwrap()
                .iter()
                .map(|id| id.as_str().unwrap())
                .collect();
            assert_eq!(actual, expected, "scope={scope}");
            assert_eq!(actual.len(), compact.as_array().unwrap().len());
        }
        for command in [
            action(&handle, json!({"op":"browseTrackIds"})),
            action(
                &handle,
                json!({"op":"browseTrackIds","scope":{},"source":source}),
            ),
            action(&handle, json!({"op":"browseTrackIDs","scope":{}})),
            request(json!({"op":"browseTrackIds","handle":handle,"scope":{}})),
        ] {
            assert_eq!(call(command).unwrap_err(), "local_library_invalid_protocol");
        }
        assert_eq!(
            call(action("wrong", json!({"op":"browseTrackIds","scope":{}}))).unwrap_err(),
            "local_library_stale_handle"
        );
        assert_eq!(
            call(
                json!({"version":2,"command":{"op":"execute","handle":handle,
            "action":{"op":"browseTrackIds","scope":{}}}})
            )
            .unwrap_err(),
            "local_library_unsupported_version"
        );
        assert_eq!(
            call(action(
                &handle,
                json!({"op":"browseTrackIds","scope":{"query":"x".repeat(257)}})
            ))
            .unwrap_err(),
            "local_library_invalid_input"
        );
        let retained = call(action(&handle, json!({"op":"browseTrackIds","scope":{}}))).unwrap();
        call(request(json!({"op":"close","handle":handle}))).unwrap();
        assert_eq!(retained.as_array().unwrap().len(), 2);
        assert_eq!(
            call(action(&handle, json!({"op":"browseTrackIds","scope":{}}))).unwrap_err(),
            "local_library_not_open"
        );
        drop(guard);
        directory.close().unwrap();
    }
}

#[test]
fn actual_c_abi_works_on_empty_engine_and_rejects_platform_envelope() {
    unsafe {
        let sources = CString::new("{}").unwrap();
        let engine = crate::baka_engine_new(sources.as_ptr());
        assert!(!engine.is_null());
        struct Guard(*mut crate::BakaEngine);
        impl Drop for Guard {
            fn drop(&mut self) {
                unsafe { crate::baka_engine_free(self.0) }
            }
        }
        let _guard = Guard(engine);
        let platform = CString::new("").unwrap();
        let entry = CString::new("__localLibrary").unwrap();
        let dir = tempfile::tempdir().unwrap();
        let args =
            CString::new(json!([request(json!({"op":"open","directory":dir.path()}))]).to_string())
                .unwrap();
        let bad_platform = CString::new("plugin").unwrap();
        assert!(
            crate::baka_call(engine, bad_platform.as_ptr(), entry.as_ptr(), args.as_ptr())
                .is_null()
        );
        assert_eq!(crate::take_last_error(), "local_library_invalid_envelope");
        assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 0);
        let response = crate::baka_call(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr());
        assert!(!response.is_null(), "{}", crate::take_last_error());
        let text = std::ffi::CStr::from_ptr(response).to_str().unwrap();
        assert!(serde_json::from_str::<Value>(text).unwrap()["handle"].is_string());
        crate::baka_string_free(response);
        assert!((*engine).hosts.lock().unwrap().is_empty());
        drop(_guard);
        dir.close().unwrap();
    }
}

#[test]
fn directory_protocol_imports_real_files_and_isolates_released_handles() {
    let db = tempfile::tempdir().unwrap();
    let media = tempfile::tempdir().unwrap();
    std::fs::write(
        media.path().join("song.flac"),
        include_bytes!("../../tests/tag_fixtures/tone.flac"),
    )
    .unwrap();
    let mut owner = Owner::default();
    let handle = open(&mut owner, db.path());
    let source = owner
        .command(action(
            &handle,
            json!({"op":"registerSource",
        "label":"Music","kind":"directory","grantRef":"fixture-grant"}),
        ))
        .unwrap()["id"]
        .clone();
    owner
        .command(action(
            &handle,
            json!({"op":"setSourceAvailability","source":source,
        "generation":"0","availability":"available"}),
        ))
        .unwrap();
    let bound = owner
        .command(request(
            json!({"op":"directoryBind","handle":handle,"source":source,
        "generation":"1","grantRef":"fixture-grant","directory":media.path()}),
        ))
        .unwrap();
    let begin = request(
        json!({"op":"directoryStart","handle":handle,"source":source,"directory":bound["directory"]}),
    );
    let start = owner.command(begin.clone()).unwrap();
    assert!(owner.command(begin.clone()).is_err());
    let session = start["session"].clone();
    assert!(
        owner
            .command(request(
                json!({"op":"directoryStep","handle":handle,"session":"wrong","budget":1,"sequence":"0"})
            ))
            .is_err()
    );
    let mut step = request(
        json!({"op":"directoryStep","handle":handle,"session":session,"budget":1,"sequence":"0"}),
    );
    assert_eq!(owner.command(step.clone()).unwrap()["imported"], 1);
    let replay = owner.command(step.clone()).unwrap();
    assert_eq!(replay["imported"], 1);
    assert_eq!(replay["nextSequence"], "1");
    let mut wrong = step.clone();
    wrong["command"]["budget"] = json!(2);
    assert!(owner.command(wrong).is_err());
    step["command"]["sequence"] = json!("1");
    owner
        .command(action(
            &handle,
            json!({"op":"pause","source":source,"generation":start["generation"]}),
        ))
        .unwrap();
    assert!(owner.command(step.clone()).is_err());
    owner
        .command(action(
            &handle,
            json!({"op":"resume","source":source,"generation":start["generation"]}),
        ))
        .unwrap();
    assert_eq!(owner.command(step.clone()).unwrap()["enriching"], true);
    assert_eq!(owner.command(step.clone()).unwrap()["enriching"], true);
    let mut obsolete = step.clone();
    obsolete["command"]["sequence"] = json!("0");
    assert!(owner.command(obsolete).is_err());
    let rows = owner
        .command(action(
            &handle,
            json!({"op":"page","source":source,"limit":10}),
        ))
        .unwrap();
    assert_eq!(
        rows[0]["observed"]["size"],
        include_bytes!("../../tests/tag_fixtures/tone.flac").len()
    );
    owner
        .command(request(
            json!({"op":"directoryRelease","handle":handle,"session":session}),
        ))
        .unwrap();
    let next = owner.command(begin).unwrap();
    assert_ne!(next["session"], session);
    assert!(owner.command(step).is_err());
    owner
        .command(request(json!({"op":"close","handle":handle})))
        .unwrap();
    assert!(owner.scan.is_none());
}

#[test]
fn step_replay_is_invalidated_by_cancel_or_new_source_generation() {
    for change_generation in [false, true] {
        let db = tempfile::tempdir().unwrap();
        let media = tempfile::tempdir().unwrap();
        std::fs::write(
            media.path().join("a.mp3"),
            include_bytes!("../../tests/tag_fixtures/tone.mp3"),
        )
        .unwrap();
        let mut owner = Owner::default();
        let handle = open(&mut owner, db.path());
        let source = owner
            .command(action(
                &handle,
                json!({"op":"registerSource",
            "label":"Music","kind":"directory","grantRef":"fixture"}),
            ))
            .unwrap()["id"]
            .clone();
        owner
            .command(action(
                &handle,
                json!({"op":"setSourceAvailability","source":source,
            "generation":"0","availability":"available"}),
            ))
            .unwrap();
        let bound = owner
            .command(request(
                json!({"op":"directoryBind","handle":handle,"source":source,
            "generation":"1","grantRef":"fixture","directory":media.path()}),
            ))
            .unwrap();
        let started = owner
            .command(request(json!({"op":"directoryStart","handle":handle,
            "source":source,"directory":bound["directory"]})))
            .unwrap();
        let step = request(json!({"op":"directoryStep","handle":handle,
            "session":started["session"],"budget":1,"sequence":"0"}));
        let mut skipped = step.clone();
        skipped["command"]["sequence"] = json!("1");
        assert!(owner.command(skipped).is_err());
        let result = owner.command(step.clone()).unwrap();
        assert_eq!(result["imported"], 1);
        if change_generation {
            owner
                .command(action(&handle, json!({"op":"startScan","source":source})))
                .unwrap();
        } else {
            owner
                .command(action(
                    &handle,
                    json!({"op":"cancel","source":source,
                "generation":started["generation"]}),
                ))
                .unwrap();
        }
        assert!(owner.command(step).is_err());
        assert_eq!(
            owner
                .command(action(
                    &handle,
                    json!({"op":"page","source":source,"limit":1})
                ))
                .unwrap()
                .as_array()
                .unwrap()
                .len(),
            1
        );
    }
}

#[test]
fn root_binding_rejects_wrong_reference_root_and_generation_without_starting_scan() {
    let db = tempfile::tempdir().unwrap();
    let media = tempfile::tempdir().unwrap();
    let other = tempfile::tempdir().unwrap();
    let mut owner = Owner::default();
    let handle = open(&mut owner, db.path());
    let source = owner
        .command(action(
            &handle,
            json!({"op":"registerSource","label":"Music",
        "kind":"directory","grantRef":"grant-key"}),
        ))
        .unwrap()["id"]
        .clone();
    owner
        .command(action(
            &handle,
            json!({"op":"setSourceAvailability","source":source,
        "generation":"0","availability":"available"}),
        ))
        .unwrap();
    let bind = request(json!({"op":"directoryBind","handle":handle,"source":source,
        "generation":"1","grantRef":"grant-key","directory":media.path()}));
    let mut wrong = bind.clone();
    wrong["command"]["grantRef"] = json!("wrong");
    assert!(owner.command(wrong).is_err());
    let mut network = bind.clone();
    network["command"]["directory"] = json!("//host/share");
    assert!(owner.command(network).is_err());
    let start = request(
        json!({"op":"directoryStart","handle":handle,"source":source,"directory":media.path()}),
    );
    assert!(owner.command(start.clone()).is_err());
    let bound = owner.command(bind).unwrap();
    let mut wrong = start.clone();
    wrong["command"]["directory"] = json!(other.path());
    assert!(owner.command(wrong).is_err());
    assert_eq!(
        owner
            .command(action(&handle, json!({"op":"progress","source":source})))
            .unwrap()["generation"],
        "1"
    );
    owner
        .command(action(&handle, json!({"op":"startScan","source":source})))
        .unwrap();
    let mut expired = start;
    expired["command"]["directory"] = bound["directory"].clone();
    assert!(owner.command(expired).is_err());
    owner
        .command(request(json!({"op":"close","handle":handle})))
        .unwrap();
    assert!(owner.roots.is_empty());
}

#[test]
fn resolve_asset_checks_identity_binding_and_file_without_fallback() {
    let db = tempfile::tempdir().unwrap();
    let media = tempfile::tempdir().unwrap();
    let mut owner = Owner::default();
    let handle = open(&mut owner, db.path());
    let source = owner
        .command(action(
            &handle,
            json!({"op":"registerSource",
        "label":"Music","kind":"directory","grantRef":"fixture"}),
        ))
        .unwrap()["id"]
        .clone();
    owner
        .command(action(
            &handle,
            json!({"op":"setSourceAvailability","source":source,
        "generation":"0","availability":"available"}),
        ))
        .unwrap();
    let bound = owner
        .command(request(json!({"op":"directoryBind","handle":handle,
        "source":source,"generation":"1","grantRef":"fixture","directory":media.path()})))
        .unwrap();
    let root = Path::new(bound["directory"].as_str().unwrap());
    let file = root.join("曲 # 1.flac");
    use lofty::{
        config::WriteOptions,
        picture::{Picture, PictureType},
        prelude::TagExt,
        tag::{Tag, TagType},
    };
    std::fs::write(&file, include_bytes!("../../tests/tag_fixtures/tone.flac")).unwrap();
    let png = include_bytes!("../../tests/tag_fixtures/cover.png");
    let mut picture = Picture::from_reader(&mut std::io::Cursor::new(png)).unwrap();
    picture.set_pic_type(PictureType::CoverFront);
    let mut tag = Tag::new(TagType::VorbisComments);
    tag.push_picture(picture);
    tag.save_to_path(&file, WriteOptions::default()).unwrap();
    let original = std::fs::read(&file).unwrap();
    let started = owner
        .command(request(json!({"op":"directoryStart","handle":handle,
        "source":source,"directory":bound["directory"]})))
        .unwrap();
    loop {
        let sequence = owner.scan.as_ref().unwrap().next.to_string();
        let result = owner
            .command(request(json!({"op":"directoryStep","handle":handle,
            "session":started["session"],"sequence":sequence,"budget":128})))
            .unwrap();
        if result["complete"] == true {
            break;
        }
    }
    let asset = owner
        .command(action(
            &handle,
            json!({"op":"page","source":source,"limit":1}),
        ))
        .unwrap()[0]
        .clone();
    let resolve = request(json!({"op":"resolveAsset","handle":handle,"assetId":asset["id"]}));
    let resolve_artwork =
        request(json!({"op":"resolveArtwork","handle":handle,"assetId":asset["id"]}));
    let cover = owner.command(resolve_artwork.clone()).unwrap();
    assert_eq!(cover["assetId"], asset["id"]);
    let cover_path = reqwest::Url::parse(cover["artwork"].as_str().unwrap())
        .unwrap()
        .to_file_path()
        .unwrap();
    assert_eq!(std::fs::read(cover_path).unwrap(), png);
    assert_eq!(std::fs::read(&file).unwrap(), original);
    let before_playback = owner
        .command(action(
            &handle,
            json!({"op":"metadataPage","source":source,"limit":1}),
        ))
        .unwrap();
    assert_eq!(before_playback[0]["metadata"]["status"], "parsed");
    let resolved = owner.command(resolve.clone()).unwrap();
    let resolve_lyrics =
        request(json!({"op":"resolveLyrics","handle":handle,"assetId":asset["id"]}));
    std::fs::write(file.with_extension("LrC"), "[00:01.00]原目录歌词").unwrap();
    let lyric = owner.command(resolve_lyrics.clone()).unwrap();
    assert_eq!(lyric["trackId"], asset["trackId"]);
    assert_eq!(lyric["lyrics"]["source"], "sidecar");
    assert_eq!(lyric["lyrics"]["parsedLines"][0]["lrc"], "原目录歌词");
    assert_eq!(resolved["trackId"], asset["trackId"]);
    let uri = reqwest::Url::parse(resolved["uri"].as_str().unwrap()).unwrap();
    assert_eq!(uri.scheme(), "file");
    assert_eq!(uri.to_file_path().unwrap().canonicalize().unwrap(), file);
    assert!(uri.as_str().contains("%23"));
    assert_eq!(
        owner
            .command(request(
                json!({"op":"resolveAsset","handle":handle,"assetId":"unknown"})
            ))
            .unwrap_err(),
        "local_library_asset_missing"
    );
    std::fs::remove_file(&file).unwrap();
    assert_eq!(
        owner.command(resolve_artwork).unwrap_err(),
        "local_library_asset_file_missing"
    );
    assert_eq!(
        owner.command(resolve_lyrics.clone()).unwrap_err(),
        "local_library_asset_file_missing"
    );
    assert_eq!(
        owner.command(resolve.clone()).unwrap_err(),
        "local_library_asset_file_missing"
    );
    std::fs::create_dir(&file).unwrap();
    assert_eq!(
        owner.command(resolve.clone()).unwrap_err(),
        "local_library_asset_not_file"
    );
    owner
        .command(action(
            &handle,
            json!({"op":"setSourceAvailability","source":source,
        "generation":started["generation"],"availability":"offline"}),
        ))
        .unwrap();
    assert_eq!(
        owner.command(resolve).unwrap_err(),
        "local_library_source_unavailable"
    );
    assert_eq!(
        owner.command(resolve_lyrics).unwrap_err(),
        "local_library_source_unavailable"
    );
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .asset(asset["id"].as_str().unwrap())
            .unwrap()
            .available
    );
}

#[test]
fn resolve_asset_rejects_outside_and_parent_paths_before_file_access() {
    let db = tempfile::tempdir().unwrap();
    let media = tempfile::tempdir().unwrap();
    let mut owner = Owner::default();
    let handle = open(&mut owner, db.path());
    let source = owner
        .command(action(
            &handle,
            json!({"op":"registerSource",
        "label":"Music","kind":"directory","grantRef":"fixture"}),
        ))
        .unwrap()["id"]
        .clone();
    owner
        .command(action(
            &handle,
            json!({"op":"setSourceAvailability","source":source,
        "generation":"0","availability":"available"}),
        ))
        .unwrap();
    let generation = owner
        .command(action(&handle, json!({"op":"startScan","source":source})))
        .unwrap()["generation"]
        .clone();
    let root = media.path().canonicalize().unwrap();
    owner
        .command(action(
            &handle,
            json!({"op":"commitBatch","source":source,
        "generation":generation,"sequence":"0","complete":true,"observations":[
        {"locator":db.path().join("outside.flac"),"size":1},
        {"locator":root.join("..").join("outside.flac"),"size":1}]}),
        ))
        .unwrap();
    owner
        .command(request(
            json!({"op":"directoryBind","handle":handle,"source":source,
        "generation":generation,"grantRef":"fixture","directory":media.path()}),
        ))
        .unwrap();
    let assets = owner
        .command(action(
            &handle,
            json!({"op":"page","source":source,"limit":10}),
        ))
        .unwrap();
    for asset in assets.as_array().unwrap() {
        assert_eq!(
            owner
                .command(request(json!({"op":"resolveAsset","handle":handle,
            "assetId":asset["id"]})))
                .unwrap_err(),
            "local_library_asset_outside_root"
        );
    }
}

#[test]
fn all_metadata_page_protocol_preserves_cross_source_cursor_and_validation() {
    let dir = tempfile::tempdir().unwrap();
    let mut owner = Owner::default();
    let handle = open(&mut owner, dir.path());
    for locator in ["first needle.flac", "second needle.flac"] {
        let source = owner
            .command(action(&handle, json!({"op":"createSource"})))
            .unwrap()["sourceId"]
            .as_str()
            .unwrap()
            .to_owned();
        let generation = owner
            .command(action(&handle, json!({"op":"startScan","source":source})))
            .unwrap()["generation"]
            .clone();
        owner.command(action(&handle, json!({"op":"commitBatch","source":source,"generation":generation,
            "sequence":"0","observations":[{"locator":locator,"size":1,"modifiedMs":null}],"complete":true}))).unwrap();
    }
    let first = owner
        .command(action(
            &handle,
            json!({"op":"allMetadataPage","query":"needle","limit":1}),
        ))
        .unwrap();
    assert_eq!(first.as_array().unwrap().len(), 1);
    let second = owner.command(action(&handle, json!({"op":"allMetadataPage","query":"needle","afterId":first[0]["asset"]["id"],"limit":1}))).unwrap();
    assert_eq!(second.as_array().unwrap().len(), 1);
    assert_ne!(
        first[0]["asset"]["sourceId"],
        second[0]["asset"]["sourceId"]
    );
    for invalid in [
        json!({"op":"allMetadataPage","limit":257}),
        json!({"op":"allMetadataPage","query":"","limit":1}),
        json!({"op":"allMetadataPage","limit":1,"source":"unexpected"}),
    ] {
        assert!(owner.command(action(&handle, invalid)).is_err());
    }
}

// Tags must be searchable before any playback resolver is invoked.
fn tagged_scan_fixture() -> (
    tempfile::TempDir,
    tempfile::TempDir,
    Owner,
    String,
    String,
    Value,
) {
    use lofty::{
        config::WriteOptions,
        prelude::{Accessor, TagExt},
        tag::{Tag, TagType},
    };
    let db = tempfile::tempdir().unwrap();
    let media = tempfile::tempdir().unwrap();
    let file = media.path().join("original.flac");
    std::fs::write(&file, include_bytes!("../../tests/tag_fixtures/tone.flac")).unwrap();
    let mut tag = Tag::new(TagType::VorbisComments);
    tag.set_title("Before playback".into());
    tag.set_artist("Local Artist".into());
    tag.set_album("Original Album".into());
    tag.save_to_path(&file, WriteOptions::default()).unwrap();
    let mut owner = Owner::default();
    let handle = open(&mut owner, db.path());
    let source = owner
        .command(action(
            &handle,
            json!({"op":"registerSource",
        "label":"Music","kind":"directory","grantRef":"fixture"}),
        ))
        .unwrap()["id"]
        .as_str()
        .unwrap()
        .to_owned();
    owner
        .command(action(
            &handle,
            json!({"op":"setSourceAvailability","source":source,
        "generation":"0","availability":"available"}),
        ))
        .unwrap();
    let bound = owner
        .command(request(json!({"op":"directoryBind","handle":handle,
        "source":source,"generation":"1","grantRef":"fixture","directory":media.path()})))
        .unwrap();
    let start = owner
        .command(request(json!({"op":"directoryStart","handle":handle,
        "source":source,"directory":bound["directory"]})))
        .unwrap();
    loop {
        let sequence = owner.scan.as_ref().unwrap().next.to_string();
        let result = owner
            .command(request(json!({"op":"directoryStep","handle":handle,
            "session":start["session"],"sequence":sequence,"budget":128})))
            .unwrap();
        if result["enriching"] == true {
            break;
        }
    }
    (db, media, owner, handle, source, start)
}
fn next_tag_step(owner: &Owner, handle: &str, start: &Value) -> Value {
    request(
        json!({"op":"directoryStep","handle":handle,"session":start["session"],
        "sequence":owner.scan.as_ref().unwrap().next.to_string(),"budget":128}),
    )
}
#[test]
fn directory_enrichment_indexes_original_tags_before_playback_and_replays_once() {
    let (db, media, mut owner, handle, source, start) = tagged_scan_fixture();
    let original = std::fs::read(media.path().join("original.flac")).unwrap();
    let page = || json!({"op":"metadataPage","source":source,"limit":10});
    assert!(owner.command(action(&handle, page())).unwrap()[0]["metadata"].is_null());
    assert_eq!(
        owner
            .library(&handle)
            .unwrap()
            .page(&source, None, 10)
            .unwrap()
            .len(),
        1
    );
    let step = next_tag_step(&owner, &handle, &start);
    let response = owner.command(step.clone()).unwrap();
    assert_eq!(response["complete"], false);
    assert_eq!(response["imported"], 0);
    let first = owner.command(action(&handle, page())).unwrap();
    assert_eq!(first[0]["metadata"]["title"], "Before playback");
    assert_eq!(first[0]["metadata"]["artists"][0], "Local Artist");
    assert_eq!(owner.command(step).unwrap(), response);
    assert_eq!(owner.command(action(&handle, page())).unwrap(), first);
    let search = owner
        .command(action(
            &handle,
            json!({"op":"search","source":source,
        "query":"Before playback","limit":10}),
        ))
        .unwrap();
    assert_eq!(search.as_array().unwrap().len(), 1);
    let artists = owner
        .command(action(
            &handle,
            json!({"op":"artistsPage","source":source,"limit":10}),
        ))
        .unwrap();
    assert_eq!(artists.as_array().unwrap().len(), 1);
    let albums = owner
        .command(action(
            &handle,
            json!({"op":"albumGroupsPage","source":source,"limit":10}),
        ))
        .unwrap();
    assert_eq!(albums.as_array().unwrap().len(), 1);
    let done = next_tag_step(&owner, &handle, &start);
    assert_eq!(owner.command(done.clone()).unwrap()["complete"], true);
    assert_eq!(owner.command(done).unwrap()["complete"], true);
    assert_eq!(
        std::fs::read(media.path().join("original.flac")).unwrap(),
        original
    );
    assert!(!db.path().join("artwork").exists());
}
#[test]
fn directory_enrichment_sql_failure_retries_without_advancing_or_losing_tags() {
    let (db, _media, mut owner, handle, source, start) = tagged_scan_fixture();
    let writer = rusqlite::Connection::open(db.path().join("local_library.db")).unwrap();
    writer.execute_batch("CREATE TRIGGER deny_tags BEFORE INSERT ON track_metadata BEGIN SELECT RAISE(ABORT,'fixture'); END;").unwrap();
    let step = next_tag_step(&owner, &handle, &start);
    assert_eq!(
        owner.command(step.clone()).unwrap_err(),
        "local_library_metadata_write_failed"
    );
    assert!(owner.scan.as_ref().unwrap().metadata_cursor.is_none());
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .metadata_page(&source, None, 1)
            .unwrap()[0]
            .metadata
            .is_none()
    );
    writer.execute_batch("DROP TRIGGER deny_tags;").unwrap();
    owner.command(step).unwrap();
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .metadata_page(&source, None, 1)
            .unwrap()[0]
            .metadata
            .is_some()
    );
}
#[test]
fn directory_enrichment_release_and_source_loss_prevent_late_writes() {
    let (_db, _media, mut owner, handle, source, start) = tagged_scan_fixture();
    let step = next_tag_step(&owner, &handle, &start);
    owner
        .command(action(
            &handle,
            json!({"op":"setSourceAvailability","source":source,
        "generation":start["generation"],"availability":"offline"}),
        ))
        .unwrap();
    assert!(owner.command(step.clone()).is_err());
    assert!(
        owner
            .library(&handle)
            .unwrap()
            .metadata_page(&source, None, 1)
            .unwrap()[0]
            .metadata
            .is_none()
    );
    owner
        .command(request(
            json!({"op":"directoryRelease","handle":handle,"session":start["session"]}),
        ))
        .unwrap();
    assert_eq!(
        owner.command(step).unwrap_err(),
        "local_library_scan_not_open"
    );
}

#[test]
fn real_directory_tags_produce_one_album_and_full_playback_candidate_before_playback() {
    let (_db, media, mut owner, handle, source, first_scan) = tagged_scan_fixture();
    owner
        .command(request(
            json!({"op":"directoryRelease","handle":handle,"session":first_scan["session"]}),
        ))
        .unwrap();
    std::fs::copy(
        media.path().join("original.flac"),
        media.path().join("second.flac"),
    )
    .unwrap();
    let root = owner.roots.get(&source).unwrap().directory.clone();
    let scan = owner
        .command(request(
            json!({"op":"directoryStart","handle":handle,"source":source,"directory":root}),
        ))
        .unwrap();
    loop {
        let step = next_tag_step(&owner, &handle, &scan);
        if owner.command(step).unwrap()["complete"] == true {
            break;
        }
    }
    let groups = owner
        .command(action(
            &handle,
            json!({"op":"albumGroupsPage","source":source,"limit":10}),
        ))
        .unwrap();
    assert_eq!(groups.as_array().unwrap().len(), 1);
    assert_eq!(groups[0]["trackCount"], 2);
    assert_eq!(groups[0]["candidate"]["kind"], "directory");
    assert_eq!(groups[0]["displayAlbum"], "Original Album");
    assert_eq!(groups[0]["displayAlbumArtists"], json!([]));
    let members = owner
        .command(action(
            &handle,
            json!({"op":"albumGroupTracks","source":source,"key":groups[0]["key"],"limit":10}),
        ))
        .unwrap();
    assert_eq!(members.as_array().unwrap().len(), 2);
    assert_ne!(members[0]["asset"]["id"], members[1]["asset"]["id"]);
    let queue = owner
        .command(action(
            &handle,
            json!({"op":"albumPlayback","source":source,"key":groups[0]["key"]}),
        ))
        .unwrap();
    assert_eq!(queue["tracks"].as_array().unwrap().len(), 2);
    assert_eq!(queue["skipped"], 0);
    // The native command projects a queue; it neither installs nor copies audio.
    assert_eq!(
        std::fs::read(media.path().join("original.flac")).unwrap(),
        std::fs::read(media.path().join("second.flac")).unwrap()
    );
}
