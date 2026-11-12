use baka_proxy::MediaProxy;
use serde_json::json;
use std::path::PathBuf;

#[path = "../../baka-dtsx-stream/src/fixture.rs"]
mod fixture;

struct Original(PathBuf);
impl Original {
    fn new(data: &[u8]) -> Self {
        let mut id = [0; 16];
        getrandom::fill(&mut id).unwrap();
        let path = std::env::temp_dir().join(format!("baka-dtsx-{}.mp4", hex::encode(id)));
        std::fs::write(&path, data).unwrap();
        Self(path)
    }
    fn url(&self) -> String {
        reqwest::Url::from_file_path(&self.0).unwrap().to_string()
    }
}
impl Drop for Original {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.0);
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn original_mp4_ranges_seek_edits_and_source_isolation() {
    let original = Original::new(&fixture::mp4(640, Some((1537, 600 * 1024 + 333))).0);
    let proxy = MediaProxy::start().await.unwrap();
    let source = proxy
        .prepare_dtsx_playback(json!({"url":original.url()}))
        .await
        .unwrap();
    assert_eq!(source["playbackDecoder"], "baka-dtsx-rust");
    assert_eq!(source["audioInfo"]["spatialOutput"], "stereo-downmix");
    assert_eq!(source["audioInfo"]["pcmChannels"], 2);
    let url = source["url"].as_str().unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let head = client.head(url).send().await.unwrap();
    assert!(head.status().is_success());
    let total: u64 = head.headers()["content-length"]
        .to_str()
        .unwrap()
        .parse()
        .unwrap();
    assert_eq!(total, 44 + (600 * 1024 + 333) * 8);
    let header = client
        .get(url)
        .header("range", "bytes=0-43")
        .send()
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();
    assert_eq!(&header[..4], b"RIFF");
    assert_eq!(&header[8..16], b"WAVEfmt ");
    assert_eq!(u16::from_le_bytes(header[20..22].try_into().unwrap()), 3);
    // Tail triggers cold reconstruction. Then return to the start, middle and
    // unaligned byte offsets. Each response has independent decoder history.
    for (start, end) in [
        (total - 137, total - 1),
        (44, 8191),
        (44 + 300 * 8192 + 3, 44 + 300 * 8192 + 111),
        (39, 51),
    ] {
        let response = client
            .get(url)
            .header("range", format!("bytes={start}-{end}"))
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 206, "range {start}-{end}, total {total}");
        assert_eq!(response.content_length(), Some(end - start + 1));
        let bytes = response.bytes().await.unwrap();
        assert_eq!(bytes.len() as u64, end - start + 1);
        for (i, byte) in bytes.iter().enumerate() {
            let position = start + i as u64;
            assert_eq!(
                *byte,
                if position < 44 {
                    header[position as usize]
                } else {
                    0
                }
            );
        }
    }
    assert_eq!(
        client
            .get(url)
            .header("range", format!("bytes={total}-"))
            .send()
            .await
            .unwrap()
            .status(),
        416
    );
    // No managed copy: changing the original invalidates later audio reads.
    std::fs::write(&original.0, b"replaced").unwrap();
    let response = client
        .get(url)
        .header("range", "bytes=44-100")
        .send()
        .await
        .unwrap();
    assert!(response.bytes().await.is_err());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn unsupported_input_is_rejected_before_publishing_pcm() {
    let original = Original::new(b"not a DTS MP4");
    let proxy = MediaProxy::start().await.unwrap();
    assert!(
        proxy
            .prepare_dtsx_playback(json!({"url":original.url()}))
            .await
            .is_err()
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn remote_ranges_pin_entity_and_reject_changed_or_weak_etags() {
    use axum::{
        Router,
        http::{HeaderMap, StatusCode},
        response::IntoResponse,
        routing::get,
    };
    use std::sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
    };
    let data = Arc::new(fixture::mp4(32, None).0);
    let mode = Arc::new(AtomicUsize::new(0));
    let state = mode.clone();
    let router = Router::new().route(
        "/source",
        get(move |headers: HeaderMap| {
            let data = data.clone();
            let mode = state.load(Ordering::SeqCst);
            async move {
                let etag = match mode {
                    0 => "\"original\"",
                    1 => "\"changed\"",
                    _ => "W/\"weak\"",
                };
                if headers.get("if-match").is_some_and(|v| v != etag) {
                    return StatusCode::PRECONDITION_FAILED.into_response();
                }
                let range = headers["range"]
                    .to_str()
                    .unwrap()
                    .strip_prefix("bytes=")
                    .unwrap();
                let (a, b) = range.split_once('-').unwrap();
                let a: usize = a.parse().unwrap();
                let b: usize = b.parse::<usize>().unwrap().min(data.len() - 1);
                (
                    StatusCode::PARTIAL_CONTENT,
                    [
                        ("etag", etag.to_owned()),
                        ("content-range", format!("bytes {a}-{b}/{}", data.len())),
                    ],
                    data[a..=b].to_vec(),
                )
                    .into_response()
            }
        }),
    );
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}/source", listener.local_addr().unwrap());
    let task = tokio::spawn(async move {
        axum::serve(listener, router).await.unwrap();
    });
    let proxy = MediaProxy::start().await.unwrap();
    let source = proxy
        .prepare_dtsx_playback(json!({"url":url}))
        .await
        .unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let pcm_url = source["url"].as_str().unwrap();
    let audio = client
        .get(pcm_url)
        .header("range", "bytes=44-8191")
        .send()
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();
    assert!(audio.iter().all(|v| *v == 0));
    mode.store(1, Ordering::SeqCst);
    let response = client
        .get(pcm_url)
        .header("range", "bytes=44-100")
        .send()
        .await
        .unwrap();
    assert!(response.bytes().await.is_err());
    mode.store(2, Ordering::SeqCst);
    assert!(
        proxy
            .prepare_dtsx_playback(json!({"url":url}))
            .await
            .is_err()
    );
    task.abort();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
#[ignore = "requires local DTS_MP4 and DTS_PCM frozen test inputs"]
async fn real_source_ranges_match_frozen_pcm() {
    let path = std::env::var("DTS_MP4").expect("DTS_MP4");
    let pcm = std::fs::read(std::env::var("DTS_PCM").expect("DTS_PCM")).unwrap();
    let proxy = MediaProxy::start().await.unwrap();
    let source = proxy
        .prepare_dtsx_playback(json!({"url":reqwest::Url::from_file_path(path).unwrap().as_str()}))
        .await
        .unwrap();
    let url = source["url"].as_str().unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let head = client.head(url).send().await.unwrap();
    assert_eq!(
        head.headers()["content-length"]
            .to_str()
            .unwrap()
            .parse::<u64>()
            .unwrap(),
        44 + pcm.len() as u64
    );
    for offset in [0, pcm.len() - 1097, pcm.len() / 2 + 3, 0] {
        let count = 1097.min(pcm.len() - offset);
        let response = client
            .get(url)
            .header(
                "range",
                format!("bytes={}-{}", 44 + offset, 44 + offset + count - 1),
            )
            .send()
            .await
            .unwrap();
        let output = response.bytes().await.unwrap();
        assert_eq!(&output[..], &pcm[offset..offset + count]);
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn encrypted_qmc_mp4_decodes_through_owned_session_without_etag() {
    use axum::{
        Router,
        http::{HeaderMap, StatusCode},
        routing::get,
    };
    use baka_crypto::{Qmc2Decoder, decrypt_ekey};
    let vectors: serde_json::Value =
        serde_json::from_str(include_str!("../../baka-crypto/tests/vectors.json")).unwrap();
    let row = vectors["qmc2"]
        .as_array()
        .unwrap()
        .iter()
        .find(|v| v["key"] == "mapl-medium")
        .unwrap();
    let key = decrypt_ekey(row["ekey"].as_str().unwrap()).unwrap();
    let mut encrypted = fixture::mp4(64, None).0;
    Qmc2Decoder::new(&key).decrypt(0, &mut encrypted);
    let router = Router::new().route(
        "/audio.mmp4",
        get(move |headers: HeaderMap| {
            let data = encrypted.clone();
            async move {
                let range = headers["range"]
                    .to_str()
                    .unwrap()
                    .strip_prefix("bytes=")
                    .unwrap();
                let (a, b) = range.split_once('-').unwrap();
                let a: usize = a.parse().unwrap();
                let b = b.parse::<usize>().unwrap().min(data.len() - 1);
                (
                    StatusCode::PARTIAL_CONTENT,
                    [("content-range", format!("bytes {a}-{b}/{}", data.len()))],
                    data[a..=b].to_vec(),
                )
            }
        }),
    );
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let origin = format!("http://{}/audio.mmp4", listener.local_addr().unwrap());
    let task = tokio::spawn(async move {
        axum::serve(listener, router).await.unwrap();
    });
    let proxy = MediaProxy::start().await.unwrap();
    assert_eq!(
        proxy
            .prepare_dtsx_playback(json!({"url":origin}))
            .await
            .unwrap_err(),
        "DTS source requires a strong ETag"
    );
    let decrypted = proxy
        .resolve(json!({"url":origin, "ekey":row["ekey"], "quality":"dts"}))
        .await
        .unwrap();
    let decrypted_url = decrypted["url"].as_str().unwrap().to_owned();
    let source = proxy.prepare_dtsx_playback(decrypted).await.unwrap();
    assert_eq!(source["playbackDecoder"], "baka-dtsx-rust");
    let gate = baka_plugin_host::workspace_transport::WorkspaceTransport::default();
    let command = |c| gate.command(json!({"version":1,"command":c})).unwrap();
    command(json!({"op":"restore","preferences":null}));
    let revision = command(json!({"op":"snapshot"}))["revision"].clone();
    command(
        json!({"op":"commit","revision":revision,"transition":{"type":"unlock","confirmed":true}}),
    );
    let revision = command(json!({"op":"snapshot"}))["revision"].clone();
    command(
        json!({"op":"commit","revision":revision,"transition":{"type":"switch","mode":"online"}}),
    );
    let guard = gate
        .admit(baka_core::workspace::NetworkCapability::Stream)
        .unwrap()
        .guard();
    proxy.bind_playback_policy(&source, &guard).unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    for (a, b) in [
        (44, 8191),
        (44 + 32 * 8192 + 3, 44 + 32 * 8192 + 111),
        (39, 51),
    ] {
        let response = client
            .get(source["url"].as_str().unwrap())
            .header("range", format!("bytes={a}-{b}"))
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 206);
        let bytes = response.bytes().await.unwrap();
        assert_eq!(bytes.len(), (b - a + 1) as usize);
        assert!(
            bytes
                .iter()
                .skip((44u64.saturating_sub(a)) as usize)
                .all(|v| *v == 0)
        );
    }
    let revision = command(json!({"op":"snapshot"}))["revision"].clone();
    command(
        json!({"op":"commit","revision":revision,"transition":{"type":"switch","mode":"local"}}),
    );
    for url in [source["url"].as_str().unwrap(), decrypted_url.as_str()] {
        assert_eq!(client.get(url).send().await.unwrap().status(), 403);
    }
    task.abort();
}
