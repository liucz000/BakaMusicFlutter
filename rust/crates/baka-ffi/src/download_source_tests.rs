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
    let source = r#"const axios=require('axios');module.exports={platform:'Task Sources',getMediaSource:async(track,q)=>{
        let text;
        if(track.lx){const result=JSON.parse(await __baka.lx_http(1,JSON.stringify({url:track.api,method:'get',headers:{},body:null,body_hex:null,form:null,form_data:null,timeout_ms:20000})));if(result.error)throw new Error(result.error);text=Buffer.from(result.raw,'hex').toString('utf8');}
        else {try{text=(await axios.get(track.api)).data;}catch(e){if(track.backup)await axios.get(track.backup);throw e;}}
        return {url:text,quality:q};},getMvSource:async(track,q)=>({url:(await axios.get(track.api)).data,quality:q}),search:()=>42};"#;
    setup_source(source)
}
fn setup_source(source: &str) -> (Engine, String) {
    setup_source_kind(source, "native")
}
fn setup_source_kind(source: &str, kind: &str) -> (Engine, String) {
    let sources = CString::new(
        if kind == "native" {
            json!({"test":source})
        } else {
            json!({})
        }
        .to_string(),
    )
    .unwrap();
    let engine = Engine(unsafe { baka_engine_new(sources.as_ptr()) });
    if engine.0.is_null() {
        panic!("engine setup failed: {}", take_last_error());
    }
    policy(&engine, json!({"op":"restore","preferences":null}));
    switch(&engine, json!({"type":"unlock","confirmed":true}));
    switch(&engine, json!({"type":"switch","mode":"online"}));
    if kind == "lx" {
        let permit = policy(&engine, json!({"op":"permit","capability":"plugin"}));
        let input = CString::new(json!({"workspacePermit":permit,"plugins":[{"platform":"test","kind":"lx","source":source}]}).to_string()).unwrap();
        let result = unsafe { reload_plugins_impl(engine.0, input.as_ptr(), false) }.unwrap();
        unsafe {
            drop(CString::from_raw(result));
        }
    }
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
    native.lx_network.workspace.command(json!({"version":1,"command":{"op":"commit","revision":revision,"transition":{"type":"continueTasks","stream":null,"downloads":[root.current_download().unwrap()]}}})).unwrap();
    assert!(!native.lx_network.workspace.allowed());
    for (kind, lx) in [("audio", false), ("audio", true), ("video", false)] {
        let result=invoke(&engine,"__downloadSource",json!([{"taskLease":lease,"platform":"test","kind":kind,"args":[{"api":format!("http://{address}/redirect"),"lx":lx},if kind=="video" {"1080p"}else{"128k"}]}])).unwrap();
        assert_eq!(result["url"], "https://audio.test/track.mp4");
    }
    assert!(
        native
            .lx_network
            .workspace
            .admit(baka_core::workspace::NetworkCapability::Plugin)
            .is_err()
    );
    assert!(
        invoke(
            &engine,
            "__downloadSource",
            json!([{"taskLease":lease,"platform":"test","kind":"search","args":[{},"128k"]}])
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
            json!([{"taskLease":lease,"platform":"test","kind":"audio","args":[{},"128k"]}])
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
    // The real LX adapter also loads independently with the same task network.
    let script = format!(
        "lx.on('request',()=>new Promise((resolve,reject)=>lx.request('http://{address}/redirect',{{}},(e,r,b)=>e?reject(e):resolve(b))));lx.send('inited',{{sources:{{tx:{{actions:['musicUrl'],qualitys:['128k']}}}}}});"
    );

    let (lx_engine, lx_lease) = setup_source_kind(&script, "lx");

    let lx_native = unsafe { &*lx_engine.0 };
    let lx_root = lx_native
        .download_tasks
        .lock()
        .unwrap()
        .guard(&lx_lease)
        .unwrap();
    let revision = policy(&lx_engine, json!({"op":"snapshot"}))["revision"].clone();
    lx_native.lx_network.workspace.command(json!({"version":1,"command":{"op":"commit","revision":revision,"transition":{"type":"continueTasks","stream":null,"downloads":[lx_root.current_download().unwrap()]}}})).unwrap();

    let began = std::time::Instant::now();
    let result=invoke(&lx_engine,"__downloadSource",json!([{"taskLease":lx_lease,"platform":"test","kind":"audio","args":[{"id":1},"128k","tx"]}])).unwrap();
    assert_eq!(result["url"], "https://audio.test/track.mp4");
    assert!(
        began.elapsed() < Duration::from_secs(3),
        "LX resolution waited for deadline wakeup"
    );

    drop(lx_engine);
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
        let args=CString::new(json!([{"taskLease":token,"platform":"test","kind":"audio","args":[{"api":format!("http://{address}/pending"),"backup":format!("http://{address}/backup")},"128k"]}]).to_string()).unwrap();
        let ptr = unsafe { call_impl(engine.0, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) }?;
        let json = unsafe { CString::from_raw(ptr) };
        Ok(serde_json::from_str(json.to_str().unwrap()).unwrap())
    }
}

#[test]
fn unresolved_plugin_deadline_releases_context_and_allows_fresh_resolution() {
    let (engine, lease) = setup_source(
        "module.exports={platform:'Task Sources',getMediaSource:t=>t.wait?new Promise(()=>{}):{url:'https://audio.test/ok.mp3'}};",
    );
    let native = unsafe { &*engine.0 };
    let request =
        json!({"taskLease":lease,"platform":"test","kind":"audio","args":[{"wait":true},"128k"]});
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
        json!([{"taskLease":lease,"platform":"test","kind":"audio","args":[{},"128k"]}]),
    )
    .unwrap();
    assert_eq!(result["url"], "https://audio.test/ok.mp3");
}

