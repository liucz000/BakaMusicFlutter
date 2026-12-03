use super::*;

fn online(id: Value) -> Value {
    json!({"providerId":"plugin","kind":"music","id":id,"title":"Song"})
}

fn record(queue: &mut Queues, track: &Value, quality: &str) -> Value {
    queue
        .command(&json!({"command":"qualityRecord","track":track,"quality":quality}))
        .unwrap()
}

fn apply_writes(input: &mut Value, persisted: &Value) {
    for write in persisted["writes"].as_array().unwrap() {
        let field = match write["key"].as_str().unwrap() {
            LOCAL_KEY => "local",
            ONLINE_KEY => "online",
            OWNER_KEY => "owner",
            LOCAL_PROGRESS_KEY => "localProgress",
            ONLINE_PROGRESS_KEY => "onlineProgress",
            _ => panic!("unexpected storage key"),
        };
        input[field] = write["encoded"].clone();
    }
}

#[test]
fn quality_record_requires_exact_online_selection_and_known_actual_quality() {
    let selected = online(json!(1));
    let mut q = Queues::default();
    q.command(&json!({"command":"replace","tracks":[selected, online(json!("1"))]}))
        .unwrap();
    for quality in [
        "master",
        "atmos_pro",
        "atmos_plus",
        "atmos",
        "dolby",
        "dts",
        "vinyl",
        "hires",
        "flac24bit",
        "flac",
        "320k",
        "192k",
        "128k",
        "96k",
    ] {
        let state = record(&mut q, &selected, quality);
        assert_eq!(state["lastPlayedQuality"], quality);
        assert_eq!(state["action"], "none");
    }
    let before = q.command(&json!({"command":"snapshot"})).unwrap();
    let mut other_provider = selected.clone();
    other_provider["providerId"] = json!("other");
    let mut other_kind = selected.clone();
    other_kind["kind"] = json!("album");
    for command in [
        json!({"command":"qualityRecord","track":online(json!("1")),"quality":"flac"}),
        json!({"command":"qualityRecord","track":other_provider,"quality":"flac"}),
        json!({"command":"qualityRecord","track":other_kind,"quality":"flac"}),
        json!({"command":"qualityRecord","track":selected,"quality":"unknown"}),
        json!({"command":"qualityRecord","track":selected,"quality":null}),
        json!({"command":"qualityRecord","track":selected,"quality":32}),
    ] {
        assert!(q.command(&command).is_err());
        assert_eq!(q.command(&json!({"command":"snapshot"})).unwrap(), before);
    }
    assert!(
        q.command(&json!({"command":"play","index":1})).unwrap()["lastPlayedQuality"].is_null()
    );
    // A failed attempt on the new song cannot relabel it with the old quality.
    assert!(
        q.command(&json!({"command":"qualityRecord","track":selected,"quality":"flac"}))
            .is_err()
    );
    assert_eq!(
        q.command(&json!({"command":"play","index":0})).unwrap()["lastPlayedQuality"],
        "96k"
    );
    q.command(&json!({"command":"clear"})).unwrap();
    assert!(q.command(&json!({"command":"snapshot"})).unwrap()["lastPlayedQuality"].is_null());
    let local = json!({"providerId":"__local_library__","kind":"music","id":"a","assetId":"a"});
    q.command(&json!({"command":"replace","tracks":[local]}))
        .unwrap();
    assert!(
        q.command(&json!({"command":"qualityRecord","track":local,"quality":"flac"}))
            .is_err()
    );
}

#[test]
fn quality_survives_metadata_order_changes_and_provider_identity_migration() {
    let track = online(json!(1));
    let mut q = Queues::default();
    q.command(&json!({"command":"replace","tracks":[track,online(json!(2))]}))
        .unwrap();
    record(&mut q, &track, "flac24bit");
    let mut enriched = track.clone();
    enriched["title"] = json!("Updated");
    enriched["quality"] = json!("320k");
    enriched["lastPlayedQuality"] = json!("master");
    for command in [
        json!({"command":"updateTrack","track":enriched}),
        json!({"command":"selectTrack","track":enriched}),
        json!({"command":"move","index":0,"to":1}),
        json!({"command":"shuffle","enabled":true}),
        json!({"command":"repeat","mode":"one"}),
        json!({"command":"migrateProviderIdentities","aliases":{"plugin":"cc.baka.qq"}}),
    ] {
        assert_eq!(
            q.command(&command).unwrap()["lastPlayedQuality"],
            "flac24bit"
        );
    }
    let persisted = q
        .command(&json!({"command":"queuePersist","key":ONLINE_KEY,"positionMs":45}))
        .unwrap();
    let bytes = &persisted["writes"][0]["encoded"];
    let durable: Value = serde_json::from_str(bytes.as_str().unwrap()).unwrap();
    assert_eq!(
        durable["lastPlaybackQuality"],
        json!({"providerId":"cc.baka.qq","kind":"music","id":1,"quality":"flac24bit"})
    );
    let mut restarted = Queues::default();
    let state = restarted
        .command_checked(&json!({"command":"queueRestore","stored":bytes}), false)
        .unwrap();
    assert_eq!(state["lastPlayedQuality"], "flac24bit");
    assert_eq!(state["action"], "none");
}

