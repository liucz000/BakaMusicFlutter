use super::*;
use serde_json::{Value, json};
use std::{
    ffi::CString,
    sync::{Arc, Mutex},
    time::Duration,
};
struct Engine(*mut BakaEngine);
impl Drop for Engine {
    fn drop(&mut self) {
        unsafe { baka_engine_free(self.0) };
    }
}
fn invoke(engine: &Engine, entry: &str, args: Value) -> Result<Value, String> {
    let platform = CString::new("").unwrap();
    let entry = CString::new(entry).unwrap();
    let args = CString::new(args.to_string()).unwrap();
    let ptr = unsafe { call_impl(engine.0, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) }?;
    let json = unsafe { CString::from_raw(ptr) };
    Ok(serde_json::from_str(json.to_str().unwrap()).unwrap())
}
fn policy(engine: &Engine, command: Value) -> Value {
    invoke(
        engine,
        "__workspace",
        json!([{"version":1,"command":command}]),
    )
    .unwrap()
}
fn switch(engine: &Engine, transition: Value) {
    let revision = policy(engine, json!({"op":"snapshot"}))["revision"].clone();
    policy(
        engine,
        json!({"op":"commit","revision":revision,"transition":transition}),
    );
}
fn setup() -> (Engine, String) {
    let source = r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["media.resolve", "media.video", "search"]},handlers:{media:{resolve:async({entity:track,quality:q},sdk) =>{
        let text;
        try{text=(await sdk.http.request({url:track.api,responseType:'text'})).body;}catch(e){if(track.backup)await sdk.http.request({url:track.backup});throw e;}
        return {url:text,quality:q};},video:async({entity:track,quality:q},sdk) =>({url:(await sdk.http.request({url:track.api,responseType:'text'})).body,quality:q})},search:()=>42}};"#;
    setup_source(source)
}
fn setup_source(source: &str) -> (Engine, String) {
    let sources = CString::new(json!({"test.fixture":source}).to_string()).unwrap();
    let engine = Engine(unsafe { baka_engine_new(sources.as_ptr()) });
    assert!(!engine.0.is_null(), "{}", take_last_error());
    policy(&engine, json!({"op":"restore","preferences":null}));
    switch(&engine, json!({"type":"unlock","confirmed":true}));
    switch(&engine, json!({"type":"switch","mode":"online"}));
    let permit = policy(&engine, json!({"op":"permit","capability":"download"}));
    let lease=invoke(&engine,"__workspaceDownloadTask",json!([{"version":1,"command":{"op":"start","taskId":"task","generation":"0","permit":permit}}])).unwrap()["lease"].as_str().unwrap().to_owned();
    (engine, lease)
}
#[test]
fn selected_source_contexts_use_original_task_http_without_opening_generic_plugin() {
    let rt = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .unwrap();
    let paths = Arc::new(Mutex::new(Vec::new()));
    let seen = paths.clone();
    let (address, stop, server) = rt.block_on(async {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let app = axum::Router::new().fallback(axum::routing::get(move |uri: axum::http::Uri| {
            let seen = seen.clone();
            async move {
                seen.lock().unwrap().push(uri.path().to_owned());
                if uri.path() == "/redirect" {
                    axum::response::Response::builder()
                        .status(302)
                        .header("location", "/source")
                        .body(axum::body::Body::empty())
                        .unwrap()
                } else {
                    axum::response::Response::builder()
                        .header("content-type", "text/plain")
                        .body(axum::body::Body::from("https://audio.test/track.mp4"))
                        .unwrap()
                }
            }
        }));
        let (stop, closed) = tokio::sync::oneshot::channel();
        let server = tokio::spawn(async move {
            axum::serve(listener, app)
                .with_graceful_shutdown(async {
                    let _ = closed.await;
                })
                .await
                .unwrap();
        });
        (address, stop, server)
    });
    let (engine, lease) = setup();
    let native = unsafe { &*engine.0 };
    let root = native.download_tasks.lock().unwrap().guard(&lease).unwrap();
    let revision = policy(&engine, json!({"op":"snapshot"}))["revision"].clone();
    native.plugin_network.workspace.command(json!({"version":1,"command":{"op":"commit","revision":revision,"transition":{"type":"continueTasks","stream":null,"downloads":[root.current_download().unwrap()]}}})).unwrap();
    assert!(!native.plugin_network.workspace.allowed());
    for (kind, lx) in [("audio", false), ("audio", true), ("video", false)] {
        let result=invoke(&engine,"__downloadSource",json!([{"taskLease":lease,"providerId":"test.fixture","kind":kind,"args":[{"providerId":"test.fixture","kind":"music","id":1,"api":format!("http://{address}/redirect"),"lx":lx},if kind=="video" {"1080p"}else{"128k"}]}])).unwrap();
        assert_eq!(result["url"], "https://audio.test/track.mp4");
    }
    assert!(
        native
            .plugin_network
            .workspace
            .admit(baka_core::workspace::NetworkCapability::Plugin)
            .is_err()
    );
    assert!(
        invoke(
            &engine,
            "__downloadSource",
            json!([{"taskLease":lease,"providerId":"test.fixture","kind":"search","args":[{},"128k"]}])
        )
        .is_err()
    );
    invoke(
        &engine,
        "__workspaceDownloadTask",
        json!([{"version":1,"command":{"op":"release","lease":lease}}]),
    )
    .unwrap();
    assert!(
        invoke(
            &engine,
            "__downloadSource",
            json!([{"taskLease":lease,"providerId":"test.fixture","kind":"audio","args":[{},"128k"]}])
        )
        .is_err()
    );
    assert_eq!(
        *paths.lock().unwrap(),
        vec![
            "/redirect",
            "/source",
            "/redirect",
            "/source",
            "/redirect",
            "/source"
        ]
    );
    // A fresh independent package context retains the same task transport.
    let (independent_engine, independent_lease) = setup();
    let independent_native = unsafe { &*independent_engine.0 };
    let independent_root = independent_native
        .download_tasks
        .lock()
        .unwrap()
        .guard(&independent_lease)
        .unwrap();
    let revision = policy(&independent_engine, json!({"op":"snapshot"}))["revision"].clone();
    independent_native.plugin_network.workspace.command(json!({"version":1,"command":{"op":"commit","revision":revision,"transition":{"type":"continueTasks","stream":null,"downloads":[independent_root.current_download().unwrap()]}}})).unwrap();
    let began = std::time::Instant::now();
    let result=invoke(&independent_engine,"__downloadSource",json!([{"taskLease":independent_lease,"providerId":"test.fixture","kind":"audio","args":[{"providerId":"test.fixture","kind":"music","id":1,"api":format!("http://{address}/redirect")},"128k"]}])).unwrap();
    assert_eq!(result["url"], "https://audio.test/track.mp4");
    assert!(
        began.elapsed() < Duration::from_secs(3),
        "resolution waited for deadline wakeup"
    );
    drop(independent_engine);
    drop(engine);
    stop.send(()).unwrap();
    rt.block_on(async {
        tokio::time::timeout(Duration::from_secs(5), server)
            .await
            .expect("fixture server did not close")
            .unwrap();
    });
}
#[test]
fn owner_release_cancels_resolver_body_without_fallback() {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let rt = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .unwrap();
    let (address,started,release,server)=rt.block_on(async{
        let listener=tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();let address=listener.local_addr().unwrap();
        let (tx,started)=std::sync::mpsc::channel();let (release,closed)=tokio::sync::oneshot::channel();
        let server=tokio::spawn(async move {let(mut socket,_)=listener.accept().await.unwrap();let mut request=Vec::new();loop{let byte=socket.read_u8().await.unwrap();request.push(byte);if request.ends_with(b"\r\n\r\n"){break;}}
            socket.write_all(b"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 1000\r\nConnection: close\r\n\r\npartial").await.unwrap();tx.send(()).unwrap();let _=closed.await;
            assert!(tokio::time::timeout(Duration::from_millis(100),listener.accept()).await.is_err());
        });(address,started,release,server)
    });
    let (engine, lease) = setup();
    let pointer = engine.0 as usize;
    let token = lease.clone();
    let worker = std::thread::spawn(move || {
        invoke_borrow(&EngineBorrow(pointer as *mut BakaEngine), token, address)
    });
    started.recv_timeout(Duration::from_secs(5)).unwrap();
    invoke(
        &engine,
        "__workspaceDownloadTask",
        json!([{"version":1,"command":{"op":"release","lease":lease}}]),
    )
    .unwrap();
    assert!(worker.join().unwrap().is_err());
    release.send(()).unwrap();
    rt.block_on(async {
        tokio::time::timeout(Duration::from_secs(5), server)
            .await
            .expect("fixture server did not close")
            .unwrap();
    });
    struct EngineBorrow(*mut BakaEngine);
    fn invoke_borrow(
        engine: &EngineBorrow,
        token: String,
        address: std::net::SocketAddr,
    ) -> Result<Value, String> {
        let platform = CString::new("").unwrap();
        let entry = CString::new("__downloadSource").unwrap();
        let args=CString::new(json!([{"taskLease":token,"providerId":"test.fixture","kind":"audio","args":[{"providerId":"test.fixture","kind":"music","id":1,"api":format!("http://{address}/pending"),"backup":format!("http://{address}/backup")},"128k"]}]).to_string()).unwrap();
        let ptr = unsafe { call_impl(engine.0, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) }?;
        let json = unsafe { CString::from_raw(ptr) };
        Ok(serde_json::from_str(json.to_str().unwrap()).unwrap())
    }
}

