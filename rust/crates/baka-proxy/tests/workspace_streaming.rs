use axum::{
    Router,
    body::Body,
    extract::{Path, State},
    http::{HeaderMap, StatusCode},
    response::Response,
    routing::get,
};
use baka_core::workspace::NetworkCapability;
use baka_plugin_host::workspace_transport::{WorkspaceRequestGuard, WorkspaceTransport};
use baka_proxy::MediaProxy;
use serde_json::{Value, json};
use std::{
    sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
    },
    time::Duration,
};
use tokio::{net::TcpListener, sync::Notify, task::JoinHandle};

fn command(gate: &WorkspaceTransport, command: Value) -> Value {
    gate.command(json!({"version":1,"command":command}))
        .unwrap()
}
fn switch(gate: &WorkspaceTransport, mode: &str) {
    let revision = command(gate, json!({"op":"snapshot"}))["revision"].clone();
    command(
        gate,
        json!({"op":"commit","revision":revision,"transition":{"type":"switch","mode":mode}}),
    );
}
fn online() -> WorkspaceTransport {
    let gate = WorkspaceTransport::default();
    command(&gate, json!({"op":"restore","preferences":null}));
    let revision = command(&gate, json!({"op":"snapshot"}))["revision"].clone();
    command(
        &gate,
        json!({"op":"commit","revision":revision,"transition":{"type":"unlock","confirmed":true}}),
    );
    switch(&gate, "online");
    gate
}
fn guard(gate: &WorkspaceTransport) -> WorkspaceRequestGuard {
    gate.admit(NetworkCapability::Stream).unwrap().guard()
}

// Live masters load once while their variants reload indefinitely.
#[tokio::test]
async fn live_hls_master_survives_more_than_the_session_limit_of_segments() {
    let gate = online();
    let proxy = MediaProxy::start().await.unwrap();
    let origin = server(vec![1, 2, 3, 4]).await;
    let protected = proxy
        .protect_playback(source(&origin, "master.m3u8"), &guard(&gate))
        .unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .timeout(Duration::from_secs(5))
        .build()
        .unwrap();
    let master_url = protected["url"].as_str().unwrap();
    let master = client
        .get(master_url)
        .send()
        .await
        .unwrap()
        .text()
        .await
        .unwrap();
    let variant = master.lines().find(|line| !line.starts_with('#')).unwrap();
    // Each reload creates three children (key, init and segment).
    for _ in 0..350 {
        let response = client.get(variant).send().await.unwrap();
        assert_eq!(response.status(), StatusCode::OK);
        assert!(response.text().await.unwrap().contains("#EXTM3U"));
    }
    assert_eq!(
        client.get(master_url).send().await.unwrap().status(),
        StatusCode::OK
    );
    switch(&gate, "local");
    assert_eq!(
        client.get(master_url).send().await.unwrap().status(),
        StatusCode::FORBIDDEN
    );
    assert_eq!(
        client.get(variant).send().await.unwrap().status(),
        StatusCode::FORBIDDEN
    );
}

