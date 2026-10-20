use baka_plugin_host::{PluginHost, lx_network::LxNetwork};
use serde_json::json;
use std::{
    io::{Read, Write},
    net::TcpListener,
    time::Duration,
};

fn server(
    statuses: Vec<u16>,
    body: &'static str,
) -> (String, std::thread::JoinHandle<Vec<String>>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    let task = std::thread::spawn(move || {
        let mut seen = Vec::new();
        for status in statuses {
            let (mut socket, _) = listener.accept().unwrap();
            socket
                .set_read_timeout(Some(Duration::from_secs(3)))
                .unwrap();
            let mut request = Vec::new();
            while !request.ends_with(b"\r\n\r\n") {
                let mut byte = [0];
                socket.read_exact(&mut byte).unwrap();
                request.push(byte[0]);
            }
            seen.push(String::from_utf8(request).unwrap());
            write!(socket,"HTTP/1.1 {status} Fixture\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",body.len()).unwrap();
            socket.flush().unwrap();
            let _ = socket.read(&mut [0]);
        }
        seen
    });
    (url, task)
}

#[tokio::test]
async fn media_probe_preserves_source_headers_and_user_agent() {
    use axum::{
        Router,
        body::Body,
        http::{HeaderMap, StatusCode},
        response::Response,
        routing::get,
    };
    let calls = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let seen = calls.clone();
    let app = Router::new().route(
        "/audio",
        get(move |headers: HeaderMap| {
            seen.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            async move {
                let authorized = headers.get("authorization").and_then(|v| v.to_str().ok())
                    == Some("Bearer fixture")
                    && headers.get("referer").and_then(|v| v.to_str().ok())
                        == Some("https://fixture.test/")
                    && headers.get("user-agent").and_then(|v| v.to_str().ok())
                        == Some("FixturePlayer/1")
                    && headers.get("range").and_then(|v| v.to_str().ok()) == Some("bytes=0-1");
                Response::builder()
                    .status(if authorized {
                        StatusCode::PARTIAL_CONTENT
                    } else {
                        StatusCode::FORBIDDEN
                    })
                    .body(Body::empty())
                    .unwrap()
            }
        }),
    );
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}/audio", listener.local_addr().unwrap());
    let server = tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
    let network = LxNetwork::default();
    network.configure(None, true).unwrap();
    let host = PluginHost::new_with_network("media-headers", network)
        .await
        .unwrap();
    let source = json!({"url":url,"headers":{"Authorization":"Bearer fixture","Referer":"https://fixture.test/","Range":"bytes=0-9999"},"userAgent":"FixturePlayer/1"});
    host.load_lx_script(&format!("lx.on('request',()=>({source}));lx.send('inited',{{sources:{{tx:{{actions:['musicUrl'],qualitys:['128k']}}}}}});"), "fixture").await.unwrap();
    let resolved = host
        .resolve_lx_media_with_source_budget(
            &[json!({}), json!("128k"), json!("tx")],
            Duration::from_secs(1),
        )
        .await;
    server.abort();
    assert_eq!(resolved.unwrap(), source);
    assert_eq!(calls.load(std::sync::atomic::Ordering::SeqCst), 1);
}

#[tokio::test]
async fn source_budget_still_bounds_a_stalled_lx_handler() {
    let host = PluginHost::new("source-budget").await.unwrap();
    host.load_lx_script("lx.on('request',()=>new Promise(()=>{}));lx.send('inited',{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});", "fixture").await.unwrap();
    let error = tokio::time::timeout(
        Duration::from_secs(1),
        host.resolve_lx_media_with_source_budget(
            &[json!({}), json!("128k"), json!("tx")],
            Duration::from_millis(50),
        ),
    )
    .await
    .unwrap()
    .unwrap_err();
    assert!(error.to_string().contains("getMediaSource timed out"));
}

