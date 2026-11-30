use super::*;
use crate::{BakaEngine, baka_call, baka_engine_free, baka_engine_new, baka_plugin_catalog};
use std::{
    ffi::{CString, c_char},
    time::{Duration, Instant},
};

struct Engine(*mut BakaEngine);
impl Engine {
    fn new(script: &str) -> Self {
        let sources = CString::new(json!({"test.fixture":script}).to_string()).unwrap();
        let ptr = unsafe { baka_engine_new(sources.as_ptr()) };
        assert!(!ptr.is_null());
        decode(unsafe { baka_plugin_catalog(ptr) }).unwrap();
        Self(ptr)
    }
    fn call(&self, entry: &str, args: Value) -> Result<Value, String> {
        call(self.0 as usize, entry, args)
    }
    fn spawn(
        &self,
        entry: &'static str,
        args: Value,
    ) -> std::thread::JoinHandle<Result<Value, String>> {
        let address = self.0 as usize;
        std::thread::spawn(move || call(address, entry, args))
    }
    fn waiters(&self, expected: usize) {
        let engine = unsafe { &*self.0 };
        let slot = engine.hosts.lock().unwrap()["test.fixture"].clone();
        let deadline = Instant::now() + Duration::from_secs(3);
        loop {
            let count = slot.info_requests.waiters();
            if count == expected {
                return;
            }
            assert!(
                Instant::now() < deadline,
                "expected {expected} waiters, got {count}"
            );
            std::thread::sleep(Duration::from_millis(2));
        }
    }
    fn wait_calls(&self, expected: usize) {
        let deadline = Instant::now() + Duration::from_secs(3);
        while self.call("auth.status", json!([])).unwrap() != expected {
            assert!(Instant::now() < deadline, "metadata entry did not start");
            std::thread::sleep(Duration::from_millis(2));
        }
    }
    fn workspace(&self, command: Value) -> Value {
        let engine = unsafe { &*self.0 };
        engine
            .plugin_network
            .workspace
            .command_observe(json!({"version":1,"command":command}), |guard| {
                engine.apply_plugin_policy(guard)
            })
            .unwrap()
    }
    fn transition(&self, mode: &str) {
        let revision = self.workspace(json!({"op":"snapshot"}))["revision"].clone();
        self.workspace(
            json!({"op":"commit","revision":revision,"transition":{"type":"switch","mode":mode}}),
        );
    }
}
impl Drop for Engine {
    fn drop(&mut self) {
        // A failed assertion can leave a worker inside baka_call. Leaking the
        // fixture on that path is safer than freeing a live worker's engine.
        if !std::thread::panicking() {
            unsafe { baka_engine_free(self.0) };
        }
    }
}
fn decode(ptr: *mut c_char) -> Result<Value, String> {
    if ptr.is_null() {
        return Err(crate::take_last_error());
    }
    let raw = unsafe { CString::from_raw(ptr) };
    Ok(serde_json::from_slice(raw.as_bytes()).unwrap())
}
fn call(address: usize, entry: &str, args: Value) -> Result<Value, String> {
    let permit = unsafe { &*(address as *mut BakaEngine) }
        .plugin_network
        .workspace
        .admit(baka_core::workspace::NetworkCapability::Plugin)
        .ok()
        .map(|request| request.guard().cache_scope())
        .filter(Value::is_object);
    let args = if !entry.starts_with("__") && args.as_array().is_some_and(Vec::is_empty) {
        json!([{}])
    } else {
        args
    };
    let args = if args.is_array() && permit.is_some() {
        json!({"args":args,"workspacePermit":permit})
    } else {
        args
    };
    let platform = CString::new("test.fixture").unwrap();
    let entry = CString::new(entry).unwrap();
    let args = CString::new(args.to_string()).unwrap();
    decode(unsafe {
        baka_call(
            address as *mut BakaEngine,
            platform.as_ptr(),
            entry.as_ptr(),
            args.as_ptr(),
        )
    })
}