#[derive(Clone)]
struct Origin {
    calls: Arc<AtomicUsize>,
    release: Arc<Notify>,
    stalled: Arc<Notify>,
    data: Arc<Vec<u8>>,
    closed: Arc<Notify>,
}
struct Server {
    url: String,
    state: Origin,
    task: JoinHandle<()>,
}
impl Drop for Server {
    fn drop(&mut self) {
        self.task.abort();
    }
}
async fn server(data: Vec<u8>) -> Server {
    let state = Origin {
        calls: Arc::new(AtomicUsize::new(0)),
        release: Arc::new(Notify::new()),
        stalled: Arc::new(Notify::new()),
        data: Arc::new(data),
        closed: Arc::new(Notify::new()),
    };
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    let app = Router::new()
        .route("/{name}", get(origin))
        .with_state(state.clone());
    let task = tokio::spawn(async move {
        axum::serve(listener, app).await.unwrap();
    });
    Server { url, state, task }
}
async fn origin(
    State(state): State<Origin>,
    Path(name): Path<String>,
    headers: HeaderMap,
) -> Response<Body> {
    state.calls.fetch_add(1, Ordering::SeqCst);
    if name == "redirect" {
        state.stalled.notify_one();
        state.release.notified().await;
        return Response::builder()
            .status(302)
            .header("location", "/audio.wav")
            .body(Body::empty())
            .unwrap();
    }
    if name == "backpressure.wav" {
        struct Closed(Arc<Notify>);
        impl Drop for Closed {
            fn drop(&mut self) {
                self.0.notify_one();
            }
        }
        let body = async_stream::stream! {
            let _closed = Closed(state.closed.clone());
            state.stalled.notify_one();
            for _ in 0..10000 {
                yield Ok::<_, std::io::Error>(axum::body::Bytes::from(vec![7; 64 * 1024]));
            }
        };
        return Response::builder()
            .header("content-length", (10000 * 64 * 1024).to_string())
            .body(Body::from_stream(body))
            .unwrap();
    }
    if name == "stall.wav" {
        let body = async_stream::stream! {
            yield Ok::<_, std::io::Error>(axum::body::Bytes::from_static(b"first"));
            state.stalled.notify_one();
            state.release.notified().await;
            yield Ok(axum::body::Bytes::from_static(b"last"));
        };
        return Response::builder()
            .header("content-length", "9")
            .body(Body::from_stream(body))
            .unwrap();
    }
    if name == "opaque" {
        let body = async_stream::stream! {
            for bytes in [b"\xef".as_slice(), b"\xbb", b"\xbf#EX", b"TM3U\n", b"#EXTINF:6,\naudio.wav\n"] {
                yield Ok::<_, std::io::Error>(axum::body::Bytes::copy_from_slice(bytes));
            }
        };
        return Response::builder()
            .header("content-type", "audio/mpeg")
            .body(Body::from_stream(body))
            .unwrap();
    }
    if name == "unsafe.m3u8" {
        return Response::builder()
            .header("content-type", "application/vnd.apple.mpegurl")
            .body(Body::from("#EXTM3U\nfile:///storage/private.wav\n"))
            .unwrap();
    }
    if name == "unquoted.m3u8" {
        return Response::builder()
            .header("content-type", "application/vnd.apple.mpegurl")
            .body(Body::from(
                "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=key.bin\naudio.wav\n",
            ))
            .unwrap();
    }
    if name == "large.m3u8" {
        return Response::builder()
            .header("content-type", "application/vnd.apple.mpegurl")
            .body(Body::from(format!("#EXTM3U\n{}", "#".repeat(1024 * 1024))))
            .unwrap();
    }
    let playlist = if name == "master.m3u8" {
        Some("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=128000\nchild.m3u8?quality=1\n")
    } else if name == "child.m3u8" {
        Some(
            "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"key.bin\"\n#EXT-X-MAP:URI=\"init.bin\"\n#EXTINF:6,\naudio.wav?segment=1\n#EXT-X-ENDLIST\n",
        )
    } else {
        None
    };
    if let Some(text) = playlist {
        return Response::builder()
            .header("content-type", "application/vnd.apple.mpegurl")
            .body(Body::from(text))
            .unwrap();
    }
    assert_eq!(headers.get("referer").unwrap(), "https://provider.test/");
    let data = &state.data;
    let range = headers.get("range").and_then(|v| v.to_str().ok());
    let (start, end) = range
        .and_then(|v| v.strip_prefix("bytes="))
        .and_then(|v| v.split_once('-'))
        .map(|(a, b)| (a.parse::<usize>().unwrap(), b.parse::<usize>().unwrap()))
        .unwrap_or((0, data.len() - 1));
    let mut response = Response::builder()
        .status(if range.is_some() { 206 } else { 200 })
        .header("content-type", "audio/wav")
        .header("accept-ranges", "bytes")
        .header("content-length", end - start + 1);
    if range.is_some() {
        response = response.header(
            "content-range",
            format!("bytes {start}-{end}/{}", data.len()),
        );
    }
    response
        .body(Body::from(data[start..=end].to_vec()))
        .unwrap()
}
fn source(server: &Server, name: &str) -> Value {
    json!({"url":format!("{}/{name}", server.url), "headers":{"Referer":"https://provider.test/"}})
}

