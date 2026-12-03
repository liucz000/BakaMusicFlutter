use super::*;
use axum::routing::get;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use tokio::task::JoinHandle;

const EAC3: &[u8] = include_bytes!("../eac3/stereo.m4a");
const AAC: &[u8] = include_bytes!("../../tests/fixtures/alac/tone-aac.m4a");

#[derive(Clone)]
struct OriginState {
    data: Arc<Vec<u8>>,
    calls: Arc<AtomicUsize>,
    stall: Arc<AtomicBool>,
    changed: Arc<AtomicBool>,
    etag: Arc<AtomicBool>,
    requested: Arc<AtomicUsize>,
    range: Arc<AtomicBool>,
    fail: Arc<AtomicBool>,
}
struct Origin {
    url: String,
    state: OriginState,
    task: JoinHandle<()>,
}
impl Drop for Origin {
    fn drop(&mut self) {
        self.task.abort();
    }
}
async fn origin(data: &[u8]) -> Origin {
    let state = OriginState {
        data: Arc::new(data.to_vec()),
        calls: Arc::new(AtomicUsize::new(0)),
        stall: Arc::new(AtomicBool::new(false)),
        changed: Arc::new(AtomicBool::new(false)),
        etag: Arc::new(AtomicBool::new(true)),
        requested: Arc::new(AtomicUsize::new(0)),
        range: Arc::new(AtomicBool::new(true)),
        fail: Arc::new(AtomicBool::new(false)),
    };
    async fn get_media(State(state): State<OriginState>, headers: HeaderMap) -> Response {
        state.calls.fetch_add(1, Ordering::SeqCst);
        if state.fail.load(Ordering::SeqCst) {
            return Response::builder().status(503).body(Body::empty()).unwrap();
        }
        if !state.range.load(Ordering::SeqCst) {
            return Response::builder()
                .status(200)
                .header("content-length", state.data.len().to_string())
                .body(Body::from(state.data.as_ref().clone()))
                .unwrap();
        }
        let (start, end) = parse_range(
            headers.get("range").and_then(|v| v.to_str().ok()),
            state.data.len() as u64,
        )
        .unwrap();
        let bytes = state.data[start as usize..=end as usize].to_vec();
        state.requested.fetch_add(bytes.len(), Ordering::SeqCst);
        let stalled = state.stall.load(Ordering::SeqCst);
        let body = Body::from_stream(async_stream::stream! {
            if stalled { std::future::pending::<()>().await; }
            yield Ok::<_, io::Error>(Bytes::from(bytes));
        });
        let response = Response::builder()
            .status(206)
            .header(
                "content-range",
                format!("bytes {start}-{end}/{}", state.data.len()),
            )
            .header("content-length", (end - start + 1).to_string());
        let response = if state.etag.load(Ordering::SeqCst) {
            response.header(
                "etag",
                if state.changed.load(Ordering::SeqCst) {
                    "\"changed\""
                } else {
                    "\"original\""
                },
            )
        } else {
            response
        };
        response.body(body).unwrap()
    }
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}/audio.mp4", listener.local_addr().unwrap());
    let router = Router::new()
        .route("/audio.mp4", get(get_media))
        .with_state(state.clone());
    let task = tokio::spawn(async move {
        axum::serve(listener, router).await.unwrap();
    });
    Origin { url, state, task }
}
fn client() -> Client {
    baka_plugin_host::http_client_builder()
        .no_proxy()
        .timeout(Duration::from_secs(5))
        .build()
        .unwrap()
}
async fn until(mut condition: impl FnMut() -> bool) {
    tokio::time::timeout(Duration::from_secs(3), async {
        while !condition() {
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
    })
    .await
    .unwrap();
}
fn source(origin: &Origin) -> Value {
    serde_json::json!({"url":origin.url,"quality":"dolby_768"})
}

fn fallback(source: &Value) -> &str {
    source["compatibilitySource"]["url"].as_str().unwrap()
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn owned_original_eac3_fallback_pins_registered_parent() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("original.m4a");
    std::fs::write(&path, EAC3).unwrap();
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy
        .prepare_local_playback(
            serde_json::json!({"url":Url::from_file_path(&path).unwrap().as_str()}),
            std::fs::File::open(&path).unwrap(),
            false,
        )
        .await
        .unwrap();
    let token = |raw: &str| {
        Url::parse(raw)
            .unwrap()
            .path()
            .strip_prefix("/stream/")
            .unwrap()
            .split('.')
            .next()
            .unwrap()
            .to_owned()
    };
    {
        let sessions = proxy.shared.sessions.lock().unwrap();
        let primary = &sessions[&token(prepared["url"].as_str().unwrap())].session;
        assert!(matches!(primary.decoder, Decoder::Original(_)));
        let fallback = &sessions[&token(fallback(&prepared))];
        assert!(Arc::ptr_eq(fallback._parent.as_ref().unwrap(), primary));
    }
    let response = client()
        .get(fallback(&prepared))
        .header("range", "bytes=0-103")
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
    let bytes = response.bytes().await.unwrap();
    assert_eq!(&bytes[..4], b"RIFF");
    proxy.release_playback(prepared["_playbackLease"].as_str().unwrap());
    assert!(
        client()
            .get(fallback(&prepared))
            .send()
            .await
            .unwrap()
            .status()
            .is_client_error()
    );
}
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn system_source_is_preserved_and_fallback_pcm_ranges_match_reader() {
    let origin = origin(EAC3).await;
    let proxy = MediaProxy::start().await.unwrap();
    let mut original = source(&origin);
    original["headers"] = serde_json::json!({"X-Test":"value"});
    original["audioInfo"] = serde_json::json!({"codec":"eac3","decoder":"platform"});
    let prepared = proxy
        .prepare_playback_with_policy(original.clone(), false)
        .await
        .unwrap();
    let mut primary = prepared.clone();
    primary
        .as_object_mut()
        .unwrap()
        .remove("compatibilitySource");
    assert_eq!(primary, original);
    assert_eq!(origin.state.calls.load(Ordering::SeqCst), 0);
    assert_eq!(
        prepared["compatibilitySource"]["playbackDecoder"],
        "rust-eac3-pcm"
    );
    let mut reference = Eac3Reader::open_media(Box::new(io::Cursor::new(EAC3.to_vec()))).unwrap();
    let mut bytes = vec![0; reference.len() as usize];
    reference.read_at(0, &mut bytes).unwrap();
    let client = client();
    let url = fallback(&prepared);
    let head = client.head(url).send().await.unwrap();
    assert_eq!(head.status(), StatusCode::OK);
    assert_eq!(head.headers()["content-length"], bytes.len().to_string());
    for (start, end) in [
        (0, bytes.len() - 1),
        (3, 25),
        (65, 79),
        (69, 241),
        (bytes.len() - 7, bytes.len() - 1),
    ] {
        let response = client
            .get(url)
            .header("range", format!("bytes={start}-{end}"))
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(&response.bytes().await.unwrap()[..], &bytes[start..=end]);
    }
    assert_eq!(
        client
            .get(url)
            .header("range", format!("bytes={}-", bytes.len()))
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::RANGE_NOT_SATISFIABLE
    );
    origin.state.changed.store(true, Ordering::SeqCst);
    let response = client.get(url).header("range", "bytes=68-99").send().await;
    assert!(response.is_err() || response.unwrap().bytes().await.is_err());
}
#[tokio::test]
async fn unsupported_native_fallback_does_not_block_system_source() {
    let proxy = MediaProxy::start().await.unwrap();
    let file = serde_json::json!({"url":"file:///portable/audio.ac4","quality":"dolby"});
    assert_eq!(
        proxy.prepare_eac3_playback(file.clone()).await.unwrap(),
        file
    );
    for data in [AAC, b"\xac\x40raw AC-4 payload", b"#EXTM3U\nmedia.aac\n"] {
        let origin = origin(data).await;
        let original = source(&origin);
        let prepared = proxy
            .prepare_playback_with_policy(original.clone(), false)
            .await
            .unwrap();
        assert_eq!(prepared["url"], original["url"]);
        assert_eq!(origin.state.calls.load(Ordering::SeqCst), 0);
        assert_eq!(
            client()
                .head(fallback(&prepared))
                .send()
                .await
                .unwrap()
                .status(),
            StatusCode::BAD_GATEWAY
        );
    }
    let origin = origin(EAC3).await;
    origin.state.range.store(false, Ordering::SeqCst);
    let prepared = proxy.prepare_eac3_playback(source(&origin)).await.unwrap();
    assert_eq!(prepared["url"], origin.url);
    assert_eq!(
        client()
            .head(fallback(&prepared))
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::BAD_GATEWAY
    );
    origin.state.range.store(true, Ordering::SeqCst);
    origin.state.fail.store(true, Ordering::SeqCst);
    let prepared = proxy.prepare_eac3_playback(source(&origin)).await.unwrap();
    assert_eq!(
        client()
            .head(fallback(&prepared))
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::BAD_GATEWAY
    );
}
#[tokio::test]
async fn non_candidates_and_explicit_ac4_remain_unchanged_without_requests() {
    let origin = origin(AAC).await;
    let proxy = MediaProxy::start().await.unwrap();
    for original in [
        serde_json::json!({"url":origin.url,"quality":"128k"}),
        serde_json::json!({"url":origin.url,"quality":"dolby","codec":"ac4"}),
    ] {
        assert_eq!(
            proxy
                .prepare_playback_with_policy(original.clone(), false)
                .await
                .unwrap(),
            original
        );
    }
    assert_eq!(origin.state.calls.load(Ordering::SeqCst), 0);
}
#[tokio::test]
async fn no_etag_fallback_decodes_and_startup_skips_large_padding() {
    let mut data = EAC3.to_vec();
    let padding = 8 * 1024 * 1024u32;
    data.extend_from_slice(&padding.to_be_bytes());
    data.extend_from_slice(b"free");
    data.resize(data.len() + padding as usize - 8, 0);
    let origin = origin(&data).await;
    origin.state.etag.store(false, Ordering::SeqCst);
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy.prepare_eac3_playback(source(&origin)).await.unwrap();
    assert_eq!(origin.state.calls.load(Ordering::SeqCst), 0);
    let response = client()
        .get(fallback(&prepared))
        .header("range", "bytes=68-131")
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(response.bytes().await.unwrap().len(), 64);
    assert!(origin.state.requested.load(Ordering::SeqCst) < 2 * 1024 * 1024);
}
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn dropping_body_releases_stalled_native_worker() {
    let origin = origin(EAC3).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy.prepare_eac3_playback(source(&origin)).await.unwrap();
    let client = client();
    assert_eq!(
        client
            .head(fallback(&prepared))
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::OK
    );
    origin.state.stall.store(true, Ordering::SeqCst);
    let calls = origin.state.calls.load(Ordering::SeqCst);
    let response = client.get(fallback(&prepared)).send().await.unwrap();
    until(|| origin.state.calls.load(Ordering::SeqCst) > calls).await;
    assert_eq!(proxy.shared.flac_workers.available_permits(), 3);
    drop(response);
    until(|| proxy.shared.flac_workers.available_permits() == 4).await;
}
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn cancelling_lazy_discovery_releases_stalled_worker() {
    let origin = origin(EAC3).await;
    origin.state.stall.store(true, Ordering::SeqCst);
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy.prepare_eac3_playback(source(&origin)).await.unwrap();
    let token = fallback(&prepared)
        .split("/stream/")
        .nth(1)
        .unwrap()
        .split('.')
        .next()
        .unwrap();
    let session = proxy
        .shared
        .sessions
        .lock()
        .unwrap()
        .get(token)
        .unwrap()
        .session
        .clone();
    let task = tokio::spawn(materialize(proxy.shared.clone(), session));
    until(|| origin.state.calls.load(Ordering::SeqCst) >= 2).await;
    assert_eq!(proxy.shared.flac_workers.available_permits(), 3);
    task.abort();
    assert!(task.await.is_err());
    until(|| proxy.shared.flac_workers.available_permits() == 4).await;
}
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn revoked_fallback_cancels_stalled_discovery_and_rejects_old_url() {
    use baka_core::workspace::NetworkCapability;
    use baka_plugin_host::workspace_transport::WorkspaceTransport;
    let gate = WorkspaceTransport::default();
    let command = |value: Value| {
        gate.command(serde_json::json!({"version":1,"command":value}))
            .unwrap()
    };
    command(serde_json::json!({"op":"restore","preferences":null}));
    let revision = command(serde_json::json!({"op":"snapshot"}))["revision"].clone();
    command(
        serde_json::json!({"op":"commit","revision":revision,"transition":{"type":"unlock","confirmed":true}}),
    );
    let revision = command(serde_json::json!({"op":"snapshot"}))["revision"].clone();
    command(
        serde_json::json!({"op":"commit","revision":revision,"transition":{"type":"switch","mode":"online"}}),
    );
    let guard = gate.admit(NetworkCapability::Stream).unwrap().guard();
    let origin = origin(EAC3).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy.prepare_eac3_playback(source(&origin)).await.unwrap();
    proxy.bind_playback_policy(&prepared, &guard).unwrap();
    origin.state.stall.store(true, Ordering::SeqCst);
    let url = fallback(&prepared).to_owned();
    let task = tokio::spawn(async move { client().head(url).send().await });
    until(|| origin.state.calls.load(Ordering::SeqCst) >= 2).await;
    let revision = command(serde_json::json!({"op":"snapshot"}))["revision"].clone();
    command(
        serde_json::json!({"op":"commit","revision":revision,"transition":{"type":"switch","mode":"local"}}),
    );
    until(|| proxy.shared.flac_workers.available_permits() == 4).await;
    let response = task.await.unwrap().unwrap();
    assert_eq!(response.status(), StatusCode::BAD_GATEWAY);
    assert_eq!(
        client()
            .get(fallback(&prepared))
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::FORBIDDEN
    );
}
#[tokio::test]
async fn malformed_eac3_fails_only_the_optional_native_fallback() {
    let mut data = EAC3.to_vec();
    let dec3 = data.windows(4).position(|w| w == b"dec3").unwrap();
    data[dec3 + 4..dec3 + 8].fill(0xff);
    let origin = origin(&data).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy
        .prepare_playback_with_policy(source(&origin), false)
        .await
        .unwrap();
    assert_eq!(prepared["url"], origin.url);
    assert_eq!(origin.state.calls.load(Ordering::SeqCst), 0);
    assert_eq!(
        client()
            .head(fallback(&prepared))
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::BAD_GATEWAY
    );
    assert_eq!(
        client()
            .get(prepared["url"].as_str().unwrap())
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::PARTIAL_CONTENT
    );
}
