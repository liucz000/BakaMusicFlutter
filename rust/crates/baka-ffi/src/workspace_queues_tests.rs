use super::*;

#[test]
#[ignore = "manual queue mutation benchmark; no wall-clock assertions"]
fn queue_mutation_measurement() {
    let tracks: Vec<_> = (0..5000).map(|id| json!({"providerId":"plugin","kind":"music","id":id,"title":format!("Song {id}"),"artwork":"https://example.test/cover"})).collect();
    let mut q = Queues::default();
    q.command(&json!({"command":"workspaceRestore","version":1}))
        .unwrap();
    q.command(&json!({"command":"replace","tracks":tracks}))
        .unwrap();
    for id in 0..4 {
        q.command(&json!({"command":"artwork","providerId":"plugin","kind":"music","id":id,"artwork":"file:///custom.png"})).unwrap();
    }
    for name in ["next", "repeat", "lyricOffset"] {
        let mut times = Vec::new();
        let mut bytes = 0;
        for round in 0..10 {
            let start = std::time::Instant::now();
            for step in 0..30 {
                let result = q.command(&json!({"command":name,"providerId":"plugin","kind":"music","id":0,"offsetMs":step,"compact":true})).unwrap().to_string();
                bytes = result.len();
                std::hint::black_box(result);
            }
            if round >= 3 {
                times.push(start.elapsed());
            }
        }
        times.sort();
        eprintln!(
            "5000 tracks / 4 cover overrides / 30 {name}: median={:?}, response={bytes} bytes",
            times[3]
        );
    }
}

fn local(id: &str) -> Value {
    json!({"providerId":"__local_library__","kind":"music","id":id,"assetId":id,"title":"local"})
}
fn remote(id: Value) -> Value {
    json!({"providerId":"plugin","kind":"music","id":id,"title":"remote"})
}
fn saved(tracks: Vec<Value>, pos: i64) -> Value {
    json!(
        json!({"version":2,"queue":tracks,"index":0,"positionMs":pos,"shuffle":false,"loopMode":"off"})
            .to_string()
    )
}
fn restored() -> Queues {
    let mut queues = Queues::default();
    queues.command(&json!({"command":"workspaceRestore","version":1,"local":saved(vec![local("a")],42),"online":saved(vec![remote(json!(1))],8000)})).unwrap();
    queues
}
#[test]
fn startup_restores_last_playback_owner_and_progress_without_online_permission() {
    for lane in [Lane::Local, Lane::Online] {
        let mut previous = restored();
        previous
            .command(
                &json!({"command":"workspaceActivate","workspace":lane.name(),"positionMs":42}),
            )
            .unwrap();
        let persisted = previous
            .command(&json!({"command":"workspacePersist","positionMs":12345}))
            .unwrap();
        let mut input = json!({"command":"workspaceRestore","version":1,
            "local":saved(vec![local("a")],42),"online":saved(vec![remote(json!(1))],8000),
            "startupWorkspace":if lane == Lane::Local {"online"} else {"local"},
            "onlineUnlocked":true});
        for write in persisted["writes"].as_array().unwrap() {
            let field = match write["key"].as_str().unwrap() {
                LOCAL_KEY => "local",
                ONLINE_KEY => "online",
                OWNER_KEY => "owner",
                LOCAL_PROGRESS_KEY => "localProgress",
                ONLINE_PROGRESS_KEY => "onlineProgress",
                _ => panic!("unexpected queue storage key"),
            };
            input[field] = write["encoded"].clone();
        }
        let mut restarted = Queues::default();
        let state = restarted.command_checked(&input, false).unwrap();
        assert_eq!(state["workspace"], lane.name());
        assert_eq!(state["resumePositionMs"], 12345);
        assert_eq!(state["action"], "none");
        assert_eq!(
            state["tracks"][0],
            if lane == Lane::Local {
                local("a")
            } else {
                remote(json!(1))
            }
        );
        let saved_again = restarted
            .command(&json!({"command":"workspacePersist","positionMs":state["resumePositionMs"]}))
            .unwrap();
        let active = saved_again["writes"]
            .as_array()
            .unwrap()
            .iter()
            .find(|write| {
                write["key"]
                    == if lane == Lane::Local {
                        LOCAL_PROGRESS_KEY
                    } else {
                        ONLINE_PROGRESS_KEY
                    }
            })
            .unwrap();
        assert_eq!(
            serde_json::from_str::<Value>(active["encoded"].as_str().unwrap()).unwrap()["positionMs"],
            12345
        );
    }
}

#[test]
fn legacy_or_corrupt_owner_uses_startup_target_and_locked_entry_stays_local() {
    for owner in [
        Value::Null,
        json!(false),
        json!("broken"),
        json!(json!({"version":2,"workspace":"online"}).to_string()),
    ] {
        for unlocked in [false, true] {
            let mut queues = Queues::default();
            let state = queues
                .command_checked(
                    &json!({"command":"workspaceRestore","version":1,
                "local":saved(vec![local("a")],42),"online":saved(vec![remote(json!(1))],8000),
                "startupWorkspace":"online","onlineUnlocked":unlocked,"owner":owner}),
                    false,
                )
                .unwrap();
            assert_eq!(
                state["workspace"],
                if unlocked { "online" } else { "local" }
            );
            assert_eq!(state["resumePositionMs"], if unlocked { 8000 } else { 42 });
            assert_eq!(state["action"], "none");
        }
    }
    let mut queues = Queues::default();
    let state = queues
        .command(&json!({"command":"workspaceRestore","version":1,
        "local":saved(vec![local("a")],42),"online":saved(vec![remote(json!(1))],8000),
        "startupWorkspace":"local","onlineUnlocked":false,
        "owner":json!({"version":1,"workspace":"online"}).to_string()}))
        .unwrap();
    assert_eq!(state["workspace"], "local");
    assert_eq!(state["resumePositionMs"], 42);
    assert_eq!(
        queues
            .command(&json!({"command":"workspaceDraft","workspace":"online"}))
            .unwrap()["tracks"],
        json!([remote(json!(1))])
    );
}