#[tokio::test]
async fn ordinary_audio_retains_range_headers_and_head_without_origin_credentials() {
    let gate = online();
    let proxy = MediaProxy::start().await.unwrap();
    let origin = server((0..100).collect()).await;
    let original = guard(&gate);
    let protected = proxy
        .protect_playback(source(&origin, "audio.wav"), &original)
        .unwrap();
    assert_eq!(origin.state.calls.load(Ordering::SeqCst), 0);
    assert_eq!(protected["headers"], json!({}));
    let url = protected["url"].as_str().unwrap();
    assert!(!url.starts_with(&origin.url));
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let response = client
        .get(url)
        .header("range", "bytes=10-19")
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(response.headers()["content-range"], "bytes 10-19/100");
    assert_eq!(
        response.bytes().await.unwrap().as_ref(),
        &(10..20).collect::<Vec<u8>>()
    );
    let response = client.head(url).send().await.unwrap();
    assert_eq!(response.headers()["content-length"], "100");
    assert!(response.bytes().await.unwrap().is_empty());
    switch(&gate, "local");
    let count = origin.state.calls.load(Ordering::SeqCst);
    assert_eq!(
        client.get(url).send().await.unwrap().status(),
        StatusCode::FORBIDDEN
    );
    switch(&gate, "online");
    assert_eq!(
        client.head(url).send().await.unwrap().status(),
        StatusCode::FORBIDDEN
    );
    assert_eq!(origin.state.calls.load(Ordering::SeqCst), count);
    assert!(
        proxy
            .bind_playback_policy(&protected, &guard(&gate))
            .is_err()
    );
    let fresh = proxy
        .protect_playback(source(&origin, "audio.wav"), &guard(&gate))
        .unwrap();
    assert_eq!(
        client
            .get(fresh["url"].as_str().unwrap())
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap()
            .len(),
        100
    );
}

#[tokio::test]
async fn revoked_body_and_redirect_do_not_emit_late_bytes_or_dispatch_target() {
    let gate = online();
    let proxy = MediaProxy::start().await.unwrap();
    let origin = server(vec![7; 100]).await;
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let protected = proxy
        .protect_playback(source(&origin, "stall.wav"), &guard(&gate))
        .unwrap();
    let mut response = client
        .get(protected["url"].as_str().unwrap())
        .send()
        .await
        .unwrap();
    assert_eq!(response.chunk().await.unwrap().unwrap().as_ref(), b"first");
    origin.state.stalled.notified().await;
    switch(&gate, "local");
    let tail = tokio::time::timeout(Duration::from_secs(1), response.chunk())
        .await
        .unwrap();
    assert!(tail.is_err() || tail.unwrap().is_none());
    origin.state.release.notify_one();
    switch(&gate, "online");
    let redirected = proxy
        .protect_playback(source(&origin, "redirect"), &guard(&gate))
        .unwrap();
    let url = redirected["url"].as_str().unwrap().to_owned();
    let http = client.clone();
    let task = tokio::spawn(async move { http.get(url).send().await.unwrap() });
    origin.state.stalled.notified().await;
    let count = origin.state.calls.load(Ordering::SeqCst);
    switch(&gate, "local");
    switch(&gate, "online");
    origin.state.release.notify_one();
    assert_eq!(task.await.unwrap().status(), StatusCode::BAD_GATEWAY);
    assert_eq!(origin.state.calls.load(Ordering::SeqCst), count);
}

