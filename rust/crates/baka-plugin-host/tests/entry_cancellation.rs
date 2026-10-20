//! Entry ownership, independent from explicit LX cancel and workspace shutdown.
use baka_plugin_host::PluginHost;
use serde_json::json;
use std::{
    io::{Read, Write},
    net::TcpListener,
    sync::Arc,
    time::Duration,
};

fn headers(socket: &mut std::net::TcpStream) {
    socket.set_nonblocking(false).unwrap();
    socket
        .set_read_timeout(Some(Duration::from_secs(2)))
        .unwrap();
    let mut data = Vec::new();
    while !data.ends_with(b"\r\n\r\n") {
        let mut byte = [0];
        socket.read_exact(&mut byte).unwrap();
        data.push(byte[0]);
    }
}
fn closed(socket: &mut std::net::TcpStream) -> bool {
    match socket.read(&mut [0]) {
        Ok(0) => true,
        Err(error) => matches!(
            error.kind(),
            std::io::ErrorKind::ConnectionReset | std::io::ErrorKind::ConnectionAborted
        ),
        _ => false,
    }
}
async fn host(lx: bool) -> Arc<PluginHost> {
    let host = PluginHost::new("entry-cancellation").await.unwrap();
    let prelude = format!(
        "const __pluginCode='';const __pluginName='Fixture';\n{}\n{}",
        include_str!("../src/lx_adapter.js"),
        include_str!("../src/lx_runtime.js")
    );
    let request = if lx {
        "url=>new Promise((resolve,reject)=>lx.request(url,{},(e,r,b)=>e?reject(e):resolve(b)))"
    } else {
        "url=>require('axios').get(url).then(r=>r.data)"
    };
    host.load_script_with_prelude(&format!(r#"
        const request={request};let release;
        const sharedGate=new Promise(r=>release=r);
        let started=0;globalThis.ticks=0;
        module.exports={{
            slow:async url=>{{await Promise.resolve();await new Promise(r=>setTimeout(r,5));
                try{{await request(url+'/slow')}}catch(_){{}}
                try{{await request(url+'/late')}}catch(_){{}}
                return true;
            }},
            healthy:async url=>request(url),
            gated:async url=>{{started++;await sharedGate;try{{await request(url)}}catch(_){{}}return true}},
            started:()=>started,release:()=>release(),
            tick:()=>new Promise(r=>setTimeout(()=>r(true),5))
        }};
    "#),&prelude).await.unwrap();
    // Start an independent background interval in scope zero after loading;
    // load_script's idle barrier intentionally cannot contain live intervals.
    host.eval_json("Boolean(globalThis.bg=setInterval(()=>ticks++,5))")
        .await
        .unwrap();
    Arc::new(host)
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn cancelling_a_timer_wait_prevents_later_io_without_stopping_background_timers() {
    for lx in [false, true] {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}", listener.local_addr().unwrap());
        let host = host(lx).await;
        host.eval_json("Boolean(module.exports.delayed=async url=>{globalThis.sleeping=true;await new Promise(r=>setTimeout(r,80));return request(url)})").await.unwrap();
        let a = host.clone();
        let call = tokio::spawn(async move { a.call_entry("delayed", &[json!(url)]).await });
        tokio::time::timeout(Duration::from_secs(2), async {
            while host
                .eval_json("Boolean(globalThis.sleeping)")
                .await
                .unwrap()
                != true
            {
                tokio::task::yield_now().await;
            }
        })
        .await
        .unwrap();
        call.abort();
        assert!(call.await.unwrap_err().is_cancelled());
        let driver = tokio::spawn(host.background_driver());
        tokio::time::sleep(Duration::from_millis(120)).await;
        for _ in 0..3 {
            host.call_entry("tick", &[]).await.unwrap();
        }
        listener.set_nonblocking(true).unwrap();
        assert!(listener.accept().is_err());
        assert!(host.eval_json("ticks").await.unwrap().as_u64().unwrap() > 0);
        drop(host);
        driver.await.unwrap();
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn host_shutdown_closes_independent_background_http_without_a_js_driver() {
    for lx in [false, true] {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}", listener.local_addr().unwrap());
        let (sent, received) = std::sync::mpsc::channel();
        let server = std::thread::spawn(move || {
            let (mut socket, _) = listener.accept().unwrap();
            headers(&mut socket);
            socket
                .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n")
                .unwrap();
            sent.send(()).unwrap();
            closed(&mut socket)
        });
        let host = host(lx).await;
        // Executed in scope zero, independently from a foreground call.
        host.eval_json(&format!("Boolean(request({}).catch(()=>{{}}))", json!(url)))
            .await
            .unwrap();
        tokio::task::spawn_blocking(move || received.recv_timeout(Duration::from_secs(2)).unwrap())
            .await
            .unwrap();
        host.shutdown();
        assert!(
            tokio::task::spawn_blocking(move || server.join().unwrap())
                .await
                .unwrap()
        );
        assert!(host.call_entry("tick", &[]).await.is_err());
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn cancel_closes_headers_and_body_waits_without_background_driver_or_harming_another_call() {
    for lx in [false, true] {
        for body in [false, true] {
            let slow_listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let slow_url = format!("http://{}", slow_listener.local_addr().unwrap());
            let (sent, received) = std::sync::mpsc::channel();
            let slow_server = std::thread::spawn(move || {
                let (mut socket, _) = slow_listener.accept().unwrap();
                headers(&mut socket);
                if body {
                    socket
                        .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n")
                        .unwrap();
                }
                socket
                    .set_read_timeout(Some(Duration::from_secs(1)))
                    .unwrap();
                sent.send(()).unwrap();
                // No JS driver is running after abort. Tokio must dispose the
                // native request itself, rather than wait for another plugin call.
                let is_closed = closed(&mut socket);
                drop(socket);
                slow_listener.set_nonblocking(true).unwrap();
                std::thread::sleep(Duration::from_millis(100));
                (is_closed, slow_listener.accept().is_ok())
            });
            let healthy_listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let healthy_url = format!("http://{}/healthy", healthy_listener.local_addr().unwrap());
            let (healthy_sent, healthy_received) = std::sync::mpsc::channel();
            let (release, wait_release) = std::sync::mpsc::channel();
            let healthy_server = std::thread::spawn(move || {
                let (mut socket, _) = healthy_listener.accept().unwrap();
                headers(&mut socket);
                healthy_sent.send(()).unwrap();
                wait_release.recv_timeout(Duration::from_secs(3)).unwrap();
                socket
                    .write_all(
                        b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}",
                    )
                    .unwrap();
                socket.flush().unwrap();
                let _ = socket.read(&mut [0]);
            });
            let host = host(lx).await;
            let a = host.clone();
            let slow = tokio::spawn(async move { a.call_entry("slow", &[json!(slow_url)]).await });
            let b = host.clone();
            let healthy =
                tokio::spawn(async move { b.call_entry("healthy", &[json!(healthy_url)]).await });
            tokio::task::spawn_blocking(move || {
                received.recv_timeout(Duration::from_secs(2)).unwrap();
                healthy_received
                    .recv_timeout(Duration::from_secs(2))
                    .unwrap()
            })
            .await
            .unwrap();
            slow.abort();
            assert!(slow.await.unwrap_err().is_cancelled());
            assert!(!healthy.is_finished());
            let (is_closed, late) =
                tokio::task::spawn_blocking(move || slow_server.join().unwrap())
                    .await
                    .unwrap();
            assert!(is_closed, "lx={lx},body={body}: cancelled socket retained");
            assert!(!late);
            release.send(()).unwrap();
            assert_eq!(
                tokio::time::timeout(Duration::from_secs(2), healthy)
                    .await
                    .unwrap()
                    .unwrap()
                    .unwrap(),
                json!({})
            );
            tokio::task::spawn_blocking(move || healthy_server.join().unwrap())
                .await
                .unwrap();
            let driver = tokio::spawn(host.background_driver());
            tokio::time::timeout(Duration::from_secs(1), async {
                while host.eval_json("ticks").await.unwrap().as_u64().unwrap() == 0 {
                    tokio::time::sleep(Duration::from_millis(5)).await;
                }
            })
            .await
            .unwrap();
            drop(host);
            driver.await.unwrap();
        }
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn shared_promise_uses_each_subscribers_scope_and_blocks_retired_followups() {
    use axum::{Router, routing::get};
    use std::sync::atomic::{AtomicUsize, Ordering};
    for lx in [false, true] {
        let orphan = Arc::new(AtomicUsize::new(0));
        let valid = Arc::new(AtomicUsize::new(0));
        let a = orphan.clone();
        let b = valid.clone();
        let app = Router::new()
            .route(
                "/orphan",
                get(move || {
                    a.fetch_add(1, Ordering::SeqCst);
                    async { "{}" }
                }),
            )
            .route(
                "/valid",
                get(move || {
                    b.fetch_add(1, Ordering::SeqCst);
                    async { "{}" }
                }),
            );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let origin = format!("http://{}", listener.local_addr().unwrap());
        let server = tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
        let host = host(lx).await;
        let url = format!("{origin}/orphan");
        let a = host.clone();
        let retired = tokio::spawn(async move { a.call_entry("gated", &[json!(url)]).await });
        let url = format!("{origin}/valid");
        let a = host.clone();
        let valid_call = tokio::spawn(async move { a.call_entry("gated", &[json!(url)]).await });
        tokio::time::timeout(Duration::from_secs(2), async {
            while host.call_entry("started", &[]).await.unwrap() != 2 {
                tokio::task::yield_now().await;
            }
        })
        .await
        .unwrap();
        retired.abort();
        assert!(retired.await.unwrap_err().is_cancelled());
        // Settled by a *third* call. Neither its scope nor the scope zero of
        // the shared promise's creation may replace either subscriber's owner.
        host.call_entry("release", &[]).await.unwrap();
        assert_eq!(
            tokio::time::timeout(Duration::from_secs(2), valid_call)
                .await
                .unwrap()
                .unwrap()
                .unwrap(),
            true
        );
        for _ in 0..3 {
            host.call_entry("tick", &[]).await.unwrap();
        }
        assert_eq!(orphan.load(Ordering::SeqCst), 0);
        assert_eq!(valid.load(Ordering::SeqCst), 1);
        server.abort();
    }
}