const SCRIPT: &str = r#"// @baka-provider 2
let calls=0, releases=[]; module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["entities.get", "auth.status", "auth.logout", "media.resolve"]},handlers:{entities:{get:async ({entity:t}) =>{calls++;await new Promise(r=>releases.push(r));if(t.fail)throw Error('fixture failure');return {title:'updated',id:t.id}}},auth:{status:({release})=>{if(release)releases.splice(0).forEach(r=>r());return calls},logout:()=>true},media:{resolve:async()=>{await new Promise(r=>setTimeout(r,50));return {url:'https://example.test/audio.mp3'}}}}};"#;

const SAVED_SCRIPT: &str = r#"// @baka-provider 2
let calls=0,version=1,failure='';module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:['entities.get','search','auth.status','auth.logout']},handlers:{entities:{get:({entity})=>{calls++;if(failure)throw Error(failure);return {id:entity.id,title:'title '+version}}},search:()=>{calls++;if(failure)throw Error(failure);return {items:[{id:42,title:'result '+version}],nextCursor:null}},auth:{status:({fail,v}={})=>{if(fail!==undefined)failure=fail;if(v!==undefined)version=v;return calls},logout:()=>true}}};"#;

fn durable_engine(root: &std::path::Path) -> Engine {
    let fixture = Engine::new(SAVED_SCRIPT);
    let engine = unsafe { &*fixture.0 };
    let mut source = engine.hosts.lock().unwrap()["test.fixture"].task_source();
    source.storage_root = Some(root.to_str().unwrap().into());
    let loaded = crate::load_pending(&engine.rt, &source, false).unwrap();
    engine
        .hosts
        .lock()
        .unwrap()
        .insert("test.fixture".into(), loaded.host);
    fixture
}

#[test]
fn managed_parallel_disk_hydration_cache_hits_and_refreshes_complete_without_lock_inversion() {
    let root = tempfile::tempdir().unwrap();
    let fixture = durable_engine(root.path());
    fixture.workspace(json!({"op":"restore","preferences":null}));
    let revision = fixture.workspace(json!({"op":"snapshot"}))["revision"].clone();
    fixture.workspace(
        json!({"op":"commit","revision":revision,"transition":{"type":"unlock","confirmed":true}}),
    );
    fixture.transition("online");
    let barrier = Arc::new(std::sync::Barrier::new(8));
    let (tx, rx) = std::sync::mpsc::channel();
    let mut workers = Vec::new();
    for worker in 0..8 {
        let barrier = barrier.clone();
        let tx = tx.clone();
        let address = fixture.0 as usize;
        workers.push(std::thread::spawn(move || {
            barrier.wait();
            let result = (|| -> Result<(), String> {
                for pass in 0..6 {
                    let track = json!({"providerId":"test.fixture","kind":"music","id":worker % 3});
                    let policy = if pass % 3 == 0 { "refresh" } else { "preferCache" };
                    // A refresh may supersede an older pending request; all
                    // participants must still settle rather than deadlock.
                    for (entry, input) in [
                        ("__musicInfo", json!([track,{"cachePolicy":policy}])),
                        ("__remoteRead", json!([{"entry":"search","args":[{"query":format!("saved-{}",worker%3)}],"cachePolicy":policy}]))
                    ] {
                        if let Err(error) = call(address, entry, input) {
                            if error != "remote_read_superseded" { return Err(error); }
                        }
                    }
                }
                Ok(())
            })();
            tx.send(result).unwrap();
        }));
    }
    drop(tx);
    for _ in 0..8 {
        rx.recv_timeout(Duration::from_secs(10))
            .expect("managed concurrent reads must settle")
            .unwrap();
    }
    for worker in workers {
        worker.join().unwrap();
    }
}

