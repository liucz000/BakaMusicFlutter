//! Admission and discovery share a bounded body; decoding still pins its entity.
use axum::{Router, body::Body, extract::State, http::HeaderMap, response::Response, routing::get};
use baka_proxy::MediaProxy;
use serde_json::json;
use std::sync::{Arc, Mutex};
use tokio::{net::TcpListener, sync::Notify};

#[derive(Clone)]
struct Origin {
    bytes: Arc<Vec<u8>>,
    requests: Arc<Mutex<Vec<HeaderMap>>>,
    held_tail: Option<(usize, Arc<Notify>)>,
    changed: bool,
    body_started: Arc<Notify>,
    body_closed: Arc<Notify>,
    initial_mode: Arc<Mutex<Option<&'static str>>>,
}

struct BodyClosed(Arc<Notify>);
impl Drop for BodyClosed {
    fn drop(&mut self) {
        self.0.notify_one();
    }
}

async fn serve(State(origin): State<Origin>, headers: HeaderMap) -> Response {
    origin.requests.lock().unwrap().push(headers.clone());
    let range = headers["range"]
        .to_str()
        .unwrap()
        .strip_prefix("bytes=")
        .unwrap();
    let (start, end) = range.split_once('-').unwrap();
    let start = start.parse::<usize>().unwrap();
    let end = end.parse::<usize>().unwrap().min(origin.bytes.len() - 1);
    let mode = *origin.initial_mode.lock().unwrap();
    let initial_mode = if headers["range"] == "bytes=0-262143" {
        mode
    } else {
        None
    };
    let body = match origin.held_tail {
        Some((split, gate)) if start == 0 && end >= split => {
            let bytes = origin.bytes.clone();
            Body::from_stream(async_stream::stream! {
                let _closed = BodyClosed(origin.body_closed);
                origin.body_started.notify_one();
                yield Ok::<_, std::io::Error>(axum::body::Bytes::copy_from_slice(&bytes[..split]));
                gate.notified().await;
                yield Ok::<_, std::io::Error>(axum::body::Bytes::copy_from_slice(&bytes[split..=end]));
            })
        }
        _ => Body::from(origin.bytes[start..=end].to_vec()),
    };
    let mut response = Response::builder()
        .status(match initial_mode {
            Some("ignored-range") => 200,
            Some("unavailable") => 503,
            _ => 206,
        })
        .header(
            "content-range",
            format!(
                "bytes {}-{end}/{}",
                start + usize::from(initial_mode == Some("wrong-range")),
                origin.bytes.len()
            ),
        )
        .header(
            "content-length",
            end - start + 1 + usize::from(initial_mode == Some("wrong-length")),
        )
        .header(
            "etag",
            if (origin.changed || mode == Some("changed-etag")) && headers.contains_key("if-match")
            {
                "\"replacement\""
            } else {
                "\"original\""
            },
        );
    if initial_mode == Some("encoded") {
        response = response.header("content-encoding", "gzip");
    }
    response.body(body).unwrap()
}