#[test]
fn draft_adoption_is_explicit_and_saves_to_original_source_namespace() {
    let mut q = restored();
    let local_state = q.command(&json!({"command":"snapshot"})).unwrap();
    assert_eq!(local_state["tracks"][0], local("a"));
    let selected = q
        .command(&json!({"command":"selectTrack","track":remote(json!(1)),"positionMs":2000}))
        .unwrap();
    assert_eq!(selected["tracks"][0], remote(json!(1)));
    assert_eq!(selected["action"], "play");
    assert_eq!(selected["workspace"], "online");
    let writes = q
        .command(&json!({"command":"workspacePersist","positionMs":9000}))
        .unwrap();
    let local_write = writes["writes"]
        .as_array()
        .unwrap()
        .iter()
        .find(|v| v["key"] == LOCAL_KEY)
        .unwrap();
    assert_eq!(
        serde_json::from_str::<Value>(local_write["encoded"].as_str().unwrap()).unwrap()["positionMs"],
        2000
    );
    let online = writes["writes"]
        .as_array()
        .unwrap()
        .iter()
        .find(|v| v["key"] == ONLINE_KEY)
        .unwrap();
    let state: Value = serde_json::from_str(online["encoded"].as_str().unwrap()).unwrap();
    assert_eq!(state["queue"][0]["id"], 1);
    assert_eq!(state["positionMs"], 9000);
    let resumed = q
        .command(&json!({"command":"workspaceActivate","workspace":"local","positionMs":9100}))
        .unwrap();
    assert_eq!(resumed["resumePositionMs"], 2000);
    assert_eq!(resumed["tracks"][0], local("a"));
    let writes = q
        .command(&json!({"command":"workspacePersist","positionMs":2100}))
        .unwrap();
    let online = writes["writes"]
        .as_array()
        .unwrap()
        .iter()
        .find(|v| v["key"] == ONLINE_PROGRESS_KEY)
        .unwrap();
    assert_eq!(
        serde_json::from_str::<Value>(online["encoded"].as_str().unwrap()).unwrap()["positionMs"],
        9100
    );
}
#[test]
fn editing_another_draft_does_not_replace_audio_or_copy_tracks_across_lanes() {
    let mut q = restored();
    let unchanged = q
        .command(&json!({"command":"insert","track":remote(json!("2")),"positionMs":300}))
        .unwrap();
    assert_eq!(unchanged["tracks"], json!([local("a")]));
    assert_eq!(unchanged["action"], "none");
    let online = q
        .command(&json!({"command":"workspaceDraft","workspace":"online"}))
        .unwrap();
    assert_eq!(online["tracks"].as_array().unwrap().len(), 2);
    assert_eq!(online["tracks"][1]["id"], "2");
    assert_eq!(
        q.command(&json!({"command":"snapshot"})).unwrap()["tracks"],
        unchanged["tracks"]
    );
}
#[test]
fn corrupt_local_storage_is_preserved_and_cannot_adopt_online_as_local() {
    let mut q = Queues::default();
    q.command(&json!({"command":"workspaceRestore","version":1,"local":saved(vec![remote(json!(9))],0),"online":"invalid"})).unwrap();
    assert_eq!(
        q.command(&json!({"command":"workspacePersist","positionMs":0}))
            .unwrap()["writes"],
        json!([{"key":OWNER_KEY,"encoded":json!({"version":1,"workspace":"local"}).to_string()}])
    );
    assert!(
        q.command(&json!({"command":"workspaceActivate","workspace":"online"}))
            .is_err()
    );
    q.command(&json!({"command":"replace","tracks":[local("new")],"positionMs":0}))
        .unwrap();
    let writes = q
        .command(&json!({"command":"workspacePersist","positionMs":100}))
        .unwrap();
    assert_eq!(writes["writes"].as_array().unwrap().len(), 3);
    assert_eq!(writes["writes"][0]["key"], LOCAL_KEY);
}
#[test]
fn invalid_mutation_is_atomic_and_scalar_identity_remains_distinct() {
    let mut q = restored();
    let before = q.command(&json!({"command":"snapshot"})).unwrap();
    assert!(q.command(&json!({"command":"replace","tracks":[{"providerId":"__local_library__","kind":"music","id":"bad"}]})).is_err());
    assert_eq!(before, q.command(&json!({"command":"snapshot"})).unwrap());
    q.command(&json!({"command":"selectTrack","track":remote(json!("1")),"positionMs":0}))
        .unwrap();
    let online = q.command(&json!({"command":"snapshot"})).unwrap();
    assert_eq!(online["tracks"].as_array().unwrap().len(), 2);
    assert_eq!(online["tracks"][0]["id"], 1);
    assert_eq!(online["tracks"][1]["id"], "1");
    assert!(
        q.command(&json!({"command":"restoreLocal","tracks":[]}))
            .is_err()
    );
}