#[test]
fn metadata_and_search_survive_engine_restart_and_expiry_without_hiding_auth_errors() {
    let root = tempfile::tempdir().unwrap();
    let track = json!([{"providerId":"test.fixture","kind":"music","id":"42"}]);
    let search =
        |policy: &str| json!([{"entry":"search","args":[{"query":"saved"}],"cachePolicy":policy}]);
    let first = durable_engine(root.path());
    assert_eq!(
        first.call("__musicInfo", track.clone()).unwrap()["title"],
        "title 1"
    );
    assert_eq!(
        first.call("__remoteRead", search("preferCache")).unwrap()["items"][0]["title"],
        "result 1"
    );
    assert_eq!(first.call("auth.status", json!([])).unwrap(), 2);
    drop(first);

    let db_path = root
        .path()
        .join("saved-reads")
        .join(crate::read_cache::key(&json!(["test.fixture", {}])))
        .join("reads.sqlite3");
    let db = rusqlite::Connection::open(&db_path).unwrap();
    let before: i64 = db
        .query_row("SELECT SUM(saved_at) FROM reads", [], |row| row.get(0))
        .unwrap();
    let second = durable_engine(root.path());
    second.call("__musicInfo", track.clone()).unwrap();
    second.call("__remoteRead", search("preferCache")).unwrap();
    let touched: i64 = db
        .query_row("SELECT SUM(touched) FROM reads", [], |row| row.get(0))
        .unwrap();
    second.call("__musicInfo", track.clone()).unwrap();
    second.call("__remoteRead", search("preferCache")).unwrap();
    assert_eq!(
        db.query_row("SELECT SUM(touched) FROM reads", [], |row| row
            .get::<_, i64>(0))
            .unwrap(),
        touched,
        "hot memory reads must not open/update disk cache"
    );
    assert_eq!(second.call("auth.status", json!([])).unwrap(), 0);
    assert_eq!(
        db.query_row("SELECT SUM(saved_at) FROM reads", [], |row| row
            .get::<_, i64>(0))
            .unwrap(),
        before
    );
    drop(second);
    db.execute("UPDATE reads SET expires_at=1", []).unwrap();

    let third = durable_engine(root.path());
    third
        .call("auth.status", json!([{"fail":"offline"}]))
        .unwrap();
    assert_eq!(
        third.call("__musicInfo", track.clone()).unwrap()["title"],
        "title 1"
    );
    assert_eq!(
        third.call("__remoteRead", search("preferCache")).unwrap()["items"][0]["title"],
        "result 1"
    );
    assert!(
        third
            .call("__remoteRead", search("refresh"))
            .unwrap_err()
            .contains("offline")
    );
    let refresh_track = json!([track[0].clone(), {"cachePolicy":"refresh"}]);
    assert!(
        third
            .call("__musicInfo", refresh_track.clone())
            .unwrap_err()
            .contains("offline")
    );
    assert_eq!(
        db.query_row("SELECT MAX(expires_at) FROM reads", [], |row| row
            .get::<_, i64>(0))
            .unwrap(),
        1
    );
    third
        .call("auth.status", json!([{"fail":"HTTP 401"}]))
        .unwrap();
    assert!(
        third
            .call("__musicInfo", track.clone())
            .unwrap_err()
            .contains("401")
    );
    assert!(
        third
            .call("__remoteRead", search("preferCache"))
            .unwrap_err()
            .contains("401")
    );
    third
        .call("auth.status", json!([{"fail":"","v":2}]))
        .unwrap();
    assert_eq!(
        third.call("__musicInfo", refresh_track).unwrap()["title"],
        "title 2"
    );
    assert_eq!(
        third.call("__remoteRead", search("refresh")).unwrap()["items"][0]["title"],
        "result 2"
    );
    drop(third);

    let fourth = durable_engine(root.path());
    assert_eq!(
        fourth.call("__musicInfo", track.clone()).unwrap()["title"],
        "title 2"
    );
    assert_eq!(fourth.call("auth.status", json!([])).unwrap(), 0);
    fourth.call("auth.logout", json!([])).unwrap();
    assert_eq!(
        db.query_row("SELECT COUNT(*) FROM reads", [], |row| row.get::<_, i64>(0))
            .unwrap(),
        0
    );
    drop(fourth);
    let fifth = durable_engine(root.path());
    assert_eq!(
        fifth.call("__musicInfo", track).unwrap()["title"],
        "title 1"
    );
    assert_eq!(fifth.call("auth.status", json!([])).unwrap(), 1);
}