#[tokio::test]
async fn proxy_changes_apply_to_existing_runtime_requests() {
    let network = LxNetwork::default();
    let (first, a) = server(vec![200], "https://example.test/first");
    let (second, b) = server(vec![200], "https://example.test/second");
    network.configure(Some(&first), false).unwrap();
    let host = PluginHost::new_with_network("proxy", network.clone())
        .await
        .unwrap();
    host.load_lx_script("lx.on('request',()=>new Promise((resolve,reject)=>lx.request('http://fixture.invalid/media',{},(e,r,b)=>e?reject(e):resolve(b))));lx.send('inited',{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});","fixture").await.unwrap();
    let args = [json!({"id":1}), json!("128k"), json!("tx")];
    assert_eq!(
        host.resolve_lx_media(&args).await.unwrap()["url"],
        "https://example.test/first"
    );
    network.configure(Some(&second), false).unwrap();
    assert_eq!(
        host.resolve_lx_media(&args).await.unwrap()["url"],
        "https://example.test/second"
    );
    for seen in [a.join().unwrap(), b.join().unwrap()] {
        assert!(seen[0].starts_with("GET http://fixture.invalid/media HTTP/1.1"));
    }
    assert!(
        network
            .configure(Some("socks5://localhost:1"), false)
            .is_err()
    );
}

#[tokio::test]
async fn probe_retries_http_failure_with_a_fresh_url_and_accepts_partial_content() {
    let network = LxNetwork::default();
    let (url, server) = server(vec![403, 206], "");
    network.configure(Some(&url), true).unwrap();
    let host = PluginHost::new_with_network("probe", network)
        .await
        .unwrap();
    host.load_lx_script(&format!("let calls=0;lx.on('request',()=>{}+'/'+(++calls));lx.send('inited',{{sources:{{tx:{{actions:['musicUrl'],qualitys:['128k']}}}}}});",json!(url)),"fixture").await.unwrap();
    let result = host
        .resolve_lx_media_with_source_budget(
            &[json!({}), json!("128k"), json!("tx")],
            Duration::from_secs(1),
        )
        .await
        .unwrap();
    assert_eq!(result["url"], format!("{url}/2"));
    let requests = server.join().unwrap();
    assert_eq!(requests.len(), 2);
    assert!(
        requests
            .iter()
            .all(|r| r.to_lowercase().contains("range: bytes=0-1"))
    );
}

#[tokio::test]
async fn probe_has_two_attempt_limit_and_transport_errors_are_not_retried() {
    let network = LxNetwork::default();
    let (url, server) = server(vec![503, 503], "");
    network.configure(Some(&url), true).unwrap();
    let host = PluginHost::new_with_network("limit", network)
        .await
        .unwrap();
    host.load_lx_script(&format!("let calls=0;lx.on('request',()=>{{calls++;return {};}});lx.send('inited',{{sources:{{tx:{{actions:['musicUrl'],qualitys:['128k']}}}}}});",json!(url)),"fixture").await.unwrap();
    let args = [json!({}), json!("128k"), json!("tx")];
    assert!(
        host.resolve_lx_media(&args)
            .await
            .unwrap_err()
            .to_string()
            .contains("503")
    );
    assert_eq!(server.join().unwrap().len(), 2);
    assert_eq!(host.eval_json("calls").await.unwrap(), 2);
    // Listener is now closed. A connection failure is a single attempt.
    assert!(host.resolve_lx_media(&args).await.is_err());
    assert_eq!(host.eval_json("calls").await.unwrap(), 3);
}

#[tokio::test]
async fn successful_probe_releases_stream_without_downloading_media_body() {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    let network = LxNetwork::default();
    network.configure(Some(&url), true).unwrap();
    let server = std::thread::spawn(move || {
        let (mut socket, _) = listener.accept().unwrap();
        socket
            .set_read_timeout(Some(Duration::from_secs(3)))
            .unwrap();
        let mut request = Vec::new();
        while !request.ends_with(b"\r\n\r\n") {
            let mut byte = [0];
            socket.read_exact(&mut byte).unwrap();
            request.push(byte[0]);
        }
        socket
            .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 1000000000\r\n\r\n")
            .unwrap();
        // No body is sent. Returning from probe requires dropping, not reading it.
        match socket.read(&mut [0]) {
            Ok(0) => (),
            Err(e)
                if matches!(
                    e.kind(),
                    std::io::ErrorKind::ConnectionReset | std::io::ErrorKind::ConnectionAborted
                ) =>
            {
                ()
            }
            other => panic!("probe retained the media stream: {other:?}"),
        }
    });
    tokio::time::timeout(Duration::from_secs(2), network.probe(&url))
        .await
        .unwrap()
        .unwrap();
    // Hyper closes the connection on the executor after Response is dropped.
    // A blocking join on this current-thread runtime would prevent that work.
    tokio::task::spawn_blocking(move || server.join().unwrap())
        .await
        .unwrap();
}
