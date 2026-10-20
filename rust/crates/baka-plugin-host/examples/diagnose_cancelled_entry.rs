//! Offline reproduction of orphaned HTTP work after an entry deadline.
//! Run with `cargo run -p baka-plugin-host --example diagnose_cancelled_entry`.
use baka_plugin_host::PluginHost;
use serde_json::json;
use std::{
    io::{Read, Write},
    net::TcpListener,
    time::{Duration, Instant},
};

fn read_headers(socket: &mut std::net::TcpStream) {
    socket.set_nonblocking(false).unwrap();
    socket
        .set_read_timeout(Some(Duration::from_secs(2)))
        .unwrap();
    let mut request = Vec::new();
    while !request.ends_with(b"\r\n\r\n") {
        let mut byte = [0];
        socket.read_exact(&mut byte).unwrap();
        request.push(byte[0]);
    }
}

async fn diagnose(lx: bool) -> serde_json::Value {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let origin = format!("http://{}", listener.local_addr().unwrap());
    let (started_tx, started_rx) = std::sync::mpsc::channel();
    let server = std::thread::spawn(move || {
        // Keep the first response pending beyond the outer call deadline.
        let (mut socket, _) = listener.accept().unwrap();
        read_headers(&mut socket);
        socket
            .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n")
            .unwrap();
        started_tx.send(()).unwrap();
        socket
            .set_read_timeout(Some(Duration::from_millis(700)))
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
        }
        drop(socket);
        listener.set_nonblocking(true).unwrap();
        let deadline = Instant::now() + Duration::from_secs(1);
        let mut followup = false;
        while Instant::now() < deadline {
            match listener.accept() {
                Ok((mut socket, _)) => {
                    read_headers(&mut socket);
                    socket
                        .write_all(
                            b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}",
                        )
                        .unwrap();
                    followup = true;
                    break;
                }
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                    std::thread::sleep(Duration::from_millis(5))
                }
                Err(e) => panic!("listener: {e}"),
            }
        }
        (retained, followup)
    });
    let host = PluginHost::new("cancelled-entry-diagnostic").await.unwrap();
    let origin = json!(origin).to_string();
    if lx {
        host.load_lx_script(&format!(r#"
            const request = path => new Promise((resolve,reject) =>
                lx.request({origin}+path,{{}},(error,response,body)=>error?reject(error):resolve(body)));
            lx.on('request',async()=>{{globalThis.phase=1;await request('/slow');globalThis.phase=2;await request('/late');globalThis.phase=3;return 'https://example.test/audio';}});
            lx.send('inited',{{sources:{{tx:{{actions:['musicUrl'],qualitys:['128k']}}}}}});
        "#),"fixture").await.unwrap();
    } else {
        host.load_script(&format!(r#"
            const axios=require('axios');module.exports={{
                run:async()=>{{globalThis.phase=1;await axios.get({origin}+'/slow');globalThis.phase=2;await axios.get({origin}+'/late');globalThis.phase=3;return true;}}
            }};
        "#)).await.unwrap();
    }
    let driver = tokio::spawn(host.background_driver());
    host.eval_json(
        "Boolean(module.exports.fast=()=>new Promise(resolve=>setTimeout(()=>resolve(true),5)))",
    )
    .await
    .unwrap();
    let args = [json!({}), json!("128k"), json!("tx")];
    let call = async {
        if lx {
            host.call_entry("getMediaSource", &args).await
        } else {
            host.call_entry("run", &[]).await
        }
    };
    // First confirm dispatch, then cancel this waiter while keeping the host's
    // independent driver alive, as in a real LX host or another active caller.
    let mut call = Box::pin(call);
    tokio::select! {
        result = &mut call => panic!("entry finished before cancellation: {result:?}"),
        started = tokio::task::spawn_blocking(move || started_rx.recv_timeout(Duration::from_secs(2))) => {
            started.unwrap().unwrap();
        }
    }
    let timed_out = tokio::time::timeout(Duration::from_millis(50), call.as_mut())
        .await
        .is_err();
    // Explicitly drop the future itself, rather than only its Pin reference.
    drop(call);
    let report = tokio::task::spawn_blocking(move || server.join().unwrap());
    let mut active_call_timeouts = 0;
    while !report.is_finished() {
        match tokio::time::timeout(Duration::from_millis(200), host.call_entry("fast", &[])).await {
            Ok(result) => assert_eq!(result.unwrap(), true),
            Err(_) => active_call_timeouts += 1,
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    let (retained, followup) = report.await.unwrap();
    let phase = host.eval_json("globalThis.phase").await.unwrap();
    drop(host);
    driver.await.unwrap();
    json!({"phase":phase,"activeCallTimeouts":active_call_timeouts,"transport":if lx {"lx"} else {"axios"},"outerTimedOut":timed_out,
        "connectionRetainedAfterDeadline":retained,"followupDispatchedAfterDeadline":followup})
}

#[tokio::main(worker_threads = 2)]
async fn main() {
    for lx in [false, true] {
        let report = tokio::time::timeout(Duration::from_secs(8), diagnose(lx))
            .await
            .expect("diagnostic exceeded its observation budget");
        println!("{report}");
    }
}