#[test]
fn empty_draft_and_denied_online_selection_preserve_current_queue() {
    let mut q = Queues::default();
    q.command(&json!({"command":"workspaceRestore","version":1,"local":saved(vec![local("a")],42),"online":null})).unwrap();
    let before = q.command(&json!({"command":"snapshot"})).unwrap();
    assert_eq!(
        q.command(&json!({"command":"workspaceActivate","workspace":"online"}))
            .unwrap(),
        before
    );
    for command in [
        json!({"command":"selectTrack","track":remote(json!(1))}),
        json!({"command":"replace","tracks":[remote(json!(1))]}),
    ] {
        assert_eq!(
            q.command_checked(&command, false).unwrap_err(),
            "workspace_network_disabled"
        );
        assert_eq!(q.command(&json!({"command":"snapshot"})).unwrap(), before);
    }
    q.command(&json!({"command":"selectTrack","track":remote(json!(1))}))
        .unwrap();
    let online = q.command(&json!({"command":"snapshot"})).unwrap();
    assert!(
        q.command_checked(&json!({"command":"play","index":0}), false)
            .is_err()
    );
    assert_eq!(q.command(&json!({"command":"snapshot"})).unwrap(), online);
    // Local adoption is always available, including when online capability is closed.
    assert_eq!(
        q.command_checked(
            &json!({"command":"workspaceActivate","workspace":"local"}),
            false
        )
        .unwrap()["workspace"],
        "local"
    );
}

#[test]
fn local_item_in_legacy_online_draft_can_play_without_retargeting_the_draft() {
    let mut q = Queues::default();
    q.command(&json!({"command":"workspaceRestore","version":1,"local":null,"online":saved(vec![remote(json!(1)),local("legacy-local")],10)})).unwrap();
    q.command(&json!({"command":"workspaceActivate","workspace":"online"}))
        .unwrap();
    let played = q
        .command_checked(&json!({"command":"play","index":1,"positionMs":10}), false)
        .unwrap();
    assert_eq!(played["workspace"], "online");
    let before = q.command(&json!({"command":"snapshot"})).unwrap();
    assert!(
        q.command_checked(&json!({"command":"previous","positionMs":0}), false)
            .is_err()
    );
    assert_eq!(q.command(&json!({"command":"snapshot"})).unwrap(), before);
    let writes = q
        .command(&json!({"command":"workspacePersist","positionMs":20}))
        .unwrap();
    assert_eq!(writes["writes"].as_array().unwrap().len(), 3);
    assert_eq!(writes["writes"][0]["key"], ONLINE_KEY);
}

#[test]
fn cleared_active_draft_saves_only_its_namespace_and_remains_retryable() {
    let mut q = restored();
    assert_eq!(
        q.command(&json!({"command":"clear","positionMs":50}))
            .unwrap()["action"],
        "stop"
    );
    let saved = q
        .command(&json!({"command":"workspacePersist","positionMs":0}))
        .unwrap();
    assert_eq!(saved["writes"].as_array().unwrap().len(), 3);
    assert_eq!(saved["writes"][0]["key"], LOCAL_KEY);
    let state: Value =
        serde_json::from_str(saved["writes"][0]["encoded"].as_str().unwrap()).unwrap();
    assert_eq!(state["queue"], json!([]));
    assert_eq!(state["positionMs"], 0);
    // No acknowledgement is inferred from snapshot capture or a platform write.
    assert_eq!(
        q.command(&json!({"command":"workspacePersist","positionMs":0}))
            .unwrap(),
        saved
    );
    assert_eq!(
        q.command(&json!({"command":"workspaceDraft","workspace":"online"}))
            .unwrap()["tracks"],
        json!([remote(json!(1))])
    );
}

