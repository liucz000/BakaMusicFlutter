use super::*;
use std::ffi::CString;
struct Engine(*mut BakaEngine);
impl Drop for Engine {
    fn drop(&mut self) {
        unsafe { baka_engine_free(self.0) }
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
    let source = CString::new("{}").unwrap();
    let engine = Engine(unsafe { baka_engine_new(source.as_ptr()) });
    assert!(!engine.0.is_null());
    policy(&engine, json!({"op":"restore","preferences":null}));
    switch(&engine, json!({"type":"unlock","confirmed":true}));
    switch(&engine, json!({"type":"switch","mode":"online"}));
    let permit = policy(&engine, json!({"op":"permit","capability":"download"}));
    let token=invoke(&engine,"__workspaceDownloadTask",json!([{"version":1,"command":{"op":"start","taskId":"postprocess","generation":"0","permit":permit}}])).unwrap()["lease"].as_str().unwrap().to_owned();
    (engine, token)
}
fn release(engine: &Engine, lease: &str) {
    invoke(
        engine,
        "__workspaceDownloadTask",
        json!([{"version":1,"command":{"op":"release","lease":lease}}]),
    )
    .unwrap();
}
fn request(engine: &Engine, lease: &str, op: &str, payload: Value) -> Result<Value, String> {
    invoke(
        engine,
        "__downloadPostprocess",
        json!([{"version":1,"taskLease":lease,"operation":op,"payload":payload}]),
    )
}

#[test]
fn unknown_released_and_old_roots_cannot_write_or_fetch() {
    let (engine, lease) = setup();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("song.mp3");
    std::fs::write(&path, b"unchanged").unwrap();
    for token in ["unknown", lease.as_str()] {
        if token == lease {
            release(&engine, &lease);
        }
        for (operation, payload) in [
            ("sidecar", json!({"path":path,"lyrics":"[00:01]text"})),
            (
                "cover",
                json!({"url":"http://127.0.0.1:1/never","maxBytes":100}),
            ),
            ("tags", json!({"path":path,"title":"changed","artist":"A"})),
        ] {
            assert!(request(&engine, token, operation, payload).is_err());
        }
    }
    assert_eq!(std::fs::read(&path).unwrap(), b"unchanged");
    assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1);
}

#[test]
fn sidecar_replacement_is_guarded_and_temp_is_removed_after_revocation() {
    let (engine, lease) = setup();
    let native = unsafe { &*engine.0 };
    let root = native.download_tasks.lock().unwrap().guard(&lease).unwrap();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("song.mp3");
    std::fs::write(&path, b"original audio").unwrap();
    let sidecar = path.with_extension("lrc");
    std::fs::write(&sidecar, "original lyric").unwrap();
    let input = Sidecar {
        path: path.to_str().unwrap().into(),
        lyrics: "new lyric".into(),
    };
    assert!(
        write_sidecar(&input, &root, || {
            release(&engine, &lease);
            Ok(())
        })
        .is_err()
    );
    assert_eq!(std::fs::read_to_string(&sidecar).unwrap(), "original lyric");
    assert_eq!(std::fs::read(&path).unwrap(), b"original audio");
    assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 2);
}