#[test]
fn metadata_selection_cancellation_keeps_detail_consumer_and_caches_success() {
    let engine = Engine::new(SCRIPT);
    let token = engine.call("__playbackBegin", json!([])).unwrap();
    let playback = engine.spawn(
        "__playbackMusicInfo",
        json!([{"token":token,"track":{"providerId":"test.fixture","kind":"music","id":1}}]),
    );
    engine.waiters(1);
    let detail = engine.spawn(
        "__musicInfo",
        json!([{"providerId":"test.fixture","kind":"music","id":1}]),
    );
    engine.waiters(2);
    engine.wait_calls(1);
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 1);
    engine.call("__playbackBegin", json!([])).unwrap();
    assert!(playback.join().unwrap().unwrap_err().contains("superseded"));
    engine.waiters(1);
    engine
        .call("auth.status", json!([{"release":true}]))
        .unwrap();
    assert_eq!(detail.join().unwrap().unwrap()["title"], "updated");
    // Only the raw successful delta is retained; the caller still owns its seed.
    assert_eq!(
        engine
            .call(
                "__musicInfo",
                json!([{"providerId":"test.fixture","kind":"music","id":1}])
            )
            .unwrap()["title"],
        "updated"
    );
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 1);
}

#[test]
fn metadata_shares_resolver_and_presentation_without_delaying_playable_source() {
    let engine = Engine::new(SCRIPT);
    let display = engine.spawn(
        "__musicInfo",
        json!([{"providerId":"test.fixture","kind":"music","id":1}]),
    );
    engine.waiters(1);
    engine.wait_calls(1);
    let resolved = engine
        .call(
            "__playbackResolve",
            json!([{
                "providerId":"test.fixture","track":{"providerId":"test.fixture","kind":"music","id":1},"preferred":"128k","fallback":false
            }]),
        )
        .unwrap();
    assert!(resolved["source"]["url"].is_string());
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 1);
    engine.waiters(1);
    engine
        .call("auth.status", json!([{"release":true}]))
        .unwrap();
    assert!(display.join().unwrap().is_ok());
}

#[test]
fn metadata_does_not_share_different_full_inputs_and_retries_failures() {
    let engine = Engine::new(SCRIPT);
    let a = engine.spawn(
        "__musicInfo",
        json!([{"providerId":"test.fixture","kind":"music","id":1,"token":"a","fail":true}]),
    );
    engine.waiters(1);
    let b = engine.spawn(
        "__musicInfo",
        json!([{"providerId":"test.fixture","kind":"music","id":1,"token":"b"}]),
    );
    engine.waiters(2);
    engine.wait_calls(2);
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 2);
    engine
        .call("auth.status", json!([{"release":true}]))
        .unwrap();
    assert!(a.join().unwrap().unwrap_err().contains("fixture failure"));
    assert!(b.join().unwrap().is_ok());
    let retry = engine.spawn(
        "__musicInfo",
        json!([{"providerId":"test.fixture","kind":"music","id":1,"token":"a","fail":true}]),
    );
    engine.waiters(1);
    engine.wait_calls(3);
    engine
        .call("auth.status", json!([{"release":true}]))
        .unwrap();
    assert!(retry.join().unwrap().is_err());
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 3);
}

#[test]
fn metadata_rejects_old_selection_before_dispatch() {
    let engine = Engine::new(SCRIPT);
    let old = engine.call("__playbackBegin", json!([])).unwrap();
    engine.call("__playbackBegin", json!([])).unwrap();
    assert!(
        engine
            .call(
                "__playbackMusicInfo",
                json!([{"token":old,"track":{"providerId":"test.fixture","kind":"music","id":1}}])
            )
            .unwrap_err()
            .contains("superseded")
    );
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 0);
}