#[test]
fn unresolved_plugin_deadline_releases_context_and_allows_fresh_resolution() {
    let (engine, lease) = setup_source(
        "// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"media.resolve\"]},handlers:{media:{resolve:({entity:t},sdk) =>t.wait?new Promise(()=>{}):{url:'https://audio.test/ok.mp3'}}}};",
    );
    let native = unsafe { &*engine.0 };
    let request = json!({"taskLease":lease,"providerId":"test.fixture","kind":"audio","args":[{"providerId":"test.fixture","kind":"music","id":1,"wait":true},"128k"]});
    let began = std::time::Instant::now();
    assert!(
        download_source::command_with_budget(native, &request, Duration::from_millis(80))
            .unwrap_err()
            .contains("timed out")
    );
    assert!(began.elapsed() < Duration::from_secs(3));
    let result = invoke(
        &engine,
        "__downloadSource",
        json!([{"taskLease":lease,"providerId":"test.fixture","kind":"audio","args":[{"providerId":"test.fixture","kind":"music","id":1},"128k"]}]),
    )
    .unwrap();
    assert_eq!(result["url"], "https://audio.test/ok.mp3");
}

#[test]
fn task_lyrics_preserve_enrichment_and_export_without_a_generic_plugin_permit() {
    let (engine, lease) = setup_source(
        r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["entities.get", "lyrics.get"]},handlers:{entities:{get:({entity:t},sdk) =>({...t,providerToken:'ready'})},lyrics:{get:({entity:t},sdk) =>t.providerToken?{rawLrc:'[00:01.00]Hello',translation:'[00:01.00]Translated'}:{rawLrc:''}
    }}};"#,
    );
    let native = unsafe { &*engine.0 };
    let root = native.download_tasks.lock().unwrap().guard(&lease).unwrap();
    let revision = policy(&engine, json!({"op":"snapshot"}))["revision"].clone();
    native.plugin_network.workspace.command(json!({"version":1,"command":{"op":"commit","revision":revision,"transition":{"type":"continueTasks","stream":null,"downloads":[root.current_download().unwrap()]}}})).unwrap();
    assert!(!native.plugin_network.workspace.allowed());
    let result = invoke(
        &engine,
        "__downloadSource",
        json!([{"taskLease":lease,"providerId":"test.fixture","kind":"lyric","args":[{"providerId":"test.fixture","kind":"music","id":7}]}]),
    )
    .unwrap();
    assert!(result["downloadLrc"].as_str().unwrap().contains("Hello"));
    assert!(
        result["downloadLrc"]
            .as_str()
            .unwrap()
            .contains("Translated")
    );
    assert!(!result["parsedLines"].as_array().unwrap().is_empty());
    for args in [json!([]), json!([{}, "128k"]), json!(["invalid"])] {
        assert!(
            invoke(
                &engine,
                "__downloadSource",
                json!([{"taskLease":lease,"providerId":"test.fixture","kind":"lyric","args":args}])
            )
            .is_err()
        );
    }
    invoke(
        &engine,
        "__workspaceDownloadTask",
        json!([{"version":1,"command":{"op":"release","lease":lease}}]),
    )
    .unwrap();
    assert!(
        invoke(
            &engine,
            "__downloadSource",
            json!([{"taskLease":lease,"providerId":"test.fixture","kind":"lyric","args":[{}]}])
        )
        .is_err()
    );
}

