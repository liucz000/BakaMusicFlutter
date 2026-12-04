use super::*;
use serde_json::{Value, json};
use std::time::{Duration, Instant};

fn result(ptr: *mut c_char) -> Value {
    assert!(!ptr.is_null(), "{}", take_last_error());
    let raw = unsafe { CString::from_raw(ptr) };
    serde_json::from_str(raw.to_str().unwrap()).unwrap()
}
fn call(engine: *mut BakaEngine, entry: &str, args: Value) -> Value {
    let permit = unsafe { &*engine }
        .plugin_network
        .workspace
        .admit(baka_core::workspace::NetworkCapability::Plugin)
        .ok()
        .map(|request| request.guard().cache_scope())
        .filter(|value| value.is_object());
    let args = if !entry.starts_with("__") && args.as_array().is_some_and(Vec::is_empty) {
        json!([{}])
    } else if entry == "recognition.identify" {
        json!([{"value":args[0]}])
    } else {
        args
    };
    let args = if permit.is_some() {
        json!({"args":args,"workspacePermit":permit})
    } else {
        args
    };
    let platform = CString::new("test.fixture").unwrap();
    let entry = CString::new(entry).unwrap();
    let args = CString::new(args.to_string()).unwrap();
    result(unsafe { baka_call(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) })
}
fn engine() -> *mut BakaEngine {
    let script = r#"// @baka-provider 2
let count=0; let started=false; module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["media.resolve", "auth.login", "auth.callback", "auth.logout", "auth.status", "recognition.identify"],supportedQualities:['128k']},handlers:{media:{resolve:async({entity:t,quality:q},sdk) =>{count++; return {url:'https://example.test/'+t.id+'/'+q}}},auth:{login:async()=>{started=true;await new Promise(r=>setTimeout(r,450));return 'slow'},callback:async()=> 'fast',logout:async()=>started,status:async()=>count},recognition:{identify:async({value:n},sdk) =>{await new Promise(r=>setTimeout(r,(n%5)*3));return n}}}};"#;
    let sources = CString::new(json!({"test.fixture":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null(), "{}", take_last_error());
    result(unsafe { baka_plugin_catalog(engine) });
    engine
}

#[test]
fn playback_resolver_prepares_sixteen_channel_audio_with_software_flac_disabled() {
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    listener.set_nonblocking(true).unwrap();
    let endpoint = format!("http://{}/opaque", listener.local_addr().unwrap());
    let (stop_tx, stop_rx) = tokio::sync::oneshot::channel::<()>();
    let server = std::thread::spawn(move || {
        let runtime = tokio::runtime::Runtime::new().unwrap();
        runtime.block_on(async move {
            let app = axum::Router::new().route(
                "/opaque",
                axum::routing::get(|headers: axum::http::HeaderMap| async move {
                    let bytes = include_bytes!("../../baka-proxy/tests/fixtures/vorbis16.ogg");
                    let range = headers["range"]
                        .to_str()
                        .unwrap()
                        .strip_prefix("bytes=")
                        .unwrap();
                    let (a, b) = range.split_once('-').unwrap();
                    let a = a.parse::<usize>().unwrap();
                    let b = b.parse::<usize>().unwrap().min(bytes.len() - 1);
                    axum::http::Response::builder()
                        .status(206)
                        .header("content-length", b - a + 1)
                        .header("content-range", format!("bytes {a}-{b}/{}", bytes.len()))
                        .body(axum::body::Body::from(bytes[a..=b].to_vec()))
                        .unwrap()
                }),
            );
            axum::serve(tokio::net::TcpListener::from_std(listener).unwrap(), app)
                .with_graceful_shutdown(async {
                    let _ = stop_rx.await;
                })
                .await
                .unwrap();
        });
    });
    let script = format!(
        "// @baka-provider 2\nmodule.exports={{manifest:{{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"media.resolve\"],supportedQualities:['128k']}},handlers:{{media:{{resolve:async()=>({{url:{}}})}}}}}};",
        json!(endpoint)
    );
    let sources = CString::new(json!({"test.fixture":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null());
    result(unsafe { baka_plugin_catalog(engine) });
    let resolved = call(
        engine,
        "__playbackResolve",
        json!([{
            "providerId":"test.fixture","track":{"providerId":"test.fixture","kind":"music","id":1},"preferred":"128k","fallback":false,"softwareFlac":false
        }]),
    );
    let source = &resolved["source"];
    assert_ne!(source["url"], endpoint);
    assert_eq!(source["playbackDecoder"], "rust-vorbis-pcm");
    assert_eq!(source["audioInfo"]["sourceChannels"], 16);
    assert_eq!(source["audioInfo"]["pcmChannels"], 12);
    assert_eq!(source["audioInfo"]["channelMask"], 0x2d63f);
    let native = unsafe { &*engine };
    native.rt.block_on(async {
        let client = baka_plugin_host::http_client_builder()
            .no_proxy()
            .build()
            .unwrap();
        let response = client
            .get(source["url"].as_str().unwrap())
            .header("range", "bytes=0-103")
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 206);
        let pcm = response.bytes().await.unwrap();
        assert_eq!(pcm.len(), 104);
        assert_eq!(&pcm[40..44], &0x2d63fu32.to_le_bytes());
    });
    unsafe { baka_engine_free(engine) };
    stop_tx.send(()).unwrap();
    server.join().unwrap();
}

#[test]
fn playback_preserves_provider_quality_and_reports_the_route_on_cache_hits() {
    let script = r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["media.resolve"],supportedQualities:['flac']},handlers:{media:{resolve:async({entity:t,quality:q},sdk) =>({url:'https://example.test/audio.mp3',quality:t.actual})}}};"#;
    let sources = CString::new(json!({"test.fixture":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null());
    result(unsafe { baka_plugin_catalog(engine) });
    for (actual, expected) in [
        (json!("192k"), "192k"),
        (Value::Null, "flac"),
        (json!(""), "flac"),
    ] {
        let request = json!([{"providerId":"test.fixture","track":{"providerId":"test.fixture","kind":"music","id":1,"actual":actual},
            "preferred":"flac","fallback":false}]);
        for hit in [false, true] {
            let resolved = call(engine, "__playbackResolve", request.clone());
            assert_eq!(resolved["quality"], expected);
            assert_eq!(resolved["requestedQuality"], "flac");
            assert_eq!(resolved["providerKind"], "provider");
            assert_eq!(resolved["cacheHit"], hit);
        }
    }
    unsafe { baka_engine_free(engine) };
}

#[test]
fn playback_attempts_supported_preferred_quality_missing_from_search_results() {
    let script = r#"// @baka-provider 2
let requested=[]; module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["media.resolve", "auth.status"],supportedQualities:['128k','hires','atmos','atmos_plus']},handlers:{media:{resolve:async({entity:t,quality:q},sdk) =>{
            requested.push(q);
            if(q!==t.expected) throw Error('quality unavailable');
            return {url:'https://example.test/'+q,quality:q};
        }},auth:{status:()=>requested}}};"#;
    let sources = CString::new(json!({"test.fixture":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null());
    result(unsafe { baka_plugin_catalog(engine) });
    for quality in ["hires", "atmos", "atmos_plus"] {
        let resolved = call(
            engine,
            "__playbackResolve",
            json!([{
                "providerId":"test.fixture",
                "track":{"providerId":"test.fixture","kind":"music","id":quality,"expected":quality,"qualities":{"128k":{}}},
                "preferred":quality,
                "fallback":false
            }]),
        );
        assert_eq!(resolved["requestedQuality"], quality);
        assert_eq!(resolved["quality"], quality);
        assert_eq!(
            resolved["source"]["url"],
            format!("https://example.test/{quality}")
        );
    }
    assert_eq!(
        call(engine, "auth.status", json!([])),
        json!(["hires", "atmos", "atmos_plus"])
    );
    unsafe { baka_engine_free(engine) };
}

#[test]
fn superseding_playback_closes_plugin_http_and_allows_the_next_selection() {
    use std::io::{Read, Write};
    let script = r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["media.resolve"],supportedQualities:['128k']},handlers:{media:{resolve:async ({entity:t},sdk) =>{
            if(t.id===1){try{await sdk.http.request({url:t.origin+'/slow'})}catch(_){}await sdk.http.request({url:t.origin+'/late'})}
            return {url:'https://example.test/'+t.id+'.mp3'};
        }}}};"#;
    let sources = CString::new(json!({"test.fixture":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null());
    result(unsafe { baka_plugin_catalog(engine) });
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let origin = format!("http://{}", listener.local_addr().unwrap());
    let (sent, received) = std::sync::mpsc::channel();
    let server = std::thread::spawn(move || {
        let (mut socket, _) = listener.accept().unwrap();
        socket
            .set_read_timeout(Some(Duration::from_secs(2)))
            .unwrap();
        let mut request = Vec::new();
        while !request.ends_with(b"\r\n\r\n") {
            let mut b = [0];
            socket.read_exact(&mut b).unwrap();
            request.push(b[0]);
        }
        socket
            .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n")
            .unwrap();
        sent.send(()).unwrap();
        match socket.read(&mut [0]) {
            Ok(0) => (),
            Err(e)
                if matches!(
                    e.kind(),
                    std::io::ErrorKind::ConnectionReset | std::io::ErrorKind::ConnectionAborted
                ) => {}
            other => panic!("superseded plugin HTTP was retained: {other:?}"),
        }
        listener.set_nonblocking(true).unwrap();
        std::thread::sleep(Duration::from_millis(100));
        assert!(
            listener.accept().is_err(),
            "superseded script dispatched another request"
        );
    });
    let token = call(engine, "__playbackBegin", json!([]));
    let address = engine as usize;
    let old = std::thread::spawn(move || {
        resolve_failure(
            address as *mut BakaEngine,
            json!({
                "providerId":"test.fixture","track":{"providerId":"test.fixture","kind":"music","id":1,"origin":origin},"preferred":"128k","fallback":false,"token":token
            }),
        )
    });
    received.recv_timeout(Duration::from_secs(2)).unwrap();
    let token = call(engine, "__playbackBegin", json!([]));
    let next = call(
        engine,
        "__playbackResolve",
        json!([{
            "providerId":"test.fixture","track":{"providerId":"test.fixture","kind":"music","id":2},"preferred":"128k","fallback":false,"token":token
        }]),
    );
    assert!(old.join().unwrap().contains("Playback request superseded"));
    assert_eq!(next["track"]["id"], 2);
    assert_eq!(next["source"]["url"], "https://example.test/2.mp3");
    server.join().unwrap();
    unsafe { baka_engine_free(engine) };
}

#[test]
fn playback_metadata_retry_preserves_existing_quality_hashes_and_source_urls() {
    let script = r#"// @baka-provider 2
let calls=0; module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["entities.get", "media.resolve", "auth.status"],supportedQualities:['flac']},handlers:{entities:{get:async()=>({id:'wrong',platform:'wrong',token:'ready',
            qualities:{flac:{size:42,hash:null}},source:{flac:{size:84,url:null}}})},media:{resolve:async({entity:t,quality:q},sdk) =>{
            calls++;
            if(!t.token) throw Error('metadata token required');
            if(t.id!==42 || t.providerId!=='test.fixture' || t.qualities.flac.hash!=='HASH'
                || t.source.flac.url!=='https://example.test/original')
                throw Error('metadata refresh erased playback source fields');
            return {url:'https://example.test/audio.mp3'};
        }},auth:{status:()=>calls}}};"#;
    let sources = CString::new(json!({"test.fixture":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null());
    result(unsafe { baka_plugin_catalog(engine) });
    let resolved = call(
        engine,
        "__playbackResolve",
        json!([{
            "providerId":"test.fixture","track":{"providerId":"test.fixture","kind":"music","id":42,
                "qualities":{"flac":{"hash":"HASH"}},
                "source":{"flac":{"url":"https://example.test/original"}}},
            "preferred":"flac","fallback":false
        }]),
    );
    assert_eq!(resolved["quality"], "flac");
    assert_eq!(
        resolved["track"]["qualities"]["flac"],
        json!({"hash":"HASH","size":42})
    );
    assert_eq!(
        resolved["track"]["source"]["flac"]["url"],
        "https://example.test/original"
    );
    assert_eq!(call(engine, "auth.status", json!([])), 2);
    unsafe { baka_engine_free(engine) };
}

#[test]
fn bound_resolver_retains_context_and_probe_does_not_consume_plugin_budget() {
    let engine = engine();
    let native = unsafe { &*engine };
    let listener = native
        .rt
        .block_on(tokio::net::TcpListener::bind("127.0.0.1:0"))
        .unwrap();
    let url = format!("http://{}/audio.mp3", listener.local_addr().unwrap());
    let probes = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let seen = probes.clone();
    let app = axum::Router::new().route(
        "/audio.mp3",
        axum::routing::get(move || {
            let seen = seen.clone();
            async move {
                seen.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                tokio::time::sleep(Duration::from_millis(3300)).await;
                ""
            }
        }),
    );
    let server = native
        .rt
        .spawn(async move { axum::serve(listener, app).await.unwrap() });
    let manifest = json!({"apiVersion":2,"kind":"provider","id":"cc.baka.qq","sourceId":"qq.v1","name":"Fixture","author":"Tests","version":"1.0.0","capabilities":["media.prepare"],"supportedQualities":["flac","128k"]});
    let provider = "// @baka-provider 2\nmodule.exports={manifest:".to_owned()
        + &manifest.to_string()
        + ",handlers:{media:{prepare:({entity,quality})=>({owner:entity.id,quality})}}};";
    let resolver_manifest = json!({"apiVersion":2,"kind":"resolver","id":"test.resolver","sources":["qq.v1"],"name":"Resolver","author":"Tests","version":"1.0.0","capabilities":["media.resolve"]});
    let resolver = "// @baka-provider 2\nmodule.exports={manifest:".to_owned()
        + &resolver_manifest.to_string()
        + ",handlers:{media:{resolve:({providerId,sourceId,entity,quality,context})=>{if(providerId!=='cc.baka.qq'||sourceId!=='qq.v1'||context.owner!==entity.id||context.quality!==quality)throw Error('binding context lost');return {url:"
        + &json!(url).to_string()
        + ",quality}}}}};";
    let input=CString::new(json!({"plugins":[{"id":"cc.baka.qq","enabled":true,"variables":{},"source":provider},{"id":"test.resolver","enabled":true,"variables":{},"source":resolver}],"bindings":[{"providerId":"cc.baka.qq","resolverId":"test.resolver"}]}).to_string()).unwrap();
    result(unsafe { reload_plugins_impl(engine, input.as_ptr(), false) }.unwrap());
    native.plugin_network.configure(None, true).unwrap();
    let started = Instant::now();
    let resolved = call(
        engine,
        "__playbackResolve",
        json!([{
            "providerId":"cc.baka.qq","track":{"providerId":"cc.baka.qq","kind":"music","id":1},"preferred":"flac",
            "fallback":false
        }]),
    );
    assert_eq!(resolved["providerKind"], "resolver");
    assert_eq!(resolved["quality"], "flac");
    assert_eq!(resolved["source"]["url"], url);
    assert_eq!(probes.load(std::sync::atomic::Ordering::SeqCst), 1);
    assert!(started.elapsed() < Duration::from_secs(6));
    server.abort();
    unsafe { baka_engine_free(engine) };
}

#[test]
fn source_resolution_is_independent_of_metadata_and_times_out_after_three_seconds() {
    let script = r#"// @baka-provider 2
let infoStarted=false; module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["entities.get", "auth.status", "media.resolve"],supportedQualities:['flac','128k']},handlers:{entities:{get:async()=>{infoStarted=true;await new Promise(r=>setTimeout(r,4500));return {title:'Updated'}}},auth:{status:async()=>infoStarted},media:{resolve:async({entity:t,quality:q},sdk) =>{
            if(t.title!=='Original') throw Error('metadata changed source input');
            if(q==='flac') await new Promise(r=>setTimeout(r,8000));
            return {url:'https://example.test/'+q};
        }}}};"#;
    let sources = CString::new(json!({"test.fixture":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null());
    result(unsafe { baka_plugin_catalog(engine) });
    let address = engine as usize;
    let metadata = std::thread::spawn(move || {
        call(
            address as *mut BakaEngine,
            "__musicInfo",
            json!([{"providerId":"test.fixture","kind":"music","id":1}]),
        )
    });
    let deadline = Instant::now() + Duration::from_secs(2);
    while call(engine, "auth.status", json!([])) != true {
        assert!(Instant::now() < deadline);
        std::thread::sleep(Duration::from_millis(5));
    }
    let started = Instant::now();
    let resolved = call(
        engine,
        "__playbackResolve",
        json!([{
            "providerId":"test.fixture", "track":{"providerId":"test.fixture","kind":"music","id":1,"title":"Original"},
            "preferred":"flac", "fallback":false
        }]),
    );
    assert_eq!(resolved["quality"], "128k");
    assert_eq!(resolved["track"]["title"], "Original");
    assert!(started.elapsed() < Duration::from_secs(4));
    let timings = resolved["timings"].as_array().unwrap();
    assert!(!timings.iter().any(|t| t["stage"] == "__musicInfo"));
    assert_eq!(timings[0]["ok"], false);
    assert_eq!(timings[0]["quality"], "flac");
    assert_eq!(timings[0]["errorCode"], "media_resolve_timeout");
    assert!(timings[0]["ms"].as_u64().unwrap() >= 2900);
    assert_eq!(metadata.join().unwrap()["title"], "Updated");
    unsafe { baka_engine_free(engine) };
}

#[test]
fn playback_resolution_retains_redacted_preparation_failure_before_quality_fallback() {
    let script = r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["media.resolve"],supportedQualities:['flac','128k']},handlers:{media:{resolve:async({quality:q}) => q==='flac' ? {url:'https://private.test/audio?token=secret',ekey:'invalid'} : {url:'https://example.test/audio.mp3'}}}};"#;
    let sources = CString::new(json!({"test.fixture":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null());
    result(unsafe { baka_plugin_catalog(engine) });
    let resolved = call(
        engine,
        "__playbackResolve",
        json!([{
            "providerId":"test.fixture", "track":{"providerId":"test.fixture","kind":"music","id":1},
            "preferred":"flac", "fallback":false
        }]),
    );
    assert_eq!(resolved["quality"], "128k");
    let timings = resolved["timings"].as_array().unwrap();
    assert!(
        timings
            .iter()
            .any(|timing| timing["stage"] == "prepareSource"
                && timing["quality"] == "flac"
                && timing["ok"] == false
                && timing["errorCode"] == "media_decryption_failed")
    );
    assert!(
        timings
            .iter()
            .any(|timing| timing["stage"] == "prepareSource"
                && timing["quality"] == "128k"
                && timing["ok"] == true)
    );
    let diagnostic = resolved["timings"].to_string();
    for sensitive in ["secret", "private.test", "ekey", "https://"] {
        assert!(!diagnostic.contains(sensitive));
    }
    unsafe { baka_engine_free(engine) };
}

#[test]
fn ffi_requests_do_not_hold_a_global_network_lock() {
    let engine = engine();
    let address = engine as usize;
    let slow =
        std::thread::spawn(move || call(address as *mut BakaEngine, "auth.login", json!([])));
    let deadline = Instant::now() + Duration::from_secs(2);
    while call(engine, "auth.logout", json!([])) != true {
        assert!(Instant::now() < deadline);
        std::thread::sleep(Duration::from_millis(5));
    }
    let started = Instant::now();
    assert_eq!(call(engine, "auth.callback", json!([])), "fast");
    assert!(started.elapsed() < Duration::from_millis(200));
    assert_eq!(slow.join().unwrap(), "slow");
    unsafe { baka_engine_free(engine) };
}

#[test]
fn native_prefetch_is_bounded_and_reused_by_next_track() {
    let engine = engine();
    let tracks = json!([
        {"providerId":"test.fixture","kind":"music","id":1,"title":"One"},
        {"providerId":"test.fixture","kind":"music","id":2,"title":"Two"}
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
    assert_eq!(call(engine, "auth.status", json!([])), 1);
    request["fresh"] = json!(true);
    assert_eq!(
        call(engine, "__playbackResolve", json!([request]))["cacheHit"],
        false
    );
    assert_eq!(call(engine, "auth.status", json!([])), 2);
    unsafe { baka_engine_free(engine) };
}

#[test]
fn concurrent_ffi_results_remain_isolated_across_threads() {
    let engine = engine();
    let address = engine as usize;
    let workers: Vec<_> = (0..24)
        .map(|n| {
            std::thread::spawn(move || {
                assert_eq!(
                    call(
                        address as *mut BakaEngine,
                        "recognition.identify",
                        json!([n])
                    ),
                    n
                );
            })
        })
        .collect();
    for worker in workers {
        worker.join().unwrap();
    }
    unsafe { baka_engine_free(engine) };
}

#[test]
fn local_identity_never_uses_online_resolution_or_prefetch() {
    let engine = engine();
    call(
        engine,
        "__playbackQueue",
        json!([{"command":"replace","index":0,"tracks":[
            {"providerId":"test.fixture","kind":"music","id":1,"title":"Online"},
            {"providerId":"__local_library__","kind":"music","id":"track","assetId":"asset","title":"Local"}
        ]}]),
    );
    let token = call(engine, "__playbackBegin", json!([]));
    assert!(
        call(
            engine,
            "__playbackProgress",
            json!([{"token":token,
        "positionMs":45000,"durationMs":60000,"playing":true}])
        )
        .is_null()
    );
    let platform = CString::new("").unwrap();
    let entry = CString::new("__playbackResolve").unwrap();
    let args = CString::new(
        json!([{"providerId":"__local_library__",
        "track":{"providerId":"test.fixture","kind":"music","id":"track"},"fallback":true}])
        .to_string(),
    )
    .unwrap();
    let response = unsafe { baka_call(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) };
    assert!(response.is_null());
    assert!(take_last_error().contains("local_playback_requires_library_resolver"));
    assert_eq!(call(engine, "auth.status", json!([])), 0);
    unsafe { baka_engine_free(engine) };
}

fn workspace_command(engine: *mut BakaEngine, command: Value) -> Value {
    let engine = unsafe { &*engine };
    engine
        .plugin_network
        .workspace
        .command_observe(json!({"version":1,"command":command}), |guard| {
            engine.apply_plugin_policy(guard)
        })
        .unwrap()
}
fn workspace_transition(engine: *mut BakaEngine, transition: Value) {
    let revision = workspace_command(engine, json!({"op":"snapshot"}))["revision"].clone();
    workspace_command(
        engine,
        json!({"op":"commit","revision":revision,"transition":transition}),
    );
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
    let mut request = json!({"providerId":"test.fixture","track":{"providerId":"test.fixture","kind":"music","id":1,"title":"Original"},"preferred":"128k","fallback":false});
    assert_eq!(
        call(engine, "__playbackResolve", json!([request.clone()]))["cacheHit"],
        false
    );
    workspace_command(engine, json!({"op":"restore","preferences":null}));
    assert!(resolve_failure(engine, request.clone()).contains("workspace_permit_required"));
    workspace_transition(engine, json!({"type":"unlock","confirmed":true}));
    workspace_transition(engine, json!({"type":"switch","mode":"online"}));
    request["permit"] = stream_permit(engine);
    assert_eq!(
        call(engine, "__playbackResolve", json!([request.clone()]))["cacheHit"],
        false
    );
    assert_eq!(
        call(engine, "__playbackResolve", json!([request.clone()]))["cacheHit"],
        true
    );
    assert_eq!(call(engine, "auth.status", json!([])), 1);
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
    assert_eq!(
        call(engine, "__playbackResolve", json!([current]))["cacheHit"],
        false
    );
    // Fresh epoch owns a fresh host; only its one uncached resolve executed.
    assert_eq!(call(engine, "auth.status", json!([])), 1);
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
        socket
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        let mut bytes = [0; 4096];
        assert!(socket.read(&mut bytes).unwrap() > 0);
        seen_tx.send(()).unwrap();
        release_rx.recv_timeout(Duration::from_secs(5)).unwrap();
        let _ = socket
            .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 4\r\nConnection: close\r\n\r\nfLaC");
    });
    let script = format!(
        "// @baka-provider 2\nmodule.exports={{manifest:{{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"media.resolve\"],supportedQualities:['128k']}},handlers:{{media:{{resolve:async()=>({{url:{}}})}}}}}};",
        json!(endpoint)
    );
    let sources = CString::new(json!({"test.fixture":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null());
    result(unsafe { baka_plugin_catalog(engine) });
    workspace_command(engine, json!({"op":"restore","preferences":null}));
    workspace_transition(engine, json!({"type":"unlock","confirmed":true}));
    workspace_transition(engine, json!({"type":"switch","mode":"online"}));
    let permit = stream_permit(engine);
    let address = engine as usize;
    let worker = std::thread::spawn(move || {
        resolve_failure(
            address as *mut BakaEngine,
            json!({"providerId":"test.fixture","track":{"providerId":"test.fixture","kind":"music","id":1},"preferred":"128k","fallback":false,"softwareFlac":true,"permit":permit}),
        )
    });
    seen_rx.recv_timeout(Duration::from_secs(5)).unwrap();
    workspace_transition(engine, json!({"type":"switch","mode":"local"}));
    let started = Instant::now();
    assert!(
        worker
            .join()
            .unwrap()
            .contains("workspace_request_cancelled")
    );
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
            let app = axum::Router::new().route(
                "/audio.wav",
                axum::routing::get(move |headers: axum::http::HeaderMap| async move {
                    assert_eq!(headers.get("referer").unwrap(), "https://provider.test/");
                    seen.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                    ([("content-type", "audio/wav")], "testpcm")
                }),
            );
            axum::serve(tokio::net::TcpListener::from_std(listener).unwrap(), app)
                .with_graceful_shutdown(async {
                    let _ = stop_rx.await;
                })
                .await
                .unwrap();
        });
    });
    let script = format!(
        "// @baka-provider 2\nmodule.exports={{manifest:{{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"media.resolve\"],supportedQualities:['128k']}},handlers:{{media:{{resolve:async()=>({{url:{},headers:{{Referer:'https://provider.test/'}}}})}}}}}};",
        json!(endpoint)
    );
    let sources = CString::new(json!({"test.fixture":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null());
    result(unsafe { baka_plugin_catalog(engine) });
    workspace_command(engine, json!({"op":"restore","preferences":null}));
    workspace_transition(engine, json!({"type":"unlock","confirmed":true}));
    workspace_transition(engine, json!({"type":"switch","mode":"online"}));
    let source = call(
        engine,
        "__playbackResolve",
        json!([{"providerId":"test.fixture","track":{"providerId":"test.fixture","kind":"music","id":1},
        "preferred":"128k","fallback":false,"permit":stream_permit(engine)}]),
    );
    let media = &source["source"];
    let url = media["url"].as_str().unwrap();
    assert!(url.starts_with("http://127.0.0.1:"));
    assert_ne!(url, endpoint);
    assert_eq!(media["headers"], json!({}));
    assert_eq!(calls.load(std::sync::atomic::Ordering::SeqCst), 0);
    let native = unsafe { &*engine };
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let response = native
        .rt
        .block_on(async { client.get(url).send().await.unwrap() });
    assert_eq!(
        response.status(),
        200,
        "origin calls={}",
        calls.load(std::sync::atomic::Ordering::SeqCst)
    );
    let body = native
        .rt
        .block_on(async { response.bytes().await.unwrap() });
    assert_eq!(body.as_ref(), b"testpcm");
    stop_tx.send(()).unwrap();
    server.join().unwrap();
    workspace_transition(engine, json!({"type":"switch","mode":"local"}));
    workspace_transition(engine, json!({"type":"switch","mode":"online"}));
    assert_eq!(
        native
            .rt
            .block_on(async { client.get(url).send().await.unwrap().status() }),
        403
    );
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
        assert!(
            unsafe { baka_call(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) }
                .is_null()
        );
        assert_eq!(
            take_last_error(),
            "workspace_current_stream_requires_installed_playback"
        );
        assert_eq!(
            workspace_command(engine, json!({"op":"snapshot"})),
            previous
        );
    }
    unsafe { baka_engine_free(engine) };
}

#[test]
fn raw_workspace_task_whitelists_require_native_owner_selection() {
    let engine = engine();
    workspace_command(engine, json!({"op":"restore","preferences":null}));
    workspace_transition(engine, json!({"type":"unlock","confirmed":true}));
    workspace_transition(engine, json!({"type":"switch","mode":"online"}));
    let before = workspace_command(engine, json!({"op":"snapshot"}));
    for op in ["prepare", "commit"] {
        let args = json!([{"version":1,"command":{"op":op,"revision":before["revision"],
            "transition":{"type":"continueTasks","stream":{},"downloads":[]}}}]);
        assert_eq!(
            playback_owner_call(engine, "__workspace", args).unwrap_err(),
            "workspace_current_tasks_requires_native_owner"
        );
        assert_eq!(workspace_command(engine, json!({"op":"snapshot"})), before);
    }
    unsafe { baka_engine_free(engine) };
}

fn playback_owner_call(engine: *mut BakaEngine, entry: &str, args: Value) -> Result<Value, String> {
    let platform = CString::new("").unwrap();
    let entry = CString::new(entry).unwrap();
    let args = CString::new(args.to_string()).unwrap();
    let response = unsafe { baka_call(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) };
    if response.is_null() {
        Err(take_last_error())
    } else {
        Ok(result(response))
    }
}

#[test]
fn installed_playback_selects_its_cached_chain_and_releases_only_its_session() {
    use std::sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
    };
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    listener.set_nonblocking(true).unwrap();
    let endpoint = format!("http://{}", listener.local_addr().unwrap());
    let calls = Arc::new(AtomicUsize::new(0));
    let seen = calls.clone();
    let (stop_tx, stop_rx) = tokio::sync::oneshot::channel::<()>();
    let server = std::thread::spawn(move || {
        tokio::runtime::Runtime::new()
            .unwrap()
            .block_on(async move {
                let app = axum::Router::new().route(
                    "/{track}",
                    axum::routing::get(move || async move {
                        seen.fetch_add(1, Ordering::SeqCst);
                        ([("content-type", "audio/wav")], "testpcm")
                    }),
                );
                axum::serve(tokio::net::TcpListener::from_std(listener).unwrap(), app)
                    .with_graceful_shutdown(async {
                        let _ = stop_rx.await;
                    })
                    .await
                    .unwrap();
            });
    });
    let script = format!(
        "// @baka-provider 2\nmodule.exports={{manifest:{{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"media.resolve\"],supportedQualities:['128k']}},handlers:{{media:{{resolve:async ({{entity:t}},sdk) =>({{url:{}+'/'+t.id+'.wav'}})}}}}}};",
        json!(endpoint)
    );
    let sources = CString::new(json!({"test.fixture":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null());
    result(unsafe { baka_plugin_catalog(engine) });
    workspace_command(engine, json!({"op":"restore","preferences":null}));
    workspace_transition(engine, json!({"type":"unlock","confirmed":true}));
    workspace_transition(engine, json!({"type":"switch","mode":"online"}));
    let begin = || {
        playback_owner_call(engine, "__playbackBegin", json!([]))
            .unwrap()
            .as_u64()
            .unwrap()
    };
    let first = begin();
    let request = |token, id, prefetch| json!({"providerId":"test.fixture","track":{"providerId":"test.fixture","kind":"music","id":id},"preferred":"128k","fallback":false,"token":token,"prefetch":prefetch,"permit":stream_permit(engine)});
    let current = call(
        engine,
        "__playbackResolve",
        json!([request(first, 1, false)]),
    );
    let url = current["source"]["url"].as_str().unwrap().to_owned();
    let prefetch = call(
        engine,
        "__playbackResolve",
        json!([request(first, 2, true)]),
    );
    let other = prefetch["source"]["url"].as_str().unwrap();
    let identity = json!({"providerId":"test.fixture","kind":"music","id":1});
    let acknowledgement =
        |token, track: Value, url: &str| json!([{"token":token,"track":track,"url":url}]);
    let continue_command = |op: &str, session: u64| {
        let mut command = json!({"op":op,"transition":{"type":"continueCurrent","playbackSession":session.to_string()}});
        if op == "commit" {
            command["revision"] =
                workspace_command(engine, json!({"op":"snapshot"}))["revision"].clone();
        }
        json!([{"version":1,"command":command}])
    };
    assert!(
        playback_owner_call(engine, "__workspace", continue_command("prepare", first)).is_err()
    );
    assert!(
        playback_owner_call(
            engine,
            "__playbackInstalled",
            acknowledgement(first, identity.clone(), other)
        )
        .is_err()
    );
    assert!(
        playback_owner_call(
            engine,
            "__playbackInstalled",
            acknowledgement(
                first,
                json!({"providerId":"test.fixture","kind":"music","id":2}),
                &url
            )
        )
        .is_err()
    );
    playback_owner_call(
        engine,
        "__playbackInstalled",
        acknowledgement(first, identity.clone(), &url),
    )
    .unwrap();
    // Online cache reuse still needs a new installed-source acknowledgement.
    let selected = begin();
    assert!(
        playback_owner_call(
            engine,
            "__playbackInstalled",
            acknowledgement(first, identity.clone(), &url)
        )
        .is_err()
    );
    assert!(
        playback_owner_call(engine, "__workspace", continue_command("prepare", first)).is_err()
    );
    let cached = call(
        engine,
        "__playbackResolve",
        json!([request(selected, 1, false)]),
    );
    assert_eq!(cached["cacheHit"], true);
    assert_eq!(cached["source"]["url"], url);
    assert!(
        playback_owner_call(engine, "__workspace", continue_command("prepare", selected)).is_err()
    );
    playback_owner_call(
        engine,
        "__playbackInstalled",
        acknowledgement(selected, identity.clone(), &url),
    )
    .unwrap();
    let prepared =
        playback_owner_call(engine, "__workspace", continue_command("prepare", selected)).unwrap();
    assert_eq!(
        prepared["currentStream"]["playbackSession"],
        selected.to_string()
    );
    assert_eq!(prepared["currentStream"]["track"], identity);
    assert_eq!(
        workspace_command(engine, json!({"op":"snapshot"}))["activeMode"],
        "online"
    );
    playback_owner_call(engine, "__workspace", continue_command("commit", selected)).unwrap();
    assert_eq!(
        workspace_command(engine, json!({"op":"snapshot"}))["networkAllowed"],
        false
    );
    let native = unsafe { &*engine };
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let fetch = |url: &str| {
        native
            .rt
            .block_on(async { client.get(url).send().await.unwrap() })
    };
    let response = fetch(&url);
    assert_eq!(response.status(), 200);
    assert_eq!(
        native.rt.block_on(response.bytes()).unwrap().as_ref(),
        b"testpcm"
    );
    let count = calls.load(Ordering::SeqCst);
    assert_eq!(fetch(other).status(), 403);
    assert_eq!(calls.load(Ordering::SeqCst), count);
    playback_owner_call(engine, "__playbackReleased", json!([{"token":first}])).unwrap();
    assert_eq!(fetch(&url).status(), 200);
    playback_owner_call(engine, "__playbackReleased", json!([{"token":selected}])).unwrap();
    assert_eq!(fetch(&url).status(), 403);
    assert_eq!(
        workspace_command(engine, json!({"op":"snapshot"}))["currentStream"],
        Value::Null
    );
    workspace_transition(engine, json!({"type":"switch","mode":"online"}));
    let latest = begin();
    let fresh = call(
        engine,
        "__playbackResolve",
        json!([request(latest, 1, false)]),
    );
    let latest_url = fresh["source"]["url"].as_str().unwrap();
    assert_ne!(latest_url, url);
    playback_owner_call(
        engine,
        "__playbackInstalled",
        acknowledgement(latest, identity, latest_url),
    )
    .unwrap();
    playback_owner_call(engine, "__workspace", continue_command("commit", latest)).unwrap();
    playback_owner_call(engine, "__playbackReleased", json!([{"token":selected}])).unwrap();
    assert_eq!(fetch(latest_url).status(), 200);
    begin(); // Cancellation/new selection closes the exception synchronously.
    assert_eq!(fetch(latest_url).status(), 403);
    assert!(
        playback_owner_call(engine, "__workspace", continue_command("prepare", latest)).is_err()
    );
    drop(client);
    unsafe { baka_engine_free(engine) };
    stop_tx.send(()).unwrap();
    server.join().unwrap();
}

#[test]
fn failed_installation_release_rejects_its_late_acknowledgement() {
    let engine = engine();
    workspace_command(engine, json!({"op":"restore","preferences":null}));
    workspace_transition(engine, json!({"type":"unlock","confirmed":true}));
    workspace_transition(engine, json!({"type":"switch","mode":"online"}));
    let token = playback_owner_call(engine, "__playbackBegin", json!([])).unwrap();
    let source = call(
        engine,
        "__playbackResolve",
        json!([{"providerId":"test.fixture","track":{"providerId":"test.fixture","kind":"music","id":1},"preferred":"128k","fallback":false,"token":token,"permit":stream_permit(engine)}]),
    );
    playback_owner_call(engine, "__playbackReleased", json!([{"token":token}])).unwrap();
    assert!(playback_owner_call(engine,"__playbackInstalled",json!([{"token":token,"track":{"providerId":"test.fixture","kind":"music","id":1},"url":source["source"]["url"]}])).is_err());
    unsafe { baka_engine_free(engine) };
}

#[test]
fn concurrent_selection_cannot_leave_a_lease_for_the_previous_installed_song() {
    for _ in 0..12 {
        let engine = engine();
        workspace_command(engine, json!({"op":"restore","preferences":null}));
        workspace_transition(engine, json!({"type":"unlock","confirmed":true}));
        workspace_transition(engine, json!({"type":"switch","mode":"online"}));
        let token = playback_owner_call(engine, "__playbackBegin", json!([])).unwrap();
        let source = call(
            engine,
            "__playbackResolve",
            json!([{"providerId":"test.fixture","track":{"providerId":"test.fixture","kind":"music","id":1},"preferred":"128k","fallback":false,"token":token,"permit":stream_permit(engine)}]),
        );
        playback_owner_call(engine,"__playbackInstalled",json!([{"token":token,"track":{"providerId":"test.fixture","kind":"music","id":1},"url":source["source"]["url"]}])).unwrap();
        let revision = workspace_command(engine, json!({"op":"snapshot"}))["revision"].clone();
        let command = json!([{"version":1,"command":{"op":"commit","revision":revision,"transition":{"type":"continueCurrent","playbackSession":token.as_u64().unwrap().to_string()}}}]);
        let barrier = std::sync::Arc::new(std::sync::Barrier::new(3));
        let address = engine as usize;
        let start = barrier.clone();
        let selection = std::thread::spawn(move || {
            start.wait();
            playback_owner_call(address as *mut BakaEngine, "__playbackBegin", json!([])).unwrap()
        });
        let start = barrier.clone();
        let continuation = std::thread::spawn(move || {
            start.wait();
            playback_owner_call(address as *mut BakaEngine, "__workspace", command)
        });
        barrier.wait();
        selection.join().unwrap();
        let _ = continuation.join().unwrap(); // Both serial outcomes are valid.
        assert_eq!(
            workspace_command(engine, json!({"op":"snapshot"}))["currentStream"],
            Value::Null
        );
        unsafe { baka_engine_free(engine) };
    }
}
