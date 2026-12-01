use super::*;
use crate::{BakaEngine, baka_engine_free, baka_engine_new, baka_plugin_catalog};
use serde_json::json;
use std::{ffi::CString, time::Duration};

struct Fixture(*mut BakaEngine);
impl Fixture {
    fn new() -> Self {
        let script = r#"// @baka-provider 2
let calls=0,releases=[];module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["lyrics.get", "auth.status", "auth.logout"]},handlers:{lyrics:{get:async ({entity:t}) =>{calls++;if(t.wait)await new Promise(r=>releases.push(r));
                if(t.mode==='error')throw Error('fixture error');
                return {rawLrc:t.mode==='empty'?'':'[00:01.00]'+t.id};}},auth:{status:({release})=>{if(release)releases.splice(0).forEach(r=>r());return calls},logout:()=>true}}};"#;
        let sources = CString::new(json!({"test.fixture":script}).to_string()).unwrap();
        let ptr = unsafe { baka_engine_new(sources.as_ptr()) };
        assert!(!ptr.is_null());
        let catalog = unsafe { baka_plugin_catalog(ptr) };
        assert!(!catalog.is_null());
        drop(unsafe { CString::from_raw(catalog) });
        Self(ptr)
    }
    fn engine(&self) -> &BakaEngine {
        unsafe { &*self.0 }
    }
    fn slot(&self) -> Arc<crate::RegisteredPlugin> {
        self.engine().hosts.lock().unwrap()["test.fixture"].clone()
    }
    fn guard(&self) -> baka_plugin_host::workspace_transport::WorkspaceRequestGuard {
        self.engine()
            .plugin_network
            .workspace
            .admit(baka_core::workspace::NetworkCapability::Plugin)
            .unwrap()
            .guard()
    }
    fn command(&self, value: Value) -> Value {
        let engine = self.engine();
        engine
            .plugin_network
            .workspace
            .command_observe(json!({"version":1,"command":value}), |guard| {
                engine.apply_plugin_policy(guard)
            })
            .unwrap()
    }
    fn transition(&self, transition: Value) {
        let revision = self.command(json!({"op":"snapshot"}))["revision"].clone();
        self.command(json!({"op":"commit","revision":revision,"transition":transition}));
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        if !std::thread::panicking() {
            unsafe { baka_engine_free(self.0) };
        }
    }
}

#[test]
fn legacy_saved_lyrics_publish_rich_lines_offline_and_reuse_the_upgraded_cache() {
    let root = tempfile::tempdir().unwrap();
    let fixture = Fixture::new();
    let engine = fixture.engine();
    let mut source = fixture.slot().task_source();
    source.storage_root = Some(root.path().to_str().unwrap().into());
    let loaded = crate::load_pending(&engine.rt, &source, false).unwrap();
    engine
        .hosts
        .lock()
        .unwrap()
        .insert("test.fixture".into(), loaded.host);
    let slot = fixture.slot();
    // The upstream handler would fail for this exact request. A saved document
    // must remain usable offline, without refreshing or clearing the cache.
    let track = json!({"id":"saved", "mode":"error"});
    let (saved_root, key) = saved_location(&slot, &track).unwrap();
    let lines = baka_plugin_host::lyric_native::parse(
        "[00:01.00]<00:01.00>hello<00:02.00>",
        None,
        None,
        None,
    )
    .unwrap();
    let legacy = json!({"rawLrc":"saved opaque source", "parsedLines":lines});
    store::write(&saved_root, &key, &legacy).unwrap();
    engine.rt.block_on(async {
        let guard = fixture.guard();
        let first = shared(&slot, engine.rt.clone(), &[track.clone()], &guard)
            .await
            .unwrap();
        assert_eq!(first["lyriconLines"][0]["text"], "hello");
        assert_eq!(first["lyriconLines"][0]["words"][0]["begin"], 1000);
        assert_eq!(first["parsedLines"], legacy["parsedLines"]);
        assert_eq!(first["rawLrc"], legacy["rawLrc"]);
        let second = shared(&slot, engine.rt.clone(), &[track], &guard)
            .await
            .unwrap();
        assert_eq!(second, first);
        let host = slot.get(engine.rt.clone()).await.unwrap();
        assert_eq!(
            host.call_entry("auth.status", &[json!({})]).await.unwrap(),
            0
        );
        let db = rusqlite::Connection::open(saved_root.join("saved-lyrics.sqlite3")).unwrap();
        let body: String = db
            .query_row("SELECT body FROM lyrics WHERE key=?1", [&key], |row| {
                row.get(0)
            })
            .unwrap();
        assert_eq!(serde_json::from_str::<Value>(&body).unwrap(), first);
    });
}