#[test]
fn metadata_shares_managed_stream_and_plugin_consumers_but_never_reuses_old_epochs() {
    let engine = Engine::new(SCRIPT);
    engine.workspace(json!({"op":"restore","preferences":null}));
    let revision = engine.workspace(json!({"op":"snapshot"}))["revision"].clone();
    engine.workspace(
        json!({"op":"commit","revision":revision,"transition":{"type":"unlock","confirmed":true}}),
    );
    engine.transition("online");
    let old_permit = engine.workspace(json!({"op":"permit","capability":"plugin"}));
    let stream = engine.workspace(json!({"op":"permit","capability":"stream"}));
    let token = engine.call("__playbackBegin", json!([])).unwrap();
    let display = engine.spawn(
        "__playbackMusicInfo",
        json!([{"token":token,"track":{"providerId":"test.fixture","kind":"music","id":1}}]),
    );
    engine.waiters(1);
    engine.wait_calls(1);
    let resolved = engine.call("__playbackResolve", json!([{
        "providerId":"test.fixture","track":{"providerId":"test.fixture","kind":"music","id":1},"preferred":"128k","fallback":false,"permit":stream
    }])).unwrap();
    assert!(resolved["source"]["url"].is_string());
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 1);
    engine.transition("local");
    // Workspace revocation and host shutdown race to stop this entry; either
    // error must prevent publication, without prescribing which wins.
    assert!(display.join().unwrap().is_err());
    engine.transition("online");
    assert!(
        engine
            .call(
                "__musicInfo",
                json!({"args":[{"providerId":"test.fixture","kind":"music","id":1}],"workspacePermit":old_permit})
            )
            .unwrap_err()
            .contains("workspace_request_expired")
    );
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 0);
    let current = engine.spawn(
        "__musicInfo",
        json!([{"providerId":"test.fixture","kind":"music","id":1}]),
    );
    engine.waiters(1);
    engine.wait_calls(1);
    engine
        .call("auth.status", json!([{"release":true}]))
        .unwrap();
    assert_eq!(current.join().unwrap().unwrap()["title"], "updated");
}

#[test]
fn metadata_last_waiter_closes_http_on_selection_and_native_deadline() {
    use std::io::{Read, Write};
    for switch in [true, false] {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/metadata", listener.local_addr().unwrap());
        let (ready_tx, ready_rx) = std::sync::mpsc::channel();
        let (finished_tx, finished_rx) = std::sync::mpsc::channel();
        let server = std::thread::spawn(move || {
            listener.set_nonblocking(true).unwrap();
            let deadline = Instant::now() + Duration::from_secs(4);
            let mut socket = loop {
                match listener.accept() {
                    Ok((socket, _)) => break socket,
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                        assert!(Instant::now() < deadline);
                        std::thread::sleep(Duration::from_millis(2));
                    }
                    Err(e) => panic!("accept: {e}"),
                }
            };
            socket.set_nonblocking(false).unwrap();
            socket
                .set_read_timeout(Some(Duration::from_secs(5)))
                .unwrap();
            let mut headers = Vec::new();
            while !headers.ends_with(b"\r\n\r\n") {
                let mut b = [0];
                socket.read_exact(&mut b).unwrap();
                headers.push(b[0]);
            }
            socket
                .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n")
                .unwrap();
            socket.flush().unwrap();
            ready_tx.send(()).unwrap();
            // Measure closure after the native call has returned, not while
            // the test runner may still be scheduling the selection command.
            finished_rx.recv_timeout(Duration::from_secs(15)).unwrap();
            match socket.read(&mut [0]) {
                Ok(0) => (),
                Err(e)
                    if matches!(
                        e.kind(),
                        std::io::ErrorKind::ConnectionReset | std::io::ErrorKind::ConnectionAborted
                    ) => {}
                other => panic!("obsolete metadata HTTP retained: {other:?}"),
            }
        });
        let engine = Engine::new(
            r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["entities.get"]},handlers:{entities:{get:async ({entity:t},sdk) =>(await sdk.http.request({url:t.url,timeoutMs:30000})).body}}};"#,
        );
        let token = engine.call("__playbackBegin", json!([])).unwrap();
        let pending = engine.spawn(
            "__playbackMusicInfo",
            json!([{"token":token,"track":{"providerId":"test.fixture","kind":"music","id":1,"url":url}}]),
        );
        ready_rx.recv_timeout(Duration::from_secs(4)).unwrap();
        if switch {
            engine.call("__playbackBegin", json!([])).unwrap();
        }
        let error = pending.join().unwrap().unwrap_err();
        finished_tx.send(()).unwrap();
        assert!(
            error.contains(if switch {
                "superseded"
            } else {
                "metadata timed out"
            }),
            "{error}"
        );
        server.join().unwrap();
    }
}