#[test]
fn valid_sidecar_and_tags_roundtrip_then_reentry_denies_the_old_root() {
    use lofty::{file::TaggedFileExt, tag::ItemKey};
    let (engine, lease) = setup();
    let dir = tempfile::tempdir().unwrap();
    let name = "1% Low Battery Girl (feat. ChiliChill) - Sān-Z & HOYO-MiX";
    let path = dir.path().join(format!("{name}.flac"));
    std::fs::write(&path, include_bytes!("../../tests/tag_fixtures/tone.flac")).unwrap();
    request(
        &engine,
        &lease,
        "sidecar",
        json!({"path":path,"lyrics":"[00:01]你好"}),
    )
    .unwrap();
    request(&engine,&lease,"tags",json!({"path":path,"title":"Tagged","artist":"Artist","lyrics":"[00:01]你好","cover_base64":STANDARD.encode(include_bytes!("../../tests/tag_fixtures/cover.png"))})).unwrap();
    let tagged = lofty::probe::Probe::open(&path).unwrap().read().unwrap();
    let tag = tagged.primary_tag().unwrap();
    assert_eq!(tag.get_string(ItemKey::TrackTitle), Some("Tagged"));
    assert_eq!(tag.get_string(ItemKey::Lyrics), Some("[00:01]你好"));
    assert!(!tag.pictures().is_empty());
    assert_eq!(
        std::fs::read_to_string(dir.path().join(format!("{name}.lrc"))).unwrap(),
        "[00:01]你好"
    );
    let before = std::fs::read(&path).unwrap();
    switch(&engine, json!({"type":"switch","mode":"local"}));
    switch(&engine, json!({"type":"switch","mode":"online"}));
    assert!(
        request(
            &engine,
            &lease,
            "tags",
            json!({"path":path,"title":"stale","artist":"A"})
        )
        .is_err()
    );
    assert_eq!(std::fs::read(&path).unwrap(), before);
}