#[tokio::test]
async fn hls_variants_keys_maps_and_segments_inherit_the_original_epoch() {
    let gate = online();
    let proxy = MediaProxy::start().await.unwrap();
    let origin = server(vec![1, 2, 3, 4]).await;
    let protected = proxy
        .protect_playback(source(&origin, "master.m3u8"), &guard(&gate))
        .unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let master = client
        .get(protected["url"].as_str().unwrap())
        .send()
        .await
        .unwrap()
        .text()
        .await
        .unwrap();
    assert!(!master.contains(&origin.url));
    let variant = master.lines().find(|line| !line.starts_with('#')).unwrap();
    assert!(variant.ends_with(".m3u8"));
    let child = client
        .get(variant)
        .send()
        .await
        .unwrap()
        .text()
        .await
        .unwrap();
    let mut urls = Vec::new();
    for line in child.lines() {
        if let Some((_, value)) = line.split_once("URI=\"") {
            urls.push(value.split('"').next().unwrap());
        } else if !line.starts_with('#') && !line.is_empty() {
            urls.push(line);
        }
    }
    assert_eq!(urls.len(), 3);
    for url in &urls {
        assert!(!url.starts_with(&origin.url));
        assert_eq!(
            client
                .get(*url)
                .send()
                .await
                .unwrap()
                .bytes()
                .await
                .unwrap()
                .as_ref(),
            &[1, 2, 3, 4]
        );
    }
    switch(&gate, "local");
    switch(&gate, "online");
    let count = origin.state.calls.load(Ordering::SeqCst);
    for url in urls {
        assert_eq!(
            client.get(url).send().await.unwrap().status(),
            StatusCode::FORBIDDEN
        );
    }
    assert_eq!(origin.state.calls.load(Ordering::SeqCst), count);
}

#[tokio::test]
async fn encrypted_range_sessions_reject_revocation_and_cannot_be_reauthorized() {
    let gate = online();
    let proxy = MediaProxy::start().await.unwrap();
    let vectors: Value =
        serde_json::from_str(include_str!("../../baka-crypto/tests/vectors.json")).unwrap();
    let row = vectors["qmc2"]
        .as_array()
        .unwrap()
        .iter()
        .find(|row| row["key"] == "mapl-medium")
        .unwrap();
    // Use the same QMC fixture contract as the existing streaming regression.
    let origin = server(vec![0; 1024]).await;
    let mut encrypted = source(&origin, "audio.wav");
    encrypted["ekey"] = row["ekey"].clone();
    let prepared = proxy.resolve(encrypted).await.unwrap();
    proxy
        .bind_playback_policy(&prepared, &guard(&gate))
        .unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    assert_eq!(
        client
            .head(prepared["url"].as_str().unwrap())
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::OK
    );
    switch(&gate, "local");
    switch(&gate, "online");
    let count = origin.state.calls.load(Ordering::SeqCst);
    assert_eq!(
        client
            .get(prepared["url"].as_str().unwrap())
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::FORBIDDEN
    );
    assert_eq!(origin.state.calls.load(Ordering::SeqCst), count);
}

#[tokio::test]
async fn revocation_closes_origin_even_when_the_player_stops_reading() {
    let gate = online();
    let proxy = MediaProxy::start().await.unwrap();
    let origin = server(vec![0; 8]).await;
    let source = proxy
        .protect_playback(source(&origin, "backpressure.wav"), &guard(&gate))
        .unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let mut response = client
        .get(source["url"].as_str().unwrap())
        .send()
        .await
        .unwrap();
    assert!(response.chunk().await.unwrap().is_some());
    origin.state.stalled.notified().await;
    // Keep the downstream response alive without consuming any more bytes.
    switch(&gate, "local");
    tokio::time::timeout(Duration::from_secs(3), origin.state.closed.notified())
        .await
        .unwrap();
    drop(response);
}

#[tokio::test]
async fn mislabeled_fragmented_hls_is_rewritten_and_unsafe_manifests_are_rejected() {
    let gate = online();
    let proxy = MediaProxy::start().await.unwrap();
    let origin = server(vec![1, 2]).await;
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let protected = proxy
        .protect_playback(source(&origin, "opaque"), &guard(&gate))
        .unwrap();
    let response = client
        .get(protected["url"].as_str().unwrap())
        .send()
        .await
        .unwrap();
    assert_eq!(
        response.headers()["content-type"],
        "application/vnd.apple.mpegurl"
    );
    let playlist = response.text().await.unwrap();
    assert!(playlist.starts_with("#EXTM3U"));
    let segment = playlist
        .lines()
        .find(|line| !line.starts_with('#'))
        .unwrap();
    assert!(!segment.starts_with(&origin.url));
    assert_eq!(
        client
            .get(segment)
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap()
            .as_ref(),
        &[1, 2]
    );
    for name in ["unsafe.m3u8", "unquoted.m3u8", "large.m3u8"] {
        let protected = proxy
            .protect_playback(source(&origin, name), &guard(&gate))
            .unwrap();
        assert_eq!(
            client
                .get(protected["url"].as_str().unwrap())
                .send()
                .await
                .unwrap()
                .status(),
            StatusCode::BAD_GATEWAY
        );
    }
}