#[test]
fn inactive_editing_preserves_playback_and_does_not_need_online_permission() {
    let mut q = restored();
    q.command_checked(
        &json!({"command":"insert","track":remote(json!(2)),"positionMs":400}),
        false,
    )
    .unwrap();
    let before = q.command(&json!({"command":"snapshot"})).unwrap();
    for command in [
        json!({"command":"move","workspace":"online","index":0,"to":1}),
        json!({"command":"remove","workspace":"online","index":1}),
    ] {
        let state = q.command_checked(&command, false).unwrap();
        assert_eq!(state["action"], "none");
        assert_eq!(state["tracks"], before["tracks"]);
        assert_eq!(state["workspace"], "local");
    }
    let draft = q
        .command(&json!({"command":"workspaceDraft","workspace":"online"}))
        .unwrap();
    assert_eq!(draft["tracks"], json!([remote(json!(2))]));
    assert_eq!(draft["workspace"], "online");
    let state = q
        .command_checked(&json!({"command":"clear","workspace":"online"}), false)
        .unwrap();
    assert_eq!(state["tracks"], before["tracks"]);
    assert_eq!(state["action"], "none");
    assert_eq!(
        q.command(&json!({"command":"workspaceDraft","workspace":"online"}))
            .unwrap()["tracks"],
        json!([])
    );
}
#[test]
fn explicit_draft_row_adoption_selects_index_and_resets_that_track_position() {
    let mut q = restored();
    q.command(&json!({"command":"insert","track":remote(json!(2))}))
        .unwrap();
    let before = q.command(&json!({"command":"snapshot"})).unwrap();
    assert!(
        q.command(&json!({"command":"workspaceActivate","workspace":"online","index":99}))
            .is_err()
    );
    assert_eq!(q.command(&json!({"command":"snapshot"})).unwrap(), before);
    let state = q
        .command(
            &json!({"command":"workspaceActivate","workspace":"online","index":1,"positionMs":250}),
        )
        .unwrap();
    assert_eq!(state["index"], 1);
    assert_eq!(state["resumePositionMs"], 0);
    assert_eq!(state["workspace"], "online");
    assert_eq!(
        q.command(&json!({"command":"workspaceActivate","workspace":"local"}))
            .unwrap()["resumePositionMs"],
        250
    );
}
#[test]
fn insertion_receipt_identifies_actual_target_and_saved_draft() {
    let mut q = restored();
    let inactive = q
        .command_checked(&json!({"command":"insert","track":remote(json!(3))}), false)
        .unwrap();
    assert_eq!(inactive["queuedIntoDraft"], true);
    assert_eq!(inactive["queuedWorkspace"], "online");
    assert_eq!(inactive["workspace"], "local");
    let active = q
        .command(&json!({"command":"insert","track":local("b")}))
        .unwrap();
    assert_eq!(active["queuedIntoDraft"], false);
    assert_eq!(active["queuedWorkspace"], "local");
}

#[test]
fn stale_row_identity_cannot_adopt_remove_or_reorder_another_track() {
    let mut q = restored();
    q.command(&json!({"command":"insert","track":remote(json!(2))}))
        .unwrap();
    let before = q
        .command(&json!({"command":"workspaceDraft","workspace":"online"}))
        .unwrap();
    for command in [
        json!({"command":"workspaceActivate","workspace":"online","index":0,"expectedTrack":remote(json!("1"))}),
        json!({"command":"remove","workspace":"online","index":0,"expectedTrack":remote(json!(2))}),
        json!({"command":"move","workspace":"online","index":0,"to":1,"expectedTrack":remote(json!(2))}),
    ] {
        assert_eq!(
            q.command(&command).unwrap_err(),
            "queue_draft_selection_expired"
        );
        assert_eq!(
            q.command(&json!({"command":"workspaceDraft","workspace":"online"}))
                .unwrap(),
            before
        );
        assert_eq!(
            q.command(&json!({"command":"snapshot"})).unwrap()["workspace"],
            "local"
        );
    }
}