#[test]
fn malformed_optional_quality_never_invalidates_legacy_or_current_queue() {
    for version in [1, 2] {
        for invalid in [
            Value::Null,
            json!("flac"),
            json!({}),
            json!({"providerId":"plugin","kind":"music","id":1,"quality":"bad"}),
            json!({"providerId":"plugin","kind":"music","id":"1","quality":"flac"}),
            json!({"providerId":"__local_library__","kind":"music","id":"a","quality":"flac"}),
        ] {
            let saved = json!({"version":version,"queue":[online(json!(1))],"index":0,"positionMs":99,"lastPlaybackQuality":invalid}).to_string();
            let mut q = Queues::default();
            let state = q
                .command(&json!({"command":"queueRestore","stored":saved}))
                .unwrap();
            assert_eq!(state["tracks"][0]["id"], 1);
            assert_eq!(state["resumePositionMs"], 99);
            assert!(state["lastPlayedQuality"].is_null());
        }
    }
    let mut q = Queues::default();
    let legacy = json!({"version":2,"queue":[online(json!(1))],"index":0}).to_string();
    let state = q
        .command(&json!({"command":"queueRestore","stored":legacy}))
        .unwrap();
    assert!(state["lastPlayedQuality"].is_null());
}

#[test]
fn quality_is_durable_across_full_progress_checkpoints_and_workspace_drafts() {
    let track = online(json!(1));
    let local = json!({"providerId":"__local_library__","kind":"music","id":"a","assetId":"a"});
    let mut input = json!({"command":"workspaceRestore","version":1,"onlineUnlocked":true});
    let mut q = Queues::default();
    q.command(&input).unwrap();
    q.command(&json!({"command":"replace","tracks":[track]}))
        .unwrap();
    let baseline = q
        .command(&json!({"command":"workspacePersist","positionMs":10}))
        .unwrap();
    apply_writes(&mut input, &baseline);
    q.command(&json!({"command":"workspacePersistAck","checkpoints":baseline["checkpoints"]}))
        .unwrap();
    record(&mut q, &track, "flac");
    let full = q
        .command(&json!({"command":"workspacePersist","positionMs":20}))
        .unwrap();
    assert!(
        full["writes"]
            .as_array()
            .unwrap()
            .iter()
            .any(|write| write["key"] == ONLINE_KEY)
    );
    assert_ne!(full["checkpoints"], baseline["checkpoints"]);
    // An unacknowledged platform write is retried with exactly the same record.
    let retry = q
        .command(&json!({"command":"workspacePersist","positionMs":21}))
        .unwrap();
    assert_eq!(retry["writes"][0], full["writes"][0]);
    apply_writes(&mut input, &full);
    q.command(&json!({"command":"workspacePersistAck","checkpoints":full["checkpoints"]}))
        .unwrap();
    let progress = q
        .command(&json!({"command":"workspacePersist","positionMs":30}))
        .unwrap();
    assert!(
        !progress["writes"]
            .as_array()
            .unwrap()
            .iter()
            .any(|write| write["key"] == ONLINE_KEY)
    );
    apply_writes(&mut input, &progress);
    let mut restarted = Queues::default();
    let state = restarted.command_checked(&input, false).unwrap();
    assert_eq!(state["lastPlayedQuality"], "flac");
    assert_eq!(state["resumePositionMs"], 30);
    assert_eq!(state["action"], "none");
    restarted
        .command(&json!({"command":"replace","tracks":[local]}))
        .unwrap();
    assert!(
        restarted
            .command(&json!({"command":"qualityRecord","track":track,"quality":"master"}))
            .is_err()
    );
    assert!(
        restarted.command(&json!({"command":"snapshot"})).unwrap()["lastPlayedQuality"].is_null()
    );
    assert_eq!(
        restarted
            .command(&json!({"command":"workspaceDraft","workspace":"online"}))
            .unwrap()["lastPlayedQuality"],
        "flac"
    );
    restarted
        .command(&json!({"command":"migrateProviderIdentities","aliases":{"plugin":"cc.baka.qq"}}))
        .unwrap();
    let both = restarted
        .command(&json!({"command":"workspacePersist","positionMs":40}))
        .unwrap();
    apply_writes(&mut input, &both);
    let mut third = Queues::default();
    assert!(third.command_checked(&input, false).unwrap()["lastPlayedQuality"].is_null());
    let online = third
        .command(&json!({"command":"workspaceDraft","workspace":"online"}))
        .unwrap();
    assert_eq!(online["lastPlayedQuality"], "flac");
    assert_eq!(online["tracks"][0]["providerId"], "cc.baka.qq");
}