#[test]
fn shared_lyrics_keep_independent_consumer_and_reject_old_tokens_even_on_cache_hits() {
    let fixture = Fixture::new();
    let engine = fixture.engine();
    engine.rt.block_on(async {
        let slot = fixture.slot();
        let guard = fixture.guard();
        let args = [json!({"id":1,"wait":true})];
        let token = engine.playback.begin();
        let mut playback = Box::pin(engine.playback.selected(
            token,
            Duration::from_secs(30),
            "deadline",
            shared(&slot, engine.rt.clone(), &args, &guard),
        ));
        assert!(futures_util::poll!(playback.as_mut()).is_pending());
        let mut ordinary = Box::pin(shared(&slot, engine.rt.clone(), &args, &guard));
        assert!(futures_util::poll!(ordinary.as_mut()).is_pending());
        engine.playback.begin();
        assert!(playback.await.unwrap_err().contains("superseded"));
        let host = slot.get(engine.rt.clone()).await.unwrap();
        assert_eq!(
            host.call_entry("auth.status", &[json!({})]).await.unwrap(),
            1
        );
        host.call_entry("auth.status", &[json!({"release":true})])
            .await
            .unwrap();
        let result = ordinary.await.unwrap();
        assert!(has_lyrics(&result));
        assert_eq!(
            shared(&slot, engine.rt.clone(), &args, &guard)
                .await
                .unwrap(),
            result
        );
        assert_eq!(
            host.call_entry("auth.status", &[json!({})]).await.unwrap(),
            1
        );
        assert!(
            engine
                .playback
                .selected(
                    token,
                    Duration::from_secs(1),
                    "deadline",
                    shared(&slot, engine.rt.clone(), &args, &guard)
                )
                .await
                .unwrap_err()
                .contains("superseded")
        );
    });
}

#[test]
fn last_lyric_consumer_deadline_drops_entry_and_allows_a_fresh_retry() {
    let fixture = Fixture::new();
    let engine = fixture.engine();
    engine.rt.block_on(async {
        let slot = fixture.slot();
        let guard = fixture.guard();
        let args = [json!({"id":2,"wait":true})];
        let token = engine.playback.begin();
        assert_eq!(
            engine
                .playback
                .selected(
                    token,
                    Duration::from_millis(30),
                    "lyric deadline",
                    shared(&slot, engine.rt.clone(), &args, &guard)
                )
                .await
                .unwrap_err(),
            "lyric deadline"
        );
        assert!(slot.lyric_requests.completed_len() == 0);
        let mut retry = Box::pin(shared(&slot, engine.rt.clone(), &args, &guard));
        assert!(futures_util::poll!(retry.as_mut()).is_pending());
        let host = slot.get(engine.rt.clone()).await.unwrap();
        assert_eq!(
            host.call_entry("auth.status", &[json!({})]).await.unwrap(),
            2
        );
        host.call_entry("auth.status", &[json!({"release":true})])
            .await
            .unwrap();
        assert!(has_lyrics(&retry.await.unwrap()));
    });
}

#[test]
fn lyric_cache_is_bounded_and_empty_errors_and_full_inputs_remain_retryable() {
    let fixture = Fixture::new();
    let engine = fixture.engine();
    engine.rt.block_on(async {
        let slot = fixture.slot();
        let guard = fixture.guard();
        for mode in ["empty", "error"] {
            for _ in 0..2 {
                let result = shared(
                    &slot,
                    engine.rt.clone(),
                    &[json!({"id":1,"mode":mode})],
                    &guard,
                )
                .await;
                if mode == "empty" {
                    assert!(!has_lyrics(&result.unwrap()));
                } else {
                    assert!(result.unwrap_err().contains("fixture error"));
                }
            }
        }
        assert!(slot.lyric_requests.completed_len() == 0);
        for id in 0..33 {
            shared(
                &slot,
                engine.rt.clone(),
                &[json!({"id":id,"hash":"original"})],
                &guard,
            )
            .await
            .unwrap();
        }
        assert_eq!(slot.lyric_requests.completed_len(), 32);
        shared(
            &slot,
            engine.rt.clone(),
            &[json!({"id":32,"hash":"original"})],
            &guard,
        )
        .await
        .unwrap();
        shared(
            &slot,
            engine.rt.clone(),
            &[json!({"id":32,"hash":"changed"})],
            &guard,
        )
        .await
        .unwrap();
        let host = slot.get(engine.rt.clone()).await.unwrap();
        assert_eq!(
            host.call_entry("auth.status", &[json!({})]).await.unwrap(),
            38
        );
    });
}

#[test]
fn cached_lyrics_never_cross_workspace_reentry() {
    let fixture = Fixture::new();
    fixture.command(json!({"op":"restore","preferences":null}));
    fixture.transition(json!({"type":"unlock","confirmed":true}));
    fixture.transition(json!({"type":"switch","mode":"online"}));
    let engine = fixture.engine();
    let slot = fixture.slot();
    let guard = fixture.guard();
    engine
        .rt
        .block_on(shared(&slot, engine.rt.clone(), &[json!({"id":1})], &guard))
        .unwrap();
    fixture.transition(json!({"type":"switch","mode":"local"}));
    fixture.transition(json!({"type":"switch","mode":"online"}));
    assert!(
        engine
            .rt
            .block_on(shared(&slot, engine.rt.clone(), &[json!({"id":1})], &guard))
            .is_err()
    );
    let current = fixture.slot();
    assert!(!Arc::ptr_eq(&slot, &current));
    assert!(current.lyric_requests.completed_len() == 0);
    engine
        .rt
        .block_on(shared(
            &current,
            engine.rt.clone(),
            &[json!({"id":1})],
            &fixture.guard(),
        ))
        .unwrap();
}
