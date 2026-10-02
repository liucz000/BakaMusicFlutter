use super::*;
use serde_json::{Value, json};
use std::time::{Duration, Instant};

fn result(ptr: *mut c_char) -> Value {
    assert!(!ptr.is_null(), "{}", take_last_error());
    let raw = unsafe { CString::from_raw(ptr) };
    serde_json::from_str(raw.to_str().unwrap()).unwrap()
}
fn call(engine: *mut BakaEngine, entry: &str, args: Value) -> Value {
    let platform = CString::new("test").unwrap();
    let entry = CString::new(entry).unwrap();
    let args = CString::new(args.to_string()).unwrap();
    result(unsafe { baka_call(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) })
}
fn engine() -> *mut BakaEngine {
    let script = r#"let count=0; let started=false; module.exports={platform:'Test',supportedQualities:['128k'],
        getMediaSource:async(t,q)=>{count++; return {url:'https://example.test/'+t.id+'/'+q}},
        slow:async()=>{started=true;await new Promise(r=>setTimeout(r,450));return 'slow'},
        fast:async()=> 'fast',started:async()=>started,count:async()=>count,
        echo:async(n)=>{await new Promise(r=>setTimeout(r,(n%5)*3));return n}};"#;
    let sources = CString::new(json!({"test":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null(), "{}", take_last_error());
    result(unsafe { baka_plugin_catalog(engine) });
    engine
}

#[test]
fn source_resolution_is_independent_of_metadata_and_times_out_after_three_seconds() {
    let script = r#"let infoStarted=false; module.exports={platform:'Test',
        supportedQualities:['flac','128k'],
        getMusicInfo:async()=>{infoStarted=true;await new Promise(r=>setTimeout(r,4500));return {title:'Updated'}},
        infoStarted:async()=>infoStarted,
        getMediaSource:async(t,q)=>{
            if(t.title!=='Original') throw Error('metadata changed source input');
            if(q==='flac') await new Promise(r=>setTimeout(r,8000));
            return {url:'https://example.test/'+q};
        }};"#;
    let sources = CString::new(json!({"test":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null());
    result(unsafe { baka_plugin_catalog(engine) });
    let address = engine as usize;
    let metadata = std::thread::spawn(move || call(address as *mut BakaEngine, "getMusicInfo", json!([{"id":1}])));
    let deadline = Instant::now() + Duration::from_secs(2);
    while call(engine, "infoStarted", json!([])) != true {
        assert!(Instant::now() < deadline);
        std::thread::sleep(Duration::from_millis(5));
    }
    let started = Instant::now();
    let resolved = call(engine, "__playbackResolve", json!([{
        "platform":"test", "track":{"id":1,"title":"Original"},
        "preferred":"flac", "fallback":false
    }]));
    assert_eq!(resolved["quality"], "128k");
    assert_eq!(resolved["track"]["title"], "Original");
    assert!(started.elapsed() < Duration::from_secs(4));
    let timings = resolved["timings"].as_array().unwrap();
    assert!(!timings.iter().any(|t| t["stage"] == "getMusicInfo"));
    assert_eq!(timings[0]["ok"], false);
    assert!(timings[0]["ms"].as_u64().unwrap() >= 2900);
    assert_eq!(metadata.join().unwrap()["title"], "Updated");
    unsafe { baka_engine_free(engine) };
}

#[test]
fn ffi_requests_do_not_hold_a_global_network_lock() {
    let engine = engine();
    let address = engine as usize;
    let slow = std::thread::spawn(move || call(address as *mut BakaEngine, "slow", json!([])));
    let deadline = Instant::now() + Duration::from_secs(2);
    while call(engine, "started", json!([])) != true {
        assert!(Instant::now() < deadline);
        std::thread::sleep(Duration::from_millis(5));
    }
    let started = Instant::now();
    assert_eq!(call(engine, "fast", json!([])), "fast");
    assert!(started.elapsed() < Duration::from_millis(200));
    assert_eq!(slow.join().unwrap(), "slow");
    unsafe { baka_engine_free(engine) };
}

#[test]
fn native_prefetch_is_bounded_and_reused_by_next_track() {
    let engine = engine();
    let tracks = json!([
        {"platform":"test","raw":{"id":1,"title":"One"}},
        {"platform":"test","raw":{"id":2,"title":"Two"}}
    ]);
    call(
        engine,
        "__playbackQueue",
        json!([{"command":"replace","tracks":tracks,"index":0}]),
    );
    let token = call(engine, "__playbackBegin", json!([]));
    let mut progress = json!({"token":token,"positionMs":1000,"durationMs":60000,"playing":true,"preferred":"128k"});
    assert!(call(engine, "__playbackProgress", json!([progress])).is_null());
    progress["positionMs"] = json!(45000);
    progress["playing"] = json!(false);
    assert!(call(engine, "__playbackProgress", json!([progress])).is_null());
    progress["playing"] = json!(true);
    let prefetch = call(engine, "__playbackProgress", json!([progress]));
    assert_eq!(prefetch["track"]["id"], 2);
    assert!(call(engine, "__playbackProgress", json!([progress])).is_null());
    assert_eq!(
        call(engine, "__playbackResolve", json!([prefetch]))["cacheHit"],
        false
    );
    let next_token = call(engine, "__playbackBegin", json!([]));
    let mut request = prefetch;
    request["prefetch"] = json!(false);
    request["token"] = next_token;
    assert_eq!(
        call(engine, "__playbackResolve", json!([request]))["cacheHit"],
        true
    );
    assert_eq!(call(engine, "count", json!([])), 1);
    request["fresh"] = json!(true);
    assert_eq!(
        call(engine, "__playbackResolve", json!([request]))["cacheHit"],
        false
    );
    assert_eq!(call(engine, "count", json!([])), 2);
    unsafe { baka_engine_free(engine) };
}

#[test]
fn concurrent_ffi_results_remain_isolated_across_threads() {
    let engine = engine();
    let address = engine as usize;
    let workers: Vec<_> = (0..24).map(|n| std::thread::spawn(move || {
        assert_eq!(call(address as *mut BakaEngine, "echo", json!([n])), n);
    })).collect();
    for worker in workers { worker.join().unwrap(); }
    unsafe { baka_engine_free(engine) };
}

#[test]
fn local_identity_never_uses_online_resolution_or_prefetch() {
    let engine = engine();
    call(engine, "__playbackQueue", json!([{"command":"replace","index":0,"tracks":[
        {"platform":"test","raw":{"id":1,"title":"Online"}},
        {"platform":"__local_library__","raw":{"id":"track","assetId":"asset","title":"Local"}}
    ]}]));
    let token = call(engine, "__playbackBegin", json!([]));
    assert!(call(engine, "__playbackProgress", json!([{"token":token,
        "positionMs":45000,"durationMs":60000,"playing":true}])).is_null());
    let platform = CString::new("").unwrap();
    let entry = CString::new("__playbackResolve").unwrap();
    let args = CString::new(json!([{"platform":"__local_library__",
        "track":{"id":"track"},"fallback":true}]).to_string()).unwrap();
    let response = unsafe { baka_call(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) };
    assert!(response.is_null());
    assert!(take_last_error().contains("local_playback_requires_library_resolver"));
    assert_eq!(call(engine, "count", json!([])), 0);
    unsafe { baka_engine_free(engine) };
}


fn workspace_command(engine: *mut BakaEngine, command: Value) -> Value {
    unsafe { &*engine }.lx_network.workspace.command(json!({"version":1,"command":command})).unwrap()
}
fn workspace_transition(engine: *mut BakaEngine, transition: Value) {
    let revision = workspace_command(engine, json!({"op":"snapshot"}))["revision"].clone();
    workspace_command(engine, json!({"op":"commit","revision":revision,"transition":transition}));
}
fn stream_permit(engine: *mut BakaEngine) -> Value {
    workspace_command(engine, json!({"op":"permit","capability":"stream"}))
}
fn resolve_failure(engine: *mut BakaEngine, request: Value) -> String {
    let platform = CString::new("").unwrap();
    let entry = CString::new("__playbackResolve").unwrap();
    let args = CString::new(json!([request]).to_string()).unwrap();
    let response = unsafe { baka_call(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) };
    assert!(response.is_null());
    take_last_error()
}

#[test]
fn workspace_resolution_requires_original_stream_permit_and_scopes_cached_sources() {
    let engine = engine();
    let mut request = json!({"platform":"test","track":{"id":1,"title":"Original"},"preferred":"128k","fallback":false});
    assert_eq!(call(engine, "__playbackResolve", json!([request.clone()]))["cacheHit"], false);
    workspace_command(engine, json!({"op":"restore","preferences":null}));
    assert!(resolve_failure(engine, request.clone()).contains("workspace_permit_required"));
    workspace_transition(engine, json!({"type":"unlock","confirmed":true}));
    workspace_transition(engine, json!({"type":"switch","mode":"online"}));
    request["permit"] = stream_permit(engine);
    assert_eq!(call(engine, "__playbackResolve", json!([request.clone()]))["cacheHit"], false);
    assert_eq!(call(engine, "__playbackResolve", json!([request.clone()]))["cacheHit"], true);
    let original = request.clone();
    request["permit"] = workspace_command(engine, json!({"op":"permit","capability":"artwork"}));
    assert!(resolve_failure(engine, request).contains("workspace_request_expired"));
    workspace_transition(engine, json!({"type":"switch","mode":"local"}));
    assert!(resolve_failure(engine, original.clone()).contains("workspace_request_expired"));
    workspace_transition(engine, json!({"type":"switch","mode":"online"}));
    // A late worker cannot recapture the new online epoch.
    assert!(resolve_failure(engine, original.clone()).contains("workspace_request_expired"));
    let mut current = original;
    current["permit"] = stream_permit(engine);
    assert_eq!(call(engine, "__playbackResolve", json!([current]))["cacheHit"], false);
    assert_eq!(call(engine, "count", json!([])), 3);
    unsafe { baka_engine_free(engine) };
}

#[test]
fn workspace_revocation_cancels_native_audio_preparation_before_response_headers() {
    use std::io::{Read, Write};
    use std::sync::mpsc;
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let endpoint = format!("http://{}/audio.flac", listener.local_addr().unwrap());
    let (seen_tx, seen_rx) = mpsc::channel();
    let (release_tx, release_rx) = mpsc::channel();
    let server = std::thread::spawn(move || {
        let (mut socket, _) = listener.accept().unwrap();
        socket.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
        let mut bytes = [0; 4096];
        socket.read(&mut bytes).unwrap();
        seen_tx.send(()).unwrap();
        release_rx.recv_timeout(Duration::from_secs(5)).unwrap();
        let _ = socket.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 4\r\nConnection: close\r\n\r\nfLaC");
    });
    let script = format!("module.exports={{platform:'Test',supportedQualities:['128k'],getMediaSource:async()=>({{url:{}}})}};", json!(endpoint));
    let sources = CString::new(json!({"test":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null());
    result(unsafe { baka_plugin_catalog(engine) });
    workspace_command(engine, json!({"op":"restore","preferences":null}));
    workspace_transition(engine, json!({"type":"unlock","confirmed":true}));
    workspace_transition(engine, json!({"type":"switch","mode":"online"}));
    let permit = stream_permit(engine);
    let address = engine as usize;
    let worker = std::thread::spawn(move || resolve_failure(address as *mut BakaEngine,
        json!({"platform":"test","track":{"id":1},"preferred":"128k","fallback":false,"softwareFlac":true,"permit":permit})));
    seen_rx.recv_timeout(Duration::from_secs(5)).unwrap();
    workspace_transition(engine, json!({"type":"switch","mode":"local"}));
    let started = Instant::now();
    assert!(worker.join().unwrap().contains("workspace_request_cancelled"));
    assert!(started.elapsed() < Duration::from_secs(1));
    release_tx.send(()).unwrap();
    server.join().unwrap();
    unsafe { baka_engine_free(engine) };
}


#[test]
fn managed_ffi_playback_publishes_only_a_revocable_loopback_audio_source() {
    use std::sync::{Arc, atomic::AtomicUsize};
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    listener.set_nonblocking(true).unwrap();
    let endpoint = format!("http://{}/audio.wav", listener.local_addr().unwrap());
    let calls = Arc::new(AtomicUsize::new(0));
    let seen = calls.clone();
    let (stop_tx, stop_rx) = tokio::sync::oneshot::channel::<()>();
    let server = std::thread::spawn(move || {
        let runtime = tokio::runtime::Runtime::new().unwrap();
        runtime.block_on(async move {
            let app = axum::Router::new().route("/audio.wav", axum::routing::get(
                move |headers: axum::http::HeaderMap| async move {
                    assert_eq!(headers.get("referer").unwrap(), "https://provider.test/");
                    seen.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                    ([("content-type", "audio/wav")], "testpcm")
                }));
            axum::serve(tokio::net::TcpListener::from_std(listener).unwrap(), app)
                .with_graceful_shutdown(async { let _ = stop_rx.await; }).await.unwrap();
        });
    });
    let script = format!("module.exports={{platform:'Test',supportedQualities:['128k'],getMediaSource:async()=>({{url:{},headers:{{Referer:'https://provider.test/'}}}})}};", json!(endpoint));
    let sources = CString::new(json!({"test":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null());
    result(unsafe { baka_plugin_catalog(engine) });
    workspace_command(engine, json!({"op":"restore","preferences":null}));
    workspace_transition(engine, json!({"type":"unlock","confirmed":true}));
    workspace_transition(engine, json!({"type":"switch","mode":"online"}));
    let source = call(engine, "__playbackResolve", json!([{"platform":"test","track":{"id":1},
        "preferred":"128k","fallback":false,"permit":stream_permit(engine)}]));
    let media = &source["source"];
    let url = media["url"].as_str().unwrap();
    assert!(url.starts_with("http://127.0.0.1:"));
    assert_ne!(url, endpoint);
    assert_eq!(media["headers"], json!({}));
    assert_eq!(calls.load(std::sync::atomic::Ordering::SeqCst), 0);
    let native = unsafe { &*engine };
    let client = reqwest::Client::builder().no_proxy().build().unwrap();
    let response = native.rt.block_on(async { client.get(url).send().await.unwrap() });
    assert_eq!(response.status(), 200, "origin calls={}", calls.load(std::sync::atomic::Ordering::SeqCst));
    let body = native.rt.block_on(async { response.bytes().await.unwrap() });
    assert_eq!(body.as_ref(), b"testpcm");
    stop_tx.send(()).unwrap();
    server.join().unwrap();
    workspace_transition(engine, json!({"type":"switch","mode":"local"}));
    workspace_transition(engine, json!({"type":"switch","mode":"online"}));
    assert_eq!(native.rt.block_on(async { client.get(url).send().await.unwrap().status() }), 403);
    assert_eq!(calls.load(std::sync::atomic::Ordering::SeqCst), 1);
    unsafe { baka_engine_free(engine) };
}


#[test]
fn raw_workspace_stream_leases_require_native_installed_playback_selection() {
    let engine = engine();
    workspace_command(engine, json!({"op":"restore","preferences":null}));
    workspace_transition(engine, json!({"type":"unlock","confirmed":true}));
    workspace_transition(engine, json!({"type":"switch","mode":"online"}));
    let previous = workspace_command(engine, json!({"op":"snapshot"}));
    for op in ["prepare", "commit"] {
        let platform = CString::new("").unwrap();
        let entry = CString::new("__workspace").unwrap();
        let args = CString::new(json!([{"version":1,"command":{"op":op,"revision":previous["revision"],"transition":{"type":"continueStream","stream":{}}}}]).to_string()).unwrap();
        assert!(unsafe { baka_call(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) }.is_null());
        assert_eq!(take_last_error(), "workspace_current_stream_requires_installed_playback");
        assert_eq!(workspace_command(engine, json!({"op":"snapshot"})), previous);
    }
    unsafe { baka_engine_free(engine) };
}