#[tokio::test]
async fn current_stream_lease_keeps_hls_children_without_reopening_other_audio() {
    let gate = online();
    let proxy = MediaProxy::start().await.unwrap();
    let origin = server(vec![1, 2, 3, 4]).await;
    let selected = guard(&gate);
    let other_guard = guard(&gate);
    assert_eq!(selected.cache_scope(), other_guard.cache_scope());
    let current = proxy
        .protect_playback(source(&origin, "master.m3u8"), &selected)
        .unwrap();
    let other = proxy
        .protect_playback(source(&origin, "audio.wav"), &other_guard)
        .unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let master = client
        .get(current["url"].as_str().unwrap())
        .send()
        .await
        .unwrap()
        .text()
        .await
        .unwrap();
    let variant = master.lines().find(|line| !line.starts_with('#')).unwrap();
    let lease = selected
        .current_stream(
            "player-current".into(),
            json!({"providerId":"test","kind":"music","id":"current"}),
        )
        .unwrap();
    let revision = command(&gate, json!({"op":"snapshot"}))["revision"].clone();
    command(
        &gate,
        json!({"op":"commit","revision":revision,"transition":{"type":"continueStream","stream":lease}}),
    );
    assert!(!gate.allowed());
    let calls = origin.state.calls.load(Ordering::SeqCst);
    assert_eq!(
        client
            .get(other["url"].as_str().unwrap())
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::FORBIDDEN
    );
    assert_eq!(origin.state.calls.load(Ordering::SeqCst), calls);
    // The variant is first fetched AFTER entering local; its newly rewritten
    // keys/maps/segments retain the selected original chain, not a new permit.
    let child = client
        .get(variant)
        .send()
        .await
        .unwrap()
        .text()
        .await
        .unwrap();
    let mut urls = Vec::new();
    for line in child.lines() {
        if let Some((_, value)) = line.split_once("URI=\"") {
            urls.push(value.split('"').next().unwrap());
        } else if !line.starts_with('#') && !line.is_empty() {
            urls.push(line);
        }
    }
    assert_eq!(urls.len(), 3);
    for url in &urls {
        assert_eq!(
            client
                .get(*url)
                .send()
                .await
                .unwrap()
                .bytes()
                .await
                .unwrap()
                .as_ref(),
            &[1, 2, 3, 4]
        );
    }
    command(
        &gate,
        json!({"op":"releaseStream","playbackSession":"player-current"}),
    );
    let calls = origin.state.calls.load(Ordering::SeqCst);
    for url in &urls {
        assert_eq!(
            client.get(*url).send().await.unwrap().status(),
            StatusCode::FORBIDDEN
        );
    }
    assert_eq!(
        client.get(variant).send().await.unwrap().status(),
        StatusCode::FORBIDDEN
    );
    switch(&gate, "online");
    assert_eq!(
        client
            .get(current["url"].as_str().unwrap())
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::FORBIDDEN
    );
    assert_eq!(origin.state.calls.load(Ordering::SeqCst), calls);
}