#[test]
fn task_lyric_release_cancels_body_while_online_and_blocks_plugin_fallback() {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let rt = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .unwrap();
    let (address, started, release, server) = rt.block_on(async {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let (tx, started) = std::sync::mpsc::channel();
        let (release, closed) = tokio::sync::oneshot::channel();
        let server = tokio::spawn(async move {
            let (mut socket, _) = listener.accept().await.unwrap();
            let mut request = Vec::new();
            loop { request.push(socket.read_u8().await.unwrap()); if request.ends_with(b"\r\n\r\n") {break;} }
            socket.write_all(b"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 1000\r\nConnection: close\r\n\r\npartial").await.unwrap();
            tx.send(()).unwrap();
            let _ = closed.await;
            assert!(tokio::time::timeout(Duration::from_millis(150),listener.accept()).await.is_err());
        });
        (address, started, release, server)
    });
    let (engine, lease) = setup_source(
        r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["lyrics.get"]},handlers:{lyrics:{get:async ({entity:t},sdk) =>{
        try{return {rawLrc:(await sdk.http.request({url:t.api,responseType:'text'})).body};}catch(e){await sdk.http.request({url:t.backup});throw e;}
    }}}};"#,
    );
    let pointer = engine.0 as usize;
    let token = lease.clone();
    let worker = std::thread::spawn(move || {
        let platform = CString::new("").unwrap();
        let entry = CString::new("__downloadSource").unwrap();
        let args = CString::new(json!([{"taskLease":token,"providerId":"test.fixture","kind":"lyric","args":[{"providerId":"test.fixture","kind":"music","id":1,"api":format!("http://{address}/lyric"),"backup":format!("http://{address}/fallback")}]}]).to_string()).unwrap();
        match unsafe {
            call_impl(
                pointer as *mut BakaEngine,
                platform.as_ptr(),
                entry.as_ptr(),
                args.as_ptr(),
            )
        } {
            Ok(ptr) => {
                unsafe {
                    drop(CString::from_raw(ptr));
                }
                false
            }
            Err(_) => true,
        }
    });
    started.recv_timeout(Duration::from_secs(5)).unwrap();
    invoke(
        &engine,
        "__workspaceDownloadTask",
        json!([{"version":1,"command":{"op":"release","lease":lease}}]),
    )
    .unwrap();
    assert!(worker.join().unwrap());
    assert!(unsafe { &*engine.0 }.plugin_network.workspace.allowed());
    release.send(()).unwrap();
    rt.block_on(async {
        tokio::time::timeout(Duration::from_secs(5), server)
            .await
            .unwrap()
            .unwrap();
    });
}
