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