#[test]
fn cover_release_cancels_body_and_redirects_strip_cross_origin_credentials() {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let rt = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .unwrap();
    let (address,started,done,server)=rt.block_on(async{
        let listener=tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();let address=listener.local_addr().unwrap();let (tx,started)=std::sync::mpsc::channel();let (done,closed)=tokio::sync::oneshot::channel();
        let server=tokio::spawn(async move{let (mut socket,_)=listener.accept().await.unwrap();let mut header=Vec::new();loop{header.push(socket.read_u8().await.unwrap());if header.ends_with(b"\r\n\r\n"){break;}}
            socket.write_all(b"HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: 1000\r\nConnection: close\r\n\r\n\x89PNG\r\n\x1a\n").await.unwrap();tx.send(()).unwrap();let _=closed.await;});(address,started,done,server)
    });
    let (engine, lease) = setup();
    let pointer = engine.0 as usize;
    let token = lease.clone();
    let worker = std::thread::spawn(move || {
        let platform = CString::new("").unwrap();
        let entry = CString::new("__downloadPostprocess").unwrap();
        let args=CString::new(json!([{"version":1,"taskLease":token,"operation":"cover","payload":{"url":format!("http://{address}/pending"),"maxBytes":1000}}]).to_string()).unwrap();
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
    release(&engine, &lease);
    assert!(worker.join().unwrap());
    assert!(unsafe { &*engine.0 }.plugin_network.workspace.allowed());
    done.send(()).unwrap();
    rt.block_on(server).unwrap();
    // A second origin must receive neither cookies nor authorization.
    let (engine, lease) = setup();
    let (source,target,stop,server)=rt.block_on(async{
        let first=tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();let source=first.local_addr().unwrap();let second=tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();let target=second.local_addr().unwrap();let (stop,closed)=tokio::sync::oneshot::channel();
        let server=tokio::spawn(async move{
            let (mut socket,_)=first.accept().await.unwrap();let mut header=Vec::new();loop{header.push(socket.read_u8().await.unwrap());if header.ends_with(b"\r\n\r\n"){break;}}
            let initial=String::from_utf8(header).unwrap().to_lowercase();assert!(initial.contains("authorization: secret"));assert!(initial.contains("cookie: session=secret"));
            socket.write_all(format!("HTTP/1.1 302 Found\r\nLocation: http://{target}/cover\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").as_bytes()).await.unwrap();let _=tokio::time::timeout(Duration::from_secs(5), socket.read(&mut [0;1])).await;drop(socket);
            let (mut socket,_)=second.accept().await.unwrap();let mut header=Vec::new();loop{header.push(socket.read_u8().await.unwrap());if header.ends_with(b"\r\n\r\n"){break;}}
            let target=String::from_utf8(header).unwrap().to_lowercase();assert!(!target.contains("authorization:"));assert!(!target.contains("cookie:"));assert!(target.contains("x-source: fixture"));
            let image=include_bytes!("../../tests/tag_fixtures/cover.png");socket.write_all(format!("HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",image.len()).as_bytes()).await.unwrap();socket.write_all(image).await.unwrap();let _=closed.await;
        });(source,target,stop,server)
    });
    let _ = target;
    let result=request(&engine,&lease,"cover",json!({"url":format!("http://{source}/redirect"),"headers":{"Authorization":"secret","Cookie":"session=secret","X-Source":"fixture"},"maxBytes":MAX_COVER})).unwrap();
    assert_eq!(result["mimeType"], "image/png");
    assert_eq!(
        STANDARD.decode(result["bytes"].as_str().unwrap()).unwrap(),
        include_bytes!("../../tests/tag_fixtures/cover.png")
    );
    stop.send(()).unwrap();
    rt.block_on(server).unwrap();
}

#[test]
fn cover_and_sidecar_reject_invalid_inputs_without_dispatch_or_files() {
    let (engine, lease) = setup();
    for url in [
        "file:///local",
        "ftp://example.test/image",
        "http://user:password@example.test/image",
    ] {
        assert!(request(&engine, &lease, "cover", json!({"url":url,"maxBytes":100})).is_err());
    }
    for size in [0, MAX_COVER + 1] {
        assert!(
            request(
                &engine,
                &lease,
                "cover",
                json!({"url":"http://127.0.0.1:1/image","maxBytes":size})
            )
            .is_err()
        );
    }
    assert!(
        request(
            &engine,
            &lease,
            "sidecar",
            json!({"path":"relative.mp3","lyrics":"text"})
        )
        .is_err()
    );
    assert!(request(&engine, &lease, "search", json!({})).is_err());
}

#[test]
fn cover_declared_streamed_limits_and_type_checks() {
    use std::io::{Read, Write};
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let server = std::thread::spawn(move || {
        let png = include_bytes!("../../tests/tag_fixtures/cover.png");
        let responses = [
            b"HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: 10000\r\nConnection: close\r\n\r\n".to_vec(),
            b"HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n8\r\n12345678\r\n8\r\nabcdefgh\r\n0\r\n\r\n".to_vec(),
            b"HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: 4\r\nConnection: close\r\n\r\nfake".to_vec(),
            b"HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 4\r\nConnection: close\r\n\r\nfake".to_vec(),
            [format!("HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", png.len()).into_bytes(), png.to_vec()].concat(),
        ];
        for response in responses {
            let (mut socket, _) = listener.accept().unwrap();
            socket
                .set_read_timeout(Some(Duration::from_secs(5)))
                .unwrap();
            let mut header = Vec::new();
            loop {
                let mut byte = [0];
                socket.read_exact(&mut byte).unwrap();
                header.push(byte[0]);
                if header.ends_with(b"\r\n\r\n") {
                    break;
                }
            }
            let _ = socket.write_all(&response);
            // Keep deliberately incomplete bodies open until the client rejects them.
            // An immediate TCP close can race header delivery with a body error.
            let _ = socket.read(&mut [0; 1]);
        }
    });
    let (engine, lease) = setup();
    for expected in ["byte_limit", "byte_limit", "invalid_image", "invalid_mime"] {
        let error = request(
            &engine,
            &lease,
            "cover",
            json!({"url":format!("http://{address}/cover"),"maxBytes":10}),
        )
        .unwrap_err();
        assert!(error.contains(expected), "{error}");
    }
    assert_eq!(
        request(
            &engine,
            &lease,
            "cover",
            json!({"url":format!("http://{address}/cover"),"maxBytes":MAX_COVER})
        )
        .unwrap()["mimeType"],
        "image/png"
    );
    server.join().unwrap();
}
