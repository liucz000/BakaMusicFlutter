use super::*;
fn local(id: &str) -> Value {
    json!({"platform":"__local_library__","raw":{"id":id,"assetId":id,"title":"local"}})
}
fn remote(id: Value) -> Value {
    json!({"platform":"plugin","raw":{"id":id,"title":"remote"}})
}
fn saved(tracks: Vec<Value>, pos: i64) -> Value {
    json!(
        json!({"queue":tracks,"index":0,"positionMs":pos,"shuffle":false,"loopMode":"off"})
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
                        LOCAL_KEY
                    } else {
                        ONLINE_KEY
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
    assert_eq!(state["queue"][0]["raw"]["id"], 1);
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
        .find(|v| v["key"] == ONLINE_KEY)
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
    assert_eq!(online["tracks"][1]["raw"]["id"], "2");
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
    assert_eq!(writes["writes"].as_array().unwrap().len(), 2);
    assert_eq!(writes["writes"][0]["key"], LOCAL_KEY);
}
#[test]
fn invalid_mutation_is_atomic_and_scalar_identity_remains_distinct() {
    let mut q = restored();
    let before = q.command(&json!({"command":"snapshot"})).unwrap();
    assert!(q.command(&json!({"command":"replace","tracks":[{"platform":"__local_library__","raw":{"id":"bad"}}]})).is_err());
    assert_eq!(before, q.command(&json!({"command":"snapshot"})).unwrap());
    q.command(&json!({"command":"selectTrack","track":remote(json!("1")),"positionMs":0}))
        .unwrap();
    let online = q.command(&json!({"command":"snapshot"})).unwrap();
    assert_eq!(online["tracks"].as_array().unwrap().len(), 2);
    assert_eq!(online["tracks"][0]["raw"]["id"], 1);
    assert_eq!(online["tracks"][1]["raw"]["id"], "1");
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
    assert_eq!(writes["writes"].as_array().unwrap().len(), 2);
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
    assert_eq!(saved["writes"].as_array().unwrap().len(), 2);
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
fn persistence_large_queue_measurement() {
    let mut queues = Queues::default();
    queues
        .command(&json!({"command":"workspaceRestore","version":1}))
        .unwrap();
    let tracks: Vec<_> = (0..5000).map(|index| json!({"platform":"test","raw":{"id":index,"title":format!("Song {index}"),"artwork":"https://example.test/cover"}})).collect();
    queues
        .command(&json!({"command":"replace","tracks":tracks}))
        .unwrap();
    let started = std::time::Instant::now();
    for position in 0..30 {
        let result = queues
            .command(&json!({"command":"workspacePersist","positionMs":position}))
            .unwrap();
        let encoded = result["writes"]
            .as_array()
            .unwrap()
            .iter()
            .find(|write| write["key"] == ONLINE_KEY)
            .unwrap()["encoded"]
            .as_str()
            .unwrap();
        let stored: Value = serde_json::from_str(encoded).unwrap();
        assert_eq!(stored["queue"], json!(tracks));
        assert_eq!(stored["positionMs"], position);
    }
    eprintln!(
        "workspace persistence: 5000 tracks, 30 saves, {:?}",
        started.elapsed()
    );
}
