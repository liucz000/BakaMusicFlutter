//! Offline diagnosis of duplicate metadata and independent FFI call lifetimes.
//! Run from rust/: cargo run -p baka-ffi --example diagnose_playback_metadata
//! Observations, not regression assertions requiring the current defects.
use baka_ffi::{
    BakaEngine, baka_call, baka_engine_free, baka_engine_new, baka_last_error, baka_plugin_catalog,
    baka_string_free,
};
use serde_json::{Value, json};
use std::{
    ffi::{CStr, CString, c_char},
    io::{Read, Write},
    net::TcpListener,
    time::Duration,
};

fn decode(ptr: *mut c_char) -> Result<Value, String> {
    if ptr.is_null() {
        let error = baka_last_error();
        assert!(!error.is_null());
        let message = unsafe { CStr::from_ptr(error) }
            .to_string_lossy()
            .into_owned();
        unsafe { baka_string_free(error) };
        return Err(message);
    }
    let value = serde_json::from_slice(unsafe { CStr::from_ptr(ptr) }.to_bytes()).unwrap();
    unsafe { baka_string_free(ptr) };
    Ok(value)
}

fn call(engine: *mut BakaEngine, entry: &str, args: Value) -> Value {
    try_call(engine, entry, args).unwrap()
}

fn try_call(engine: *mut BakaEngine, entry: &str, args: Value) -> Result<Value, String> {
    let platform = CString::new("test").unwrap();
    let entry = CString::new(entry).unwrap();
    let args = CString::new(args.to_string()).unwrap();
    decode(unsafe { baka_call(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) })
}

fn engine(script: &str) -> *mut BakaEngine {
    let sources = CString::new(json!({"test":script}).to_string()).unwrap();
    let engine = unsafe { baka_engine_new(sources.as_ptr()) };
    assert!(!engine.is_null());
    decode(unsafe { baka_plugin_catalog(engine) }).unwrap();
    engine
}

fn duplicate_metadata() -> Value {
    let engine = engine(
        r#"let infoCalls=0, releases=[];
        module.exports={platform:'Test',supportedQualities:['128k'],
            getMusicInfo:async()=>{infoCalls++;await new Promise(r=>releases.push(r));return {title:'ready'}},
            count:()=>infoCalls, release:()=>{releases.forEach(r=>r());return true},
            getMediaSource:async()=>{await new Promise(r=>setTimeout(r,100));return {url:'https://example.test/song.mp3'}}};"#,
    );
    let address = engine as usize;
    // Corresponds to PlayerService's independent presentation enrichment.
    let display = std::thread::spawn(move || {
        call(
            address as *mut BakaEngine,
            "getMusicInfo",
            json!([{"id":1}]),
        )
    });
    let deadline = std::time::Instant::now() + Duration::from_secs(3);
    while call(engine, "count", json!([])) == 0 {
        assert!(std::time::Instant::now() < deadline);
        std::thread::sleep(Duration::from_millis(5));
    }
    let resolved = call(
        engine,
        "__playbackResolve",
        json!([{
            "providerId":"test","track":{"providerId":"test","kind":"music","id":1},"preferred":"128k","fallback":false
        }]),
    );
    let calls = call(engine, "count", json!([]));
    call(engine, "release", json!([]));
    let display = display.join().unwrap();
    unsafe { baka_engine_free(engine) };
    json!({"metadataCallsForOneTrack":calls,"playbackSucceeded":resolved["source"]["url"].is_string(),"display":display})
}

fn metadata_survives_selection() -> Value {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let url = format!("http://{}/metadata", listener.local_addr().unwrap());
    let (ready_tx, ready_rx) = std::sync::mpsc::channel();
    let (check_tx, check_rx) = std::sync::mpsc::channel();
    let server = std::thread::spawn(move || {
        listener.set_nonblocking(true).unwrap();
        let deadline = std::time::Instant::now() + Duration::from_secs(3);
        let mut socket = loop {
            match listener.accept() {
                Ok((socket, _)) => break socket,
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                    assert!(std::time::Instant::now() < deadline);
                    std::thread::sleep(Duration::from_millis(5));
                }
                Err(e) => panic!("accept: {e}"),
            }
        };
        socket.set_nonblocking(false).unwrap();
        socket
            .set_read_timeout(Some(Duration::from_secs(3)))
            .unwrap();
        let mut headers = Vec::new();
        while !headers.ends_with(b"\r\n\r\n") {
            let mut byte = [0];
            socket.read_exact(&mut byte).unwrap();
            headers.push(byte[0]);
        }
        socket
            .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n")
            .unwrap();
        socket.flush().unwrap();
        ready_tx.send(()).unwrap();
        check_rx.recv_timeout(Duration::from_secs(3)).unwrap();
        socket
            .set_read_timeout(Some(Duration::from_millis(350)))
            .unwrap();
        let retained = match socket.read(&mut [0]) {
            Err(e)
                if matches!(
                    e.kind(),
                    std::io::ErrorKind::TimedOut | std::io::ErrorKind::WouldBlock
                ) =>
            {
                true
            }
            Ok(0) => false,
            Err(e)
                if matches!(
                    e.kind(),
                    std::io::ErrorKind::ConnectionReset | std::io::ErrorKind::ConnectionAborted
                ) =>
            {
                false
            }
            other => panic!("unexpected socket state: {other:?}"),
        };
        if retained {
            socket.write_all(b"{}").unwrap();
            socket.flush().unwrap();
            let _ = socket.read(&mut [0]);
        }
        retained
    });
    let engine = engine(
        r#"const axios=require('axios');module.exports={platform:'Test',
        getMusicInfo:async t=>(await axios.get(t.url,{timeout:2000})).data};"#,
    );
    let before = call(engine, "__playbackBegin", json!([])).as_u64().unwrap();
    let address = engine as usize;
    let metadata = std::thread::spawn(move || {
        try_call(
            address as *mut BakaEngine,
            "__playbackMusicInfo",
            json!([{"token":before,"track":{"id":1,"url":url}}]),
        )
    });
    ready_rx.recv_timeout(Duration::from_secs(3)).unwrap();
    let after = call(engine, "__playbackBegin", json!([])).as_u64().unwrap();
    check_tx.send(()).unwrap();
    let completed = metadata.join().unwrap();
    let retained = server.join().unwrap();
    unsafe { baka_engine_free(engine) };
    json!({"selectionChanged":before!=after,"metadataSocketRetainedAfterSelection":retained,"result":completed})
}

fn main() {
    println!(
        "{}",
        json!({"duplicate":duplicate_metadata(),"selection":metadata_survives_selection()})
    );
}