#[test]
fn shared_metadata_refreshes_bound_quality_choices_without_losing_typed_tokens() {
    let engine = Engine::new(
        r#"// @baka-provider 2
let calls=0;module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:['entities.get','auth.status','auth.logout']},handlers:{entities:{get:({entity:t})=>{calls++;return {title:'enriched',qualities:{flac:{size:100},master:{size:200}},opaqueSeen:t.token}}},auth:{status:()=>calls,logout:()=>true}}};"#,
    );
    let track = json!({"providerId":"test.fixture","kind":"music","id":1,"token":"private","title":"old","qualities":{"flac":{"hash":"keep"}}});
    let choices = engine
        .call("__qualityChoices", json!([track, ["master", "flac"], true]))
        .unwrap();
    assert_eq!(choices["choices"][0]["value"], "master");
    assert_eq!(choices["track"]["qualities"]["flac"]["hash"], "keep");
    assert_eq!(
        engine.call("__musicInfo", json!([track])).unwrap()["opaqueSeen"],
        "private"
    );
    assert_eq!(engine.call("__remoteRead",json!([{"entry":"entities.get","args":[{"entity":track}],"cachePolicy":"preferCache"}])).unwrap()["title"],"enriched");
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 1);
    engine
        .call(
            "__qualityChoices",
            json!([track,["master","flac"],true,{"cachePolicy":"refresh"}]),
        )
        .unwrap();
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 2);
    engine.call("auth.logout", json!([])).unwrap();
    engine.call("__musicInfo", json!([track])).unwrap();
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 3);
    let mut string_id = track;
    string_id["id"] = json!("1");
    engine.call("__musicInfo", json!([string_id])).unwrap();
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 4);
}

#[test]
fn remote_read_refresh_coalesces_and_rejects_old_publication() {
    let engine = Engine::new(
        r#"// @baka-provider 2
let calls=0,releases=[];module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:['search','auth.status']},handlers:{search:async()=>{let call=++calls;await new Promise(resolve=>releases[call]=resolve);return {items:[{value:call}],nextCursor:null}},auth:{status:({release})=>{if(release)releases[release]?.();return calls}}}};"#,
    );
    let input = |policy| json!([{"entry":"search","args":[{"query":"same","kind":"music"}],"cachePolicy":policy}]);
    let ordinary = engine.spawn("__remoteRead", input("preferCache"));
    engine.wait_calls(1);
    let refresh = engine.spawn("__remoteRead", input("refresh"));
    engine.wait_calls(2);
    let second = engine.spawn("__remoteRead", input("refresh"));
    let slot = unsafe { &*engine.0 }.hosts.lock().unwrap()["test.fixture"].clone();
    let deadline = Instant::now() + Duration::from_secs(3);
    while slot.read_requests.waiters() != 3 {
        assert!(Instant::now() < deadline);
        std::thread::sleep(Duration::from_millis(2));
    }
    engine.call("auth.status", json!([{"release":2}])).unwrap();
    assert_eq!(refresh.join().unwrap().unwrap()["items"][0]["value"], 2);
    assert_eq!(second.join().unwrap().unwrap()["items"][0]["value"], 2);
    engine.call("auth.status", json!([{"release":1}])).unwrap();
    assert_eq!(
        ordinary.join().unwrap().unwrap_err(),
        "remote_read_superseded"
    );
    assert_eq!(
        engine.call("__remoteRead", input("preferCache")).unwrap()["items"][0]["value"],
        2
    );
    for entry in [
        "media.resolve",
        "auth.logout",
        "collections.mutate",
        "lyrics.get",
    ] {
        assert!(
            engine
                .call("__remoteRead", json!([{"entry":entry,"args":[{}]}]))
                .unwrap_err()
                .contains("unsupported")
        );
    }
    assert!(
        engine
            .call("__remoteRead", input("invalid"))
            .unwrap_err()
            .contains("cachePolicy")
    );
}