#[test]
fn task_lyrics_preserve_enrichment_and_export_without_a_generic_plugin_permit() {
    let (engine, lease) = setup_source(
        r#"module.exports={platform:'Task Sources',
      getMusicInfo:t=>({...t,providerToken:'ready'}),
      getLyric:t=>t.providerToken?{rawLrc:'[00:01.00]Hello',translation:'[00:01.00]Translated'}:{rawLrc:''}
    };"#,
    );
    let native = unsafe { &*engine.0 };
    let root = native.download_tasks.lock().unwrap().guard(&lease).unwrap();
    let revision = policy(&engine, json!({"op":"snapshot"}))["revision"].clone();
    native.lx_network.workspace.command(json!({"version":1,"command":{"op":"commit","revision":revision,"transition":{"type":"continueTasks","stream":null,"downloads":[root.current_download().unwrap()]}}})).unwrap();
    assert!(!native.lx_network.workspace.allowed());
    let result = invoke(
        &engine,
        "__downloadSource",
        json!([{"taskLease":lease,"platform":"test","kind":"lyric","args":[{"id":7}]}]),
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
                json!([{"taskLease":lease,"platform":"test","kind":"lyric","args":args}])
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
            json!([{"taskLease":lease,"platform":"test","kind":"lyric","args":[{}]}])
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
        r#"const axios=require('axios');module.exports={platform:'Task Sources',getLyric:async t=>{
        try{return {rawLrc:(await axios.get(t.api)).data};}catch(e){await axios.get(t.backup);throw e;}
    }};"#,
    );
    let pointer = engine.0 as usize;
    let token = lease.clone();
    let worker = std::thread::spawn(move || {
        let platform = CString::new("").unwrap();
        let entry = CString::new("__downloadSource").unwrap();
        let args = CString::new(json!([{"taskLease":token,"platform":"test","kind":"lyric","args":[{"id":1,"api":format!("http://{address}/lyric"),"backup":format!("http://{address}/fallback")}]}]).to_string()).unwrap();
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
    assert!(unsafe { &*engine.0 }.lx_network.workspace.allowed());
    release.send(()).unwrap();
    rt.block_on(async {
        tokio::time::timeout(Duration::from_secs(5), server)
            .await
            .unwrap()
            .unwrap();
    });
}