async fn origin(
    bytes: Vec<u8>,
    held_tail: Option<(usize, Arc<Notify>)>,
    changed: bool,
) -> (String, Origin, tokio::task::JoinHandle<()>) {
    let origin = Origin {
        bytes: Arc::new(bytes),
        requests: Arc::new(Mutex::new(Vec::new())),
        held_tail,
        changed,
        body_started: Arc::new(Notify::new()),
        body_closed: Arc::new(Notify::new()),
        initial_mode: Arc::new(Mutex::new(None)),
    };
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}/audio", listener.local_addr().unwrap());
    let app = Router::new()
        .route("/audio", get(serve))
        .with_state(origin.clone());
    let server = tokio::spawn(async move {
        axum::serve(listener, app).await.unwrap();
    });
    (url, origin, server)
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn declared_alac_reuses_admission_body_instead_of_reopening_header() {
    let mut counts = Vec::new();
    let mut initial_ranges = Vec::new();
    for (bits, bytes) in [
        (16, include_bytes!("fixtures/alac/tone16.m4a").as_slice()),
        (24, include_bytes!("fixtures/alac/tone24.m4a").as_slice()),
    ] {
        let (url, origin, server) = origin(bytes.to_vec(), None, false).await;
        let proxy = MediaProxy::start().await.unwrap();
        let prepared = proxy
            .prepare_playback(json!({"url":url,"codec":"alac"}))
            .await
            .unwrap();
        assert_eq!(prepared["playbackDecoder"], "rust-alac-pcm");
        let requests = origin.requests.lock().unwrap();
        eprintln!("ALAC{bits} preparation requests: {}", requests.len());
        counts.push((bits, requests.len()));
        initial_ranges.push(requests[0]["range"].clone());
        drop(requests);
        server.abort();
    }
    assert_eq!(counts, [(16, 1), (24, 3)]);
    assert!(initial_ranges.iter().all(|range| range == "bytes=0-262143"));
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn opaque_alac_reuses_discovered_layout_instead_of_reopening_container() {
    let mut counts = Vec::new();
    for (bits, bytes) in [
        (16, include_bytes!("fixtures/alac/tone16.m4a").as_slice()),
        (24, include_bytes!("fixtures/alac/tone24.m4a").as_slice()),
    ] {
        let (url, origin, server) = origin(bytes.to_vec(), None, false).await;
        let proxy = MediaProxy::start().await.unwrap();
        let prepared = proxy.prepare_playback(json!({"url":url})).await.unwrap();
        assert_eq!(prepared["playbackDecoder"], "rust-alac-pcm");
        assert_eq!(prepared["audioInfo"]["sourceBits"], bits);
        let requests = origin.requests.lock().unwrap();
        eprintln!(
            "Opaque ALAC{bits} preparation requests: {} ({:?})",
            requests.len(),
            requests.iter().map(|h| &h["range"]).collect::<Vec<_>>()
        );
        counts.push((bits, requests.len()));
        drop(requests);
        server.abort();
    }
    assert_eq!(counts, [(16, 3), (24, 4)]);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn opaque_alac_rejects_invalid_discovery_admission_without_registering_pcm() {
    for mode in [
        "ignored-range",
        "wrong-range",
        "wrong-length",
        "encoded",
        "unavailable",
    ] {
        let bytes = include_bytes!("fixtures/alac/tone16.m4a").to_vec();
        let (url, origin, server) = origin(bytes, None, false).await;
        *origin.initial_mode.lock().unwrap() = Some(mode);
        let proxy = MediaProxy::start().await.unwrap();
        let result = proxy.prepare_playback(json!({"url":url})).await;
        if mode == "ignored-range" {
            assert!(result.unwrap_err().contains("requires HTTP Range"));
        } else {
            // Invalid generic discovery remains best effort, leaving the
            // encoded source available rather than publishing an unsafe PCM.
            let source = result.unwrap();
            assert_eq!(source["url"], url, "{mode}");
            assert!(source.get("playbackDecoder").is_none(), "{mode}");
        }
        server.abort();
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn non_alac_discovery_does_not_require_alac_range_admission() {
    for (bytes, expected) in [
        (
            include_bytes!("fixtures/alac/tone-aac.m4a").as_slice(),
            None,
        ),
        (
            include_bytes!("fixtures/alac/tone-eac3.m4a").as_slice(),
            Some("rust-eac3-pcm"),
        ),
    ] {
        let (url, origin, server) = origin(bytes.to_vec(), None, false).await;
        *origin.initial_mode.lock().unwrap() = Some("ignored-range");
        let proxy = MediaProxy::start().await.unwrap();
        let prepared = proxy.prepare_playback(json!({"url":url})).await.unwrap();
        assert_eq!(prepared["url"], url);
        assert_eq!(
            prepared["compatibilitySource"]["playbackDecoder"].as_str(),
            expected
        );
        server.abort();
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn opaque_discovery_pins_entity_and_preserves_optional_failure() {
    let bytes = include_bytes!("fixtures/alac/tone24.m4a").to_vec();
    let (url, origin, server) = origin(bytes, None, true).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy.prepare_playback(json!({"url":url})).await.unwrap();
    assert_eq!(prepared["url"], url);
    assert!(prepared.get("playbackDecoder").is_none());
    let requests = origin.requests.lock().unwrap();
    assert!(requests.iter().skip(2).any(|headers| {
        headers
            .get("if-match")
            .is_some_and(|value| value == "\"original\"")
    }));
    assert!(requests.iter().all(|headers| {
        headers
            .get("if-match")
            .is_none_or(|value| value != "\"replacement\"")
    }));
    drop(requests);
    server.abort();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn opaque_decoding_rejects_entity_change_after_discovery() {
    let bytes = include_bytes!("fixtures/alac/tone16.m4a").to_vec();
    let (url, origin, server) = origin(bytes, None, false).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy.prepare_playback(json!({"url":url})).await.unwrap();
    let prepared_requests = origin.requests.lock().unwrap().len();
    // A different strong ETag is returned after the compact layout is saved.
    *origin.initial_mode.lock().unwrap() = Some("changed-etag");
    let http = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let response = http
        .get(prepared["url"].as_str().unwrap())
        .send()
        .await
        .unwrap();
    assert!(response.bytes().await.is_err());
    assert!(origin.requests.lock().unwrap().len() > prepared_requests);
    assert!(
        origin.requests.lock().unwrap()[prepared_requests..]
            .iter()
            .all(|headers| headers["if-match"] == "\"original\"")
    );
    server.abort();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn opaque_discovery_does_not_wait_for_unused_body_tail() {
    exercise_unused_body_tail(false).await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn ios_av3a_discovery_does_not_wait_for_unrelated_alac_body_tail() {
    exercise_unused_body_tail(true).await;
}

async fn exercise_unused_body_tail(ios: bool) {
    let mut bytes = include_bytes!("fixtures/alac/tone16.m4a").to_vec();
    let split = bytes.len();
    bytes.extend_from_slice(&(512_u32 * 1024).to_be_bytes());
    bytes.extend_from_slice(b"free");
    bytes.resize(split + 512 * 1024, 0);
    let gate = Arc::new(Notify::new());
    let (url, origin, server) = origin(bytes, Some((split + 8, gate.clone())), false).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = tokio::time::timeout(std::time::Duration::from_secs(3), async {
        if ios {
            proxy.prepare_ios_playback(json!({"url":url})).await
        } else {
            proxy.prepare_playback(json!({"url":url})).await
        }
    })
    .await
    .unwrap()
    .unwrap();
    if ios {
        assert_eq!(
            prepared["compatibilitySource"]["playbackDecoder"],
            "rust-alac-pcm"
        );
    } else {
        assert_eq!(prepared["playbackDecoder"], "rust-alac-pcm");
    }
    assert_eq!(
        origin
            .requests
            .lock()
            .unwrap()
            .iter()
            .filter(|headers| headers["range"] == "bytes=0-262143")
            .count(),
        1
    );
    tokio::time::timeout(
        std::time::Duration::from_secs(3),
        origin.body_closed.notified(),
    )
    .await
    .unwrap();
    gate.notify_waiters();
    server.abort();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn aborting_opaque_preparation_closes_required_metadata_body() {
    let gate = Arc::new(Notify::new());
    let bytes = include_bytes!("fixtures/alac/tone16.m4a").to_vec();
    let (url, origin, server) = origin(bytes, Some((64, gate)), false).await;
    let proxy = Arc::new(MediaProxy::start().await.unwrap());
    let preparing = {
        let proxy = proxy.clone();
        tokio::spawn(async move { proxy.prepare_playback(json!({"url":url})).await })
    };
    tokio::time::timeout(
        std::time::Duration::from_secs(3),
        origin.body_started.notified(),
    )
    .await
    .unwrap();
    assert!(!preparing.is_finished());
    preparing.abort();
    assert!(preparing.await.unwrap_err().is_cancelled());
    tokio::time::timeout(
        std::time::Duration::from_secs(3),
        origin.body_closed.notified(),
    )
    .await
    .unwrap();
    assert_eq!(origin.requests.lock().unwrap().len(), 2);
    server.abort();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn admission_body_need_not_fill_window_before_preparation_completes() {
    let mut bytes = include_bytes!("fixtures/alac/tone16.m4a").to_vec();
    let split = bytes.len();
    bytes.extend_from_slice(&(512_u32 * 1024).to_be_bytes());
    bytes.extend_from_slice(b"free");
    bytes.resize(split + 512 * 1024, 0);
    let gate = Arc::new(Notify::new());
    let (url, origin, server) = origin(bytes, Some((split + 8, gate.clone())), false).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = tokio::time::timeout(
        std::time::Duration::from_secs(3),
        proxy.prepare_playback(json!({"url":url,"codec":"alac"})),
    )
    .await
    .unwrap()
    .unwrap();
    assert_eq!(prepared["playbackDecoder"], "rust-alac-pcm");
    let requests = origin.requests.lock().unwrap();
    eprintln!(
        "ALAC slow-body request ranges: {:?}",
        requests.iter().map(|h| &h["range"]).collect::<Vec<_>>()
    );
    // Container seeks may open more ranges. None should repeat the discarded
    // one-byte admission request, and the held first body must remain pending.
    assert!(
        requests
            .iter()
            .all(|headers| headers["range"] != "bytes=0-0")
    );
    assert_eq!(requests[0]["range"], "bytes=0-262143");
    drop(requests);
    gate.notify_waiters();
    server.abort();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn decoding_still_rejects_changed_entity_after_response_reuse() {
    let bytes = include_bytes!("fixtures/alac/tone16.m4a").to_vec();
    let (url, origin, server) = origin(bytes, None, true).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy
        .prepare_playback(json!({"url":url,"codec":"alac"}))
        .await
        .unwrap();
    let http = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let response = http
        .get(prepared["url"].as_str().unwrap())
        .send()
        .await
        .unwrap();
    assert!(response.bytes().await.is_err());
    assert!(
        origin
            .requests
            .lock()
            .unwrap()
            .iter()
            .skip(1)
            .any(|headers| headers
                .get("if-match")
                .is_some_and(|value| value == "\"original\""))
    );
    server.abort();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn invalid_initial_responses_are_rejected_before_reuse() {
    for mode in ["ignored-range", "wrong-range", "wrong-length", "encoded"] {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}/audio", listener.local_addr().unwrap());
        let app = Router::new().route(
            "/audio",
            get(move || async move {
                let mut response = Response::builder()
                    .status(if mode == "ignored-range" { 200 } else { 206 })
                    .header(
                        "content-length",
                        if mode == "wrong-length" { 17 } else { 16 },
                    )
                    .header(
                        "content-range",
                        if mode == "wrong-range" {
                            "bytes 1-16/17"
                        } else {
                            "bytes 0-15/16"
                        },
                    );
                if mode == "encoded" {
                    response = response.header("content-encoding", "gzip");
                }
                response
                    .body(Body::from(vec![
                        0_u8;
                        if mode == "wrong-length" { 17 } else { 16 }
                    ]))
                    .unwrap()
            }),
        );
        let server = tokio::spawn(async move {
            axum::serve(listener, app).await.unwrap();
        });
        let proxy = MediaProxy::start().await.unwrap();
        let result = proxy
            .prepare_playback(json!({"url":url,"codec":"alac"}))
            .await;
        assert!(result.is_err(), "{mode} was admitted");
        server.abort();
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn aborting_preparation_closes_a_stalled_initial_body() {
    let gate = Arc::new(Notify::new());
    let bytes = include_bytes!("fixtures/alac/tone16.m4a").to_vec();
    // Only a prefix arrives; the required MP4 metadata remains behind the gate.
    let (url, origin, server) = origin(bytes, Some((64, gate)), false).await;
    let proxy = Arc::new(MediaProxy::start().await.unwrap());
    let preparing = {
        let proxy = proxy.clone();
        tokio::spawn(async move {
            proxy
                .prepare_playback(json!({"url":url,"codec":"alac"}))
                .await
        })
    };
    tokio::time::timeout(
        std::time::Duration::from_secs(3),
        origin.body_started.notified(),
    )
    .await
    .unwrap();
    assert!(!preparing.is_finished());
    preparing.abort();
    assert!(preparing.await.unwrap_err().is_cancelled());
    tokio::time::timeout(
        std::time::Duration::from_secs(3),
        origin.body_closed.notified(),
    )
    .await
    .unwrap();
    assert_eq!(origin.requests.lock().unwrap().len(), 1);
    server.abort();
}