#[test]
fn completion_retains_both_drafts_and_stops_the_active_local_song() {
    let mut q = restored();
    let before = q.command(&json!({"command":"snapshot"})).unwrap();
    let online_before = q
        .command(&json!({"command":"workspaceDraft","workspace":"online"}))
        .unwrap();
    let ended = q
        .command_checked(&json!({"command":"ended","positionMs":60_000}), false)
        .unwrap();
    assert_eq!(ended["action"], "stop");
    assert_eq!(ended["resumePositionMs"], 0);
    assert_eq!(ended["workspace"], "local");
    let after = q.command(&json!({"command":"snapshot"})).unwrap();
    assert_eq!(after["tracks"], before["tracks"]);
    assert_eq!(after["index"], before["index"]);
    let online_after = q
        .command(&json!({"command":"workspaceDraft","workspace":"online"}))
        .unwrap();
    assert_eq!(online_after, online_before);
    assert_eq!(online_after["tracks"], json!([remote(json!(1))]));
    let replay = q
        .command_checked(&json!({"command":"next"}), false)
        .unwrap();
    assert_eq!(replay["action"], "play");
    assert_eq!(replay["workspace"], "local");
    assert_eq!(
        q.command(&json!({"command":"snapshot"})).unwrap()["tracks"],
        before["tracks"]
    );
}
#[test]
fn large_queue_periodic_progress_is_bounded_and_restores_latest_position() {
    let mut queues = Queues::default();
    queues
        .command(&json!({"command":"workspaceRestore","version":1}))
        .unwrap();
    let tracks: Vec<_> = (0..5000).map(|index| json!({"providerId":"test","kind":"music","id":index,"title":format!("Song {index}"),"artwork":"https://example.test/cover"})).collect();
    queues
        .command(&json!({"command":"replace","tracks":tracks}))
        .unwrap();
    let mut storage = json!({});
    for position in 0..30 {
        let result = queues
            .command(&json!({"command":"workspacePersist","positionMs":position}))
            .unwrap();
        if position > 0 {
            assert!(result.to_string().len() < 512);
            assert!(
                !result["writes"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .any(|w| w["key"] == ONLINE_KEY)
            );
        }
        apply_writes(&mut storage, &result);
        acknowledge(&mut queues, &result);
    }
    let mut restarted = Queues::default();
    storage["command"] = json!("workspaceRestore");
    storage["version"] = json!(1);
    storage["onlineUnlocked"] = json!(true);
    let state = restarted.command(&storage).unwrap();
    assert_eq!(state["tracks"], json!(tracks));
    assert_eq!(state["resumePositionMs"], 29);
}

fn apply_writes(storage: &mut Value, snapshot: &Value) {
    for write in snapshot["writes"].as_array().unwrap() {
        let field = match write["key"].as_str().unwrap() {
            LOCAL_KEY => "local",
            ONLINE_KEY => "online",
            LOCAL_PROGRESS_KEY => "localProgress",
            ONLINE_PROGRESS_KEY => "onlineProgress",
            OWNER_KEY => "owner",
            _ => panic!("unexpected storage key"),
        };
        storage[field] = write["encoded"].clone();
    }
}

fn acknowledge(queues: &mut Queues, snapshot: &Value) {
    queues
        .command(&json!({"command":"workspacePersistAck","checkpoints":snapshot["checkpoints"]}))
        .unwrap();
}

#[test]
fn failed_and_partial_writes_retry_checkpoint_and_stale_ack_cannot_drop_new_queue() {
    let mut q = restored();
    let first = q
        .command(&json!({"command":"workspacePersist","positionMs":100}))
        .unwrap();
    let retry = q
        .command(&json!({"command":"workspacePersist","positionMs":200}))
        .unwrap();
    assert_eq!(first["writes"][0], retry["writes"][0]);
    let mut storage = json!({});
    apply_writes(&mut storage, &retry);
    acknowledge(&mut q, &retry);
    q.command(&json!({"command":"replace","tracks":[local("new")]}))
        .unwrap();
    acknowledge(&mut q, &first);
    let changed = q
        .command(&json!({"command":"workspacePersist","positionMs":300}))
        .unwrap();
    assert_eq!(changed["writes"][0]["key"], LOCAL_KEY);
    assert_ne!(changed["checkpoints"][0], first["checkpoints"][0]);

    // Simulate a crash after the new checkpoint write, before its progress write.
    storage["local"] = changed["writes"][0]["encoded"].clone();
    storage["command"] = json!("workspaceRestore");
    storage["version"] = json!(1);
    let state = Queues::default().command(&storage).unwrap();
    assert_eq!(state["tracks"], json!([local("new")]));
    assert_eq!(state["resumePositionMs"], 300);
    // Retry still contains the full replacement until it is acknowledged.
    let retry = q
        .command(&json!({"command":"workspacePersist","positionMs":400}))
        .unwrap();
    assert_eq!(retry["writes"][0], changed["writes"][0]);
    apply_writes(&mut storage, &retry);
    let state = Queues::default().command(&storage).unwrap();
    assert_eq!(state["resumePositionMs"], 400);
}

#[test]
fn malformed_unmatched_or_legacy_progress_falls_back_to_checkpoint() {
    let id = "a".repeat(32);
    let stored =
        json!({"queue":[local("a")],"index":0,"positionMs":42,"checkpointId":id}).to_string();
    for progress in [
        Value::Null,
        json!(false),
        json!("broken"),
        json!(json!({"version":2,"checkpointId":id,"positionMs":900}).to_string()),
        json!(json!({"version":1,"checkpointId":"b".repeat(32),"positionMs":900}).to_string()),
        json!(json!({"version":1,"checkpointId":id,"positionMs":-1}).to_string()),
        json!(json!({"version":1,"checkpointId":id,"positionMs":1.5}).to_string()),
    ] {
        let state = Queues::default().command(&json!({"command":"workspaceRestore","version":1,"local":stored,"localProgress":progress})).unwrap();
        assert_eq!(state["resumePositionMs"], 42);
    }
    let legacy = saved(vec![local("legacy")], 123);
    let state = Queues::default()
        .command(
            &json!({"command":"workspaceRestore","version":1,"local":legacy,
        "localProgress":json!({"version":1,"checkpointId":id,"positionMs":900}).to_string()}),
        )
        .unwrap();
    assert_eq!(state["resumePositionMs"], 123);
}

#[test]
fn acknowledged_drafts_survive_switch_edits_clear_and_restart_independently() {
    let mut q = restored();
    let mut storage = json!({"online":saved(vec![remote(json!(1))],8000)});
    for command in [
        json!({"command":"workspacePersist","positionMs":100}),
        json!({"command":"selectTrack","track":remote(json!(1)),"positionMs":200}),
        json!({"command":"workspacePersist","positionMs":300}),
        json!({"command":"insert","track":local("b"),"positionMs":400}),
        json!({"command":"workspacePersist","positionMs":500}),
        json!({"command":"clear","workspace":"local","positionMs":600}),
        json!({"command":"workspacePersist","positionMs":700}),
    ] {
        let snapshot = q.command(&command).unwrap();
        if command["command"] == "workspacePersist" {
            apply_writes(&mut storage, &snapshot);
            acknowledge(&mut q, &snapshot);
        }
    }
    storage["command"] = json!("workspaceRestore");
    storage["version"] = json!(1);
    storage["onlineUnlocked"] = json!(true);
    let mut restarted = Queues::default();
    let state = restarted.command(&storage).unwrap();
    assert_eq!(state["tracks"], json!([remote(json!(1))]));
    assert_eq!(state["resumePositionMs"], 700);
    assert_eq!(
        restarted
            .command(&json!({"command":"workspaceDraft","workspace":"local"}))
            .unwrap()["tracks"],
        json!([])
    );
}

#[test]
fn standalone_entry_uses_progress_sidecar_and_ignores_stale_ack() {
    for key in [LOCAL_KEY, ONLINE_KEY] {
        let mut q = Queues::default();
        q.command(&json!({"command":"restore","tracks":[remote(json!(1))],"index":0}))
            .unwrap();
        let first = q
            .command(&json!({"command":"queuePersist","key":key,"positionMs":100}))
            .unwrap();
        q.command(&json!({"command":"queuePersistAck","checkpoint":first["checkpoint"]}))
            .unwrap();
        let progress = q
            .command(&json!({"command":"queuePersist","key":key,"positionMs":200}))
            .unwrap();
        assert_eq!(progress["writes"].as_array().unwrap().len(), 1);
        let state = Queues::default().command(&json!({"command":"queueRestore","stored":first["writes"][0]["encoded"],"progress":progress["writes"][0]["encoded"]})).unwrap();
        assert_eq!(state["resumePositionMs"], 200);
        assert_eq!(state["tracks"], json!([remote(json!(1))]));
        q.command(&json!({"command":"clear"})).unwrap();
        q.command(&json!({"command":"queuePersistAck","checkpoint":first["checkpoint"]}))
            .unwrap();
        let empty = q
            .command(&json!({"command":"queuePersist","key":key,"positionMs":0}))
            .unwrap();
        assert_eq!(empty["writes"].as_array().unwrap().len(), 2);
        assert_eq!(
            serde_json::from_str::<Value>(empty["writes"][0]["encoded"].as_str().unwrap()).unwrap()
                ["queue"],
            json!([])
        );
    }
}

#[test]
fn queue_preferences_metadata_and_edits_invalidate_acknowledged_checkpoints() {
    let mut q = restored();
    let mut storage = json!({});
    let first = q
        .command(&json!({"command":"workspacePersist","positionMs":0}))
        .unwrap();
    apply_writes(&mut storage, &first);
    acknowledge(&mut q, &first);
    let mut previous_id = first["checkpoints"][0].clone();
    for command in [
        json!({"command":"lyricOffset","providerId":"__local_library__","kind":"music","id":"a","offsetMs":123}),
        json!({"command":"lyricSource","providerId":"__local_library__","kind":"music","id":"a","source":remote(json!("lyrics"))}),
        json!({"command":"artwork","providerId":"__local_library__","kind":"music","id":"a","artwork":"file:///cover.png"}),
        json!({"command":"artworkReset","providerId":"__local_library__","kind":"music","id":"a"}),
        json!({"command":"shuffle"}),
        json!({"command":"repeat"}),
        json!({"command":"insert","track":local("b")}),
        json!({"command":"move","index":0,"to":1}),
        json!({"command":"remove","index":1}),
    ] {
        q.command(&command).unwrap();
        let snapshot = q
            .command(&json!({"command":"workspacePersist","positionMs":42}))
            .unwrap();
        assert_ne!(snapshot["checkpoints"][0], previous_id);
        previous_id = snapshot["checkpoints"][0].clone();
        assert_eq!(snapshot["writes"][0]["key"], LOCAL_KEY);
        apply_writes(&mut storage, &snapshot);
        acknowledge(&mut q, &snapshot);
        storage["command"] = json!("workspaceRestore");
        storage["version"] = json!(1);
        let state = Queues::default().command(&storage).unwrap();
        let expected = q.command(&json!({"command":"snapshot"})).unwrap();
        for field in [
            "tracks",
            "index",
            "shuffle",
            "loopMode",
            "lyricOffsets",
            "lyricSources",
            "artworkOverrides",
        ] {
            assert_eq!(
                state[field], expected[field],
                "after {command}, field {field}"
            );
        }
        assert_eq!(state["resumePositionMs"], 42);
    }
}

#[test]
#[ignore = "manual native serialization benchmark; no wall-clock assertions"]
fn progress_checkpoint_measurement() {
    let tracks: Vec<_> = (0..5000).map(|id| json!({"providerId":"plugin","kind":"music","id":id,"title":format!("Song {id}"),"artwork":"https://example.test/cover"})).collect();
    let mut q = Queues::default();
    q.command(&json!({"command":"workspaceRestore","version":1}))
        .unwrap();
    q.command(&json!({"command":"replace","tracks":tracks}))
        .unwrap();
    let first = q
        .command(&json!({"command":"workspacePersist","positionMs":0}))
        .unwrap();
    acknowledge(&mut q, &first);
    let mut timings = [Vec::new(), Vec::new()];
    let mut sizes = [0, 0];
    for sample in 0..10 {
        for slot in 0..2 {
            let path = (sample + slot) % 2;
            let start = std::time::Instant::now();
            for position in 0..30 {
                let encoded = if path == 0 {
                    // Previous workspacePersist path: full stored queue in a JSON envelope.
                    json!({"writes":[{"key":ONLINE_KEY,"encoded":q.active.stored(position).unwrap()},
                        {"key":OWNER_KEY,"encoded":json!({"version":1,"workspace":"online"}).to_string()}]}).to_string()
                } else {
                    q.command(&json!({"command":"workspacePersist","positionMs":position}))
                        .unwrap()
                        .to_string()
                };
                sizes[path] = encoded.len();
                std::hint::black_box(encoded);
            }
            if sample >= 3 {
                timings[path].push(start.elapsed());
            }
        }
    }
    for times in &mut timings {
        times.sort();
    }
    eprintln!(
        "5000 tracks / 30 saves: full={:?}, progress={:?}; envelope bytes full={}, progress={}",
        timings[0][3], timings[1][3], sizes[0], sizes[1]
    );
}

#[test]
fn identity_migration_updates_inactive_drafts_and_rejects_stale_checkpoints() {
    let mut q = restored();
    q.command(&json!({"command":"lyricSource","providerId":"__local_library__","kind":"music","id":"a","source":remote(json!("lyric"))})).unwrap();
    let first = q
        .command(&json!({"command":"workspacePersist","positionMs":321}))
        .unwrap();
    acknowledge(&mut q, &first);
    let state = q
        .command_checked(
            &json!({"command":"migrateProviderIdentities","aliases":{"plugin":"cc.baka.qq"}}),
            false,
        )
        .unwrap();
    assert_eq!(state["action"], "none");
    assert_eq!(state["workspace"], "local");
    assert_eq!(state["tracks"][0], local("a"));
    assert_eq!(
        state["lyricSources"][0]["source"]["providerId"],
        "cc.baka.qq"
    );
    let online = q
        .command(&json!({"command":"workspaceDraft","workspace":"online"}))
        .unwrap();
    assert_eq!(online["tracks"][0]["providerId"], "cc.baka.qq");
    assert_eq!(online["tracks"][0]["id"], 1);
    acknowledge(&mut q, &first);
    let migrated = q
        .command(&json!({"command":"workspacePersist","positionMs":321}))
        .unwrap();
    assert_ne!(migrated["checkpoints"][0], first["checkpoints"][0]);
    assert_ne!(migrated["checkpoints"][1], first["checkpoints"][1]);
    let mut storage = json!({});
    apply_writes(&mut storage, &migrated);
    storage["command"] = json!("workspaceRestore");
    storage["version"] = json!(1);
    let mut restarted = Queues::default();
    assert_eq!(
        restarted.command(&storage).unwrap()["resumePositionMs"],
        321
    );
    assert_eq!(restarted.managed.as_ref().unwrap().drafts[1].position, 8000);
    acknowledge(&mut q, &migrated);
    assert_eq!(
        q.command(
            &json!({"command":"migrateProviderIdentities","aliases":{"plugin":"cc.baka.qq"}})
        )
        .unwrap()["identitiesChanged"],
        false
    );
    assert_eq!(
        q.command(&json!({"command":"workspacePersist","positionMs":321}))
            .unwrap()["checkpoints"],
        migrated["checkpoints"]
    );
}

#[test]
fn identity_migration_keeps_unchanged_owner_and_invalidates_legacy_checkpoint() {
    let mut q = restored();
    let first = q
        .command(&json!({"command":"workspacePersist","positionMs":42}))
        .unwrap();
    acknowledge(&mut q, &first);
    q.command(&json!({"command":"migrateProviderIdentities","aliases":{"plugin":"cc.baka.qq"}}))
        .unwrap();
    let writes = q
        .command(&json!({"command":"workspacePersist","positionMs":42}))
        .unwrap();
    assert_eq!(writes["checkpoints"][0], first["checkpoints"][0]);
    assert!(
        writes["writes"]
            .as_array()
            .unwrap()
            .iter()
            .any(|v| v["key"] == ONLINE_KEY)
    );
    assert!(
        !writes["writes"]
            .as_array()
            .unwrap()
            .iter()
            .any(|v| v["key"] == LOCAL_KEY)
    );
    let mut q = Queues::default();
    q.command(&json!({"command":"restore","tracks":[remote(json!(1))]}))
        .unwrap();
    let first = q
        .command(&json!({"command":"queuePersist","key":ONLINE_KEY,"positionMs":55}))
        .unwrap();
    q.command(&json!({"command":"queuePersistAck","checkpoint":first["checkpoint"]}))
        .unwrap();
    q.command(&json!({"command":"migrateProviderIdentities","aliases":{"plugin":"cc.baka.qq"}}))
        .unwrap();
    q.command(&json!({"command":"queuePersistAck","checkpoint":first["checkpoint"]}))
        .unwrap();
    let migrated = q
        .command(&json!({"command":"queuePersist","key":ONLINE_KEY,"positionMs":55}))
        .unwrap();
    assert_ne!(migrated["checkpoint"], first["checkpoint"]);
    let value: Value =
        serde_json::from_str(migrated["writes"][0]["encoded"].as_str().unwrap()).unwrap();
    assert_eq!(value["queue"][0]["providerId"], "cc.baka.qq");
    assert_eq!(value["positionMs"], 55);
}

#[test]
fn legacy_both_drafts_rewrite_canonical_with_original_progress_and_opaque_metadata() {
    for version in [Value::Null, json!(1)] {
        let checkpoint = "0123456789abcdef0123456789abcdef";
        let opaque = json!({"platform":"retired","providerId":"retired","raw":{"id":"opaque"}});
        let mut local_saved = json!({"queue":[{"platform":"__local_library__","raw":{"id":"local-id","assetId":"original-asset","custom":opaque}}],
            "index":0,"positionMs":10,"checkpointId":checkpoint,
            "lyricOffsets":[{"platform":"__local_library__","id":"local-id","offsetMs":-12}],
            "lyricSources":[{"platform":"__local_library__","id":"local-id","source":{"platform":"retired","raw":{"id":7,"custom":opaque}}}],
            "artworkOverrides":[{"platform":"__local_library__","id":"local-id","artwork":"file:///cover.png"}]});
        let mut online_saved = json!({"queue":[{"platform":"retired","raw":{"id":7,"custom":opaque}},
            {"platform":"retired","raw":{"id":"7","custom":opaque}}],"index":1,"positionMs":20,"checkpointId":checkpoint});
        if !version.is_null() {
            local_saved["version"] = version.clone();
            online_saved["version"] = version;
        }
        let progress = json!({"version":1,"checkpointId":checkpoint,"positionMs":987}).to_string();
        let mut queues = Queues::default();
        let state = queues
            .command(
                &json!({"command":"workspaceRestore","version":1,"local":local_saved.to_string(),
            "online":online_saved.to_string(),"localProgress":progress,"onlineProgress":progress}),
            )
            .unwrap();
        assert_eq!(state["resumePositionMs"], 987);
        assert_eq!(state["tracks"][0]["id"], "local-id");
        assert_eq!(state["tracks"][0]["assetId"], "original-asset");
        assert_eq!(state["tracks"][0]["custom"], opaque);
        assert_eq!(state["lyricOffsetMs"], -12);
        assert_eq!(state["lyricSources"][0]["kind"], "music");
        assert_eq!(state["lyricSources"][0]["source"]["custom"], opaque);
        queues
            .command(
                &json!({"command":"workspacePersistAck","checkpoints":[checkpoint,checkpoint]}),
            )
            .unwrap();
        let persisted = queues
            .command(&json!({"command":"workspacePersist","positionMs":987}))
            .unwrap();
        for key in [LOCAL_KEY, ONLINE_KEY] {
            let write = persisted["writes"]
                .as_array()
                .unwrap()
                .iter()
                .find(|v| v["key"] == key)
                .unwrap();
            let value: Value = serde_json::from_str(write["encoded"].as_str().unwrap()).unwrap();
            assert_eq!(value["version"], 2);
            assert_eq!(value["positionMs"], 987);
            assert_ne!(value["checkpointId"], checkpoint);
            assert!(value["queue"][0].get("platform").is_none());
            assert!(value["queue"][0].get("raw").is_none());
            assert_eq!(value["queue"][0]["custom"], opaque);
            if key == ONLINE_KEY {
                assert_eq!(value["queue"][0]["id"], 7);
                assert_eq!(value["queue"][1]["id"], "7");
                assert_eq!(value["index"], 1);
            }
        }
    }
}

#[test]
fn current_queue_rejects_legacy_roots_and_mixed_identity_before_mutation() {
    let mut queue = Queues::default();
    for track in [
        json!({"platform":"old","raw":{"id":7}}),
        json!({"providerId":"old","platform":"old","kind":"music","id":7}),
        json!({"providerId":"old","kind":"album","id":7}),
    ] {
        assert!(
            queue
                .command(&json!({"command":"replace","tracks":[track]}))
                .is_err()
        );
    }
    assert!(
        queue.command(&json!({"command":"snapshot"})).unwrap()["tracks"]
            .as_array()
            .unwrap()
            .is_empty()
    );
}

#[test]
fn selecting_existing_track_adopts_fresh_metadata_and_preserves_order_and_artwork() {
    for managed in [false, true] {
        let mut q = Queues::default();
        if managed {
            q.command(&json!({"command":"workspaceRestore","version":1}))
                .unwrap();
        }
        let first = json!({"providerId":"plugin","kind":"music","id":1,"title":"old","artwork":"old-cover","qualities":{"flac":{"hash":"keep"}}});
        q.command(&json!({"command":"replace","tracks":[first,remote(json!("1")),remote(json!(2))],"index":1})).unwrap();
        q.command(&json!({"command":"shuffle","enabled":true}))
            .unwrap();
        q.command(&json!({"command":"artwork","providerId":"plugin","kind":"music","id":1,"artwork":"file:///custom.png"})).unwrap();
        let next = q.active.next_track().map(|track| track["id"].clone());
        let updated = json!({"providerId":"plugin","kind":"music","id":1,"title":"new","artwork":"new-cover","qualities":{"master":{"size":200}}});
        let metadata = q
            .command(&json!({"command":"updateTrack","track":updated}))
            .unwrap();
        assert_eq!(metadata["action"], "none");
        assert_eq!(metadata["index"], 1);
        assert_eq!(metadata["tracks"][0]["qualities"]["flac"]["hash"], "keep");
        assert_eq!(q.active.next_track().map(|track| track["id"].clone()), next);
        let mut updated = updated;
        updated["title"] = json!("latest");
        let selected = q
            .command(&json!({"command":"selectTrack","track":updated}))
            .unwrap();
        assert_eq!(selected["action"], "play");
        assert_eq!(selected["index"], 0);
        assert_eq!(selected["tracks"][0]["title"], "latest");
        assert_eq!(selected["tracks"][0]["artwork"], "file:///custom.png");
        assert_eq!(selected["tracks"][0]["_bakaOriginalArtwork"], "new-cover");
        assert_eq!(selected["tracks"][1]["id"], "1");
        assert_eq!(selected["tracks"][2]["id"], 2);
        let reset = q
            .command(&json!({"command":"artworkReset","providerId":"plugin","kind":"music","id":1}))
            .unwrap();
        assert_eq!(reset["tracks"][0]["artwork"], "new-cover");
    }
}