#[test]
fn account_transition_retires_an_inflight_entity_read() {
    let engine = Engine::new(SCRIPT);
    let pending = engine.spawn(
        "__musicInfo",
        json!([{"providerId":"test.fixture","kind":"music","id":1}]),
    );
    engine.wait_calls(1);
    engine.call("auth.logout", json!([])).unwrap();
    engine
        .call("auth.status", json!([{"release":true}]))
        .unwrap();
    assert_eq!(
        pending.join().unwrap().unwrap_err(),
        "plugin_account_changed"
    );
}

#[test]
fn generic_artist_entity_reads_keep_their_kind_and_refresh_scope() {
    let engine = Engine::new(
        r#"// @baka-provider 2
let calls=0;module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:['entities.get','auth.status']},handlers:{entities:{get:({entity:t})=>{calls++;if(t.kind!=='artist')throw Error('wrong kind');return {...t,artwork:'portrait-'+calls}}},auth:{status:()=>calls}}};"#,
    );
    let input = |policy| json!([{"entry":"entities.get","args":[{"entity":{"providerId":"test.fixture","kind":"artist","id":1,"opaque":"retain"}}],"cachePolicy":policy}]);
    assert_eq!(
        engine.call("__remoteRead", input("preferCache")).unwrap()["artwork"],
        "portrait-1"
    );
    assert_eq!(
        engine.call("__remoteRead", input("preferCache")).unwrap()["opaque"],
        "retain"
    );
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 1);
    assert_eq!(
        engine.call("__remoteRead", input("refresh")).unwrap()["artwork"],
        "portrait-2"
    );
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 2);
}

#[test]
fn explicit_quality_refresh_reports_failure_and_preserves_successful_metadata_cache() {
    let engine = Engine::new(
        r#"// @baka-provider 2
let calls=0,offline=false;module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:['entities.get','auth.status']},handlers:{entities:{get:()=>{calls++;if(offline)throw Error('fixture offline');return {qualities:{master:{size:200}}}}},auth:{status:({fail})=>{if(fail)offline=true;return calls}}}};"#,
    );
    let track = json!({"providerId":"test.fixture","kind":"music","id":1,"qualities":{"flac":{"size":100}}});
    let args = |policy| json!([track,["master","flac"],false,{"cachePolicy":policy}]);
    assert_eq!(
        engine
            .call("__qualityChoices", args("preferCache"))
            .unwrap()["choices"][0]["value"],
        "master"
    );
    engine.call("auth.status", json!([{"fail":true}])).unwrap();
    assert!(
        engine
            .call("__qualityChoices", args("refresh"))
            .unwrap_err()
            .contains("fixture offline")
    );
    assert_eq!(
        engine
            .call("__qualityChoices", args("preferCache"))
            .unwrap()["choices"][0]["value"],
        "master"
    );
    assert_eq!(engine.call("auth.status", json!([])).unwrap(), 2);
}
