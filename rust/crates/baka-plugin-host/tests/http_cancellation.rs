//! Public V2 request cancellation must dispose transport without a JS driver.
mod common;
use baka_plugin_host::PluginHost;
use serde_json::json;
use std::{
    io::{Read, Write},
    net::{TcpListener, TcpStream},
    time::Duration,
};

async fn host() -> PluginHost {
    let host = common::host(&["media.resolve"],
        "{media:{resolve:async(r,sdk)=>{globalThis.http=sdk.http;return r.result?await globalThis.result:true}}}").await;
    host.call_entry("media.resolve", &[json!({})])
        .await
        .unwrap();
    host
}

fn headers(socket: &mut TcpStream) {
    socket
        .set_read_timeout(Some(Duration::from_secs(3)))
        .unwrap();
    let mut data = Vec::new();
    while !data.ends_with(b"\r\n\r\n") {
        let mut byte = [0];
        socket.read_exact(&mut byte).unwrap();
        data.push(byte[0]);
        assert!(data.len() < 8192);
    }
}

fn closed(socket: &mut TcpStream) -> bool {
    match socket.read(&mut [0]) {
        Ok(0) => true,
        Err(error) => matches!(
            error.kind(),
            std::io::ErrorKind::ConnectionReset | std::io::ErrorKind::ConnectionAborted
        ),
        _ => false,
    }
}

#[tokio::test]
async fn abort_before_the_native_future_is_polled_never_opens_a_socket() {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    listener.set_nonblocking(true).unwrap();
    let url = format!("http://{}/", listener.local_addr().unwrap());
    let host = host().await;
    // Single-thread runtime: no spawned native task can run between start and
    // abort in this synchronous JS invocation.
    host.eval_json(&format!("Boolean((()=>{{const task=http.start({{url:{}}});globalThis.result=task.promise.then(()=>false,e=>e.message);task.abort();task.abort();}})())", json!(url))).await.unwrap();
    assert_eq!(
        host.call_entry("media.resolve", &[json!({"result":true})])
            .await
            .unwrap(),
        "http_request_cancelled"
    );
    assert!(
        matches!(listener.accept(), Err(error) if error.kind() == std::io::ErrorKind::WouldBlock)
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn abort_closes_stalled_headers_and_body_without_harming_another_request() {
    for body in [false, true] {
        let slow_listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let slow_url = format!("http://{}/", slow_listener.local_addr().unwrap());
        let (arrived, wait_arrived) = std::sync::mpsc::channel();
        let slow_server = std::thread::spawn(move || {
            let (mut socket, _) = slow_listener.accept().unwrap();
            headers(&mut socket);
            if body {
                socket
                    .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 99\r\n\r\nx")
                    .unwrap();
                socket.flush().unwrap();
            }
            arrived.send(()).unwrap();
            closed(&mut socket)
        });
        let healthy_listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let healthy_url = format!("http://{}/", healthy_listener.local_addr().unwrap());
        let (healthy_arrived, wait_healthy) = std::sync::mpsc::channel();
        let (release, wait_release) = std::sync::mpsc::channel();
        let (consumed, wait_consumed) = std::sync::mpsc::channel();
        let healthy_server = std::thread::spawn(move || {
            let (mut socket, _) = healthy_listener.accept().unwrap();
            headers(&mut socket);
            healthy_arrived.send(()).unwrap();
            wait_release.recv_timeout(Duration::from_secs(5)).unwrap();
            socket.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 7\r\nContent-Type: text/plain\r\n\r\nhealthy").unwrap();
            socket.flush().unwrap();
            wait_consumed.recv_timeout(Duration::from_secs(5)).unwrap();
        });
        let host = host().await;
        host.eval_json(&format!("Boolean((()=>{{globalThis.slow=http.start({{url:{}}});globalThis.healthy=http.start({{url:{},responseType:'text'}});globalThis.result=Promise.all([slow.promise.then(()=>false,e=>e.message),healthy.promise.then(r=>r.body)]);}})())", json!(slow_url), json!(healthy_url))).await.unwrap();
        tokio::task::spawn_blocking(move || {
            wait_arrived.recv_timeout(Duration::from_secs(3)).unwrap();
            wait_healthy.recv_timeout(Duration::from_secs(3)).unwrap();
        })
        .await
        .unwrap();
        host.eval_json("Boolean((()=>{slow.abort();slow.abort()})())")
            .await
            .unwrap();
        // No background driver or call_entry polls JS while cancellation closes
        // the native socket. The unrelated request remains alive throughout.
        assert!(
            tokio::task::spawn_blocking(move || slow_server.join().unwrap())
                .await
                .unwrap(),
            "body={body}: cancelled socket retained"
        );
        release.send(()).unwrap();
        assert_eq!(
            tokio::time::timeout(
                Duration::from_secs(3),
                host.call_entry("media.resolve", &[json!({"result":true})])
            )
            .await
            .unwrap()
            .unwrap(),
            json!(["http_request_cancelled", "healthy"])
        );
        host.eval_json("Boolean((()=>{slow.abort();healthy.abort();healthy.abort()})())")
            .await
            .unwrap();
        consumed.send(()).unwrap();
        tokio::task::spawn_blocking(move || healthy_server.join().unwrap())
            .await
            .unwrap();
    }
}