#[tokio::test]
async fn releasing_current_stream_cancels_an_already_open_audio_body() {
    let gate = online();
    let proxy = MediaProxy::start().await.unwrap();
    let origin = server(vec![1, 2, 3, 4]).await;
    let selected = guard(&gate);
    let current = proxy
        .protect_playback(source(&origin, "stall.wav"), &selected)
        .unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let mut response = client
        .get(current["url"].as_str().unwrap())
        .send()
        .await
        .unwrap();
    assert_eq!(response.chunk().await.unwrap().unwrap().as_ref(), b"first");
    let lease = selected
        .current_stream(
            "player-current".into(),
            json!({"providerId":"test","kind":"music","id":"current"}),
        )
        .unwrap();
    let revision = command(&gate, json!({"op":"snapshot"}))["revision"].clone();
    command(
        &gate,
        json!({"op":"commit","revision":revision,"transition":{"type":"continueStream","stream":lease}}),
    );
    // Existing body stays admitted until its own lease is released.
    assert!(selected.is_current());
    command(
        &gate,
        json!({"op":"releaseStream","playbackSession":"player-current"}),
    );
    let tail = tokio::time::timeout(Duration::from_secs(1), response.chunk())
        .await
        .unwrap();
    assert!(tail.is_err() || tail.unwrap().is_none());
}

fn download_root(gate: &WorkspaceTransport) -> WorkspaceRequestGuard {
    let permit = serde_json::from_value(command(
        gate,
        json!({"op":"permit","capability":"download"}),
    ))
    .unwrap();
    gate.admit_download_task(&permit, "decoder-download".into(), 0)
        .unwrap()
        .guard()
}
#[tokio::test]
async fn download_decoder_discovery_and_reads_retain_the_selected_task() {
    let gate = online();
    let root = download_root(&gate);
    let proxy = MediaProxy::start().await.unwrap();
    let vectors: Value =
        serde_json::from_str(include_str!("../../baka-crypto/tests/vectors.json")).unwrap();
    let row = vectors["qmc2"]
        .as_array()
        .unwrap()
        .iter()
        .find(|row| row["key"] == "mapl-medium" && row["off"] == 0 && row["len"] == 128)
        .unwrap();
    let origin = server(hex::decode(row["cipher"].as_str().unwrap()).unwrap()).await;
    let expected = hex::decode(row["out"].as_str().unwrap()).unwrap();
    let revision = command(&gate, json!({"op":"snapshot"}))["revision"].clone();
    command(
        &gate,
        json!({"op":"commit","revision":revision,"transition":{"type":"continueTasks","stream":null,"downloads":[root.current_download().unwrap()]}}),
    );
    assert!(!gate.allowed());
    let mut input = source(&origin, "audio.wav");
    input["ekey"] = row["ekey"].clone();
    let prepared = proxy.resolve_download(input, &root).await.unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let url = prepared["url"].as_str().unwrap();
    let response = client
        .get(url)
        .header("range", "bytes=5-17")
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(response.bytes().await.unwrap().as_ref(), &expected[5..18]);
    root.retire_download_task().unwrap();
    let count = origin.state.calls.load(Ordering::SeqCst);
    assert_eq!(
        client.get(url).send().await.unwrap().status(),
        StatusCode::FORBIDDEN
    );
    assert_eq!(origin.state.calls.load(Ordering::SeqCst), count);
}
#[tokio::test]
async fn release_cancels_download_decoder_discovery_before_redirect_dispatch() {
    let gate = online();
    let root = download_root(&gate);
    let proxy = MediaProxy::start().await.unwrap();
    let origin = server(vec![0; 1024]).await;
    let vectors: Value =
        serde_json::from_str(include_str!("../../baka-crypto/tests/vectors.json")).unwrap();
    let row = vectors["qmc2"]
        .as_array()
        .unwrap()
        .iter()
        .find(|row| row["key"] == "mapl-medium")
        .unwrap();
    let mut input = source(&origin, "redirect");
    input["ekey"] = row["ekey"].clone();
    let pending = proxy.resolve_download(input, &root);
    tokio::pin!(pending);
    tokio::select! { _=origin.state.stalled.notified()=>{},result=&mut pending=>panic!("discovery unexpectedly settled: {result:?}") }
    root.retire_download_task().unwrap();
    origin.state.release.notify_one();
    assert!(
        tokio::time::timeout(Duration::from_secs(2), pending)
            .await
            .unwrap()
            .is_err()
    );
    assert_eq!(origin.state.calls.load(Ordering::SeqCst), 1);
}
