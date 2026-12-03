use baka_dtsx_stream::{Cancellation, Mp4Stream, OutputLayout, Pull, StreamOptions};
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

fn reference_pcm(data: &[u8], output_layout: OutputLayout) -> Vec<u8> {
    let mut stream = Mp4Stream::open(
        std::io::Cursor::new(data),
        StreamOptions {
            output_layout,
            ..StreamOptions::default()
        },
        Cancellation::new(),
    )
    .unwrap();
    let mut buffer = vec![0.; 1024 * output_layout.channels()];
    let mut pcm = Vec::new();
    loop {
        match stream.poll_into(&mut buffer).unwrap() {
            Pull::End => return pcm,
            Pull::Progress => {}
            Pull::Samples { frames, .. } => pcm.extend(
                buffer[..frames * output_layout.channels()]
                    .iter()
                    .flat_map(|v| v.to_le_bytes()),
            ),
        }
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn owned_original_dts_uses_retained_identity_without_external_etag() {
    // The shared synthetic builder starts with mdat. Add the ordinary MP4
    // identification box so this also exercises source-independent discovery.
    let mut data = fixture::mp4(4, None).0;
    let offset = data.windows(4).rposition(|v| v == b"stco").unwrap() + 12;
    assert_eq!(&data[offset..offset + 4], &8u32.to_be_bytes());
    data[offset..offset + 4].copy_from_slice(&24u32.to_be_bytes());
    let mut identified = b"\0\0\0\x10ftypisom\0\0\0\0".to_vec();
    identified.extend(data);
    let data = identified;
    let original = Original::new(&data);
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy
        .prepare_local_playback(
            json!({"url":original.url()}),
            std::fs::File::open(&original.0).unwrap(),
            false,
        )
        .await
        .unwrap();
    assert_eq!(prepared["playbackDecoder"], "baka-dtsx-rust");
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let url = prepared["url"].as_str().unwrap();
    let response = client.get(url).send().await.unwrap();
    assert!(response.status().is_success());
    let actual = response.bytes().await.unwrap();
    assert_eq!(&actual[..4], b"RIFF");
    assert_eq!(
        &actual[68..],
        reference_pcm(&data, OutputLayout::Surround51)
    );
    proxy.release_playback(prepared["_playbackLease"].as_str().unwrap());
    assert!(
        client
            .get(url)
            .send()
            .await
            .unwrap()
            .status()
            .is_client_error()
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn original_mp4_ranges_seek_edits_and_source_isolation() {
    for heights in [false, true] {
        check_native_ranges(heights).await;
    }
}

async fn check_native_ranges(heights: bool) {
    let data = fixture::mp4_layout(640, Some((1537, 600 * 1024 + 333)), 1, heights).0;
    let pcm = reference_pcm(
        &data,
        if heights {
            OutputLayout::Surround514
        } else {
            OutputLayout::Surround51
        },
    );
    let original = Original::new(&data);
    let channels = if heights { 10 } else { 6 };
    let align = channels * 4;
    let proxy = MediaProxy::start().await.unwrap();
    let source = proxy
        .prepare_dtsx_playback(json!({"url":original.url()}))
        .await
        .unwrap();
    assert_eq!(source["playbackDecoder"], "baka-dtsx-rust");
    assert_eq!(source["audioInfo"]["spatialOutput"], "native-multichannel");
    assert_eq!(source["audioInfo"]["pcmChannels"], channels);
    assert_eq!(source["audioInfo"]["sourceChannels"], channels);
    assert_eq!(
        source["audioInfo"]["pcmLayout"],
        if heights { "5.1.4" } else { "5.1" }
    );
    assert_eq!(source["audioInfo"]["outputVerified"], false);
    assert!(source.get("compatibilitySource").is_none());
    let speakers = if heights {
        vec!["L", "R", "C", "LFE1", "Ls", "Rs", "Lh", "Rh", "Lhr", "Rhr"]
    } else {
        vec!["L", "R", "C", "LFE1", "Ls", "Rs"]
    };
    assert_eq!(source["audioInfo"]["pcmSpeakers"], json!(speakers));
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
    assert_eq!(total, 68 + (600 * 1024 + 333) * align);
    let header = client
        .get(url)
        .header("range", "bytes=0-67")
        .send()
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();
    assert_eq!(&header[..4], b"RIFF");
    assert_eq!(&header[8..16], b"WAVEfmt ");
    assert_eq!(
        u16::from_le_bytes(header[20..22].try_into().unwrap()),
        0xfffe
    );
    assert_eq!(
        u16::from_le_bytes(header[22..24].try_into().unwrap()) as u64,
        channels
    );
    assert_eq!(
        u32::from_le_bytes(header[28..32].try_into().unwrap()) as u64,
        48000 * align
    );
    assert_eq!(
        u16::from_le_bytes(header[32..34].try_into().unwrap()) as u64,
        align
    );
    assert_eq!(
        u32::from_le_bytes(header[40..44].try_into().unwrap()),
        if heights { 0x2d60f } else { 0x60f }
    );
    assert_eq!(
        &header[44..60],
        &[
            3, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71
        ]
    );
    assert_eq!(&header[60..64], b"data");
    assert_eq!(
        u32::from_le_bytes(header[64..68].try_into().unwrap()) as u64,
        total - 68
    );
    // Tail triggers cold reconstruction. Then return to the start, middle and
    // unaligned byte offsets. Each response has independent decoder history.
    for (start, end) in [
        (5, 17),
        (total - 137, total - 1),
        (68, 8191),
        (68 + 1024 * align - 3, 68 + 1024 * align + 5),
        (68 + 300 * 1024 * align + 3, 68 + 300 * 1024 * align + 111),
        (63, 79),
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
                if position < 68 {
                    header[position as usize]
                } else {
                    pcm[position as usize - 68]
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
    let response = client.get(url).header("range", "bytes=68-100").send().await;
    // A worker may fail before HTTP headers reach the client, or while the
    // body is streaming. Either way a replaced source must publish no PCM.
    if let Ok(response) = response {
        assert!(response.bytes().await.is_err());
    }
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
    let mut data = fixture::mp4(3, None).0;
    let config = data.windows(4).position(|v| v == b"udts").unwrap();
    // Six channels alone do not establish a supported native speaker layout.
    data[config + 6..config + 10].copy_from_slice(&0x5fu32.to_be_bytes());
    let unsupported = Original::new(&data);
    assert_eq!(
        proxy
            .prepare_dtsx_playback(json!({"url":unsupported.url()}))
            .await
            .unwrap_err(),
        "Unsupported DTS native channel layout"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn remote_ranges_pin_entity_and_reject_changed_weak_or_unavailable_origins() {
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
    let pcm = reference_pcm(&data, OutputLayout::Surround51);
    let mode = Arc::new(AtomicUsize::new(0));
    let state = mode.clone();
    let router = Router::new().route(
        "/source",
        get(move |headers: HeaderMap| {
            let data = data.clone();
            let mode = state.load(Ordering::SeqCst);
            async move {
                let unavailable = match mode {
                    3 => Some(StatusCode::UNAUTHORIZED),
                    4 => Some(StatusCode::FORBIDDEN),
                    5 => Some(StatusCode::SERVICE_UNAVAILABLE),
                    _ => None,
                };
                if let Some(status) = unavailable {
                    return status.into_response();
                }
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
        .header("range", "bytes=68-8191")
        .send()
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();
    assert_eq!(&audio[..], &pcm[..8192 - 68]);
    mode.store(1, Ordering::SeqCst);
    let response = client
        .get(pcm_url)
        .header("range", "bytes=68-100")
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
    // Provider expiry/denial and offline service failure must reject both
    // fresh preparation and reads through an already published PCM session.
    for unavailable in [3, 4, 5] {
        mode.store(unavailable, Ordering::SeqCst);
        assert!(
            tokio::time::timeout(
                std::time::Duration::from_secs(5),
                proxy.prepare_dtsx_playback(json!({"url":url}))
            )
            .await
            .expect("unavailable origin must fail promptly")
            .is_err()
        );
        let failed = tokio::time::timeout(std::time::Duration::from_secs(5), async {
            let response = client
                .get(pcm_url)
                .header("range", "bytes=68-100")
                .send()
                .await
                .unwrap();
            !response.status().is_success() || response.bytes().await.is_err()
        })
        .await
        .expect("unavailable PCM read must not hang");
        assert!(failed, "unavailable origin must not emit successful PCM");
    }
    // Recovery requires preparing a usable source again. The resulting PCM
    // still has to match the original decoder output, not an empty success.
    mode.store(0, Ordering::SeqCst);
    let recovered = proxy
        .prepare_dtsx_playback(json!({"url":url}))
        .await
        .unwrap();
    let audio = client
        .get(recovered["url"].as_str().unwrap())
        .header("range", "bytes=68-8191")
        .send()
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();
    assert_eq!(&audio[..], &pcm[..8192 - 68]);
    task.abort();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn first_pcm_does_not_require_the_complete_remote_source() {
    use axum::{
        Router,
        http::{HeaderMap, StatusCode},
        routing::get,
    };
    use std::sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
    };
    let mut data = fixture::mp4(256, None).0;
    // A large legal trailing atom must be skipped, not downloaded before PCM.
    data.extend_from_slice(&(2 * 1024 * 1024u32).to_be_bytes());
    data.extend_from_slice(b"free");
    data.resize(data.len() + 2 * 1024 * 1024 - 8, 0);
    let data = Arc::new(data);
    let total = data.len();
    let sent = Arc::new(AtomicUsize::new(0));
    let bytes = sent.clone();
    let router = Router::new().route(
        "/source",
        get(move |headers: HeaderMap| {
            let data = data.clone();
            let bytes = bytes.clone();
            async move {
                let (a, b) = headers["range"]
                    .to_str()
                    .unwrap()
                    .strip_prefix("bytes=")
                    .unwrap()
                    .split_once('-')
                    .unwrap();
                let a: usize = a.parse().unwrap();
                let b = b.parse::<usize>().unwrap().min(data.len() - 1);
                bytes.fetch_add(b - a + 1, Ordering::SeqCst);
                (
                    StatusCode::PARTIAL_CONTENT,
                    [
                        ("etag", "\"original\"".to_owned()),
                        ("content-range", format!("bytes {a}-{b}/{}", data.len())),
                    ],
                    data[a..=b].to_vec(),
                )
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
    let audio = client
        .get(source["url"].as_str().unwrap())
        .header("range", "bytes=68-8191")
        .send()
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();
    assert_eq!(audio.len(), 8192 - 68);
    assert!(audio.iter().all(|b| *b == 0));
    assert!(
        sent.load(Ordering::SeqCst) < total / 2,
        "first PCM must precede full source download"
    );
    task.abort();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
#[ignore = "requires local DTS_MP4 and DTS_PCM native multichannel frozen test inputs"]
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
        68 + pcm.len() as u64
    );
    for offset in [0, pcm.len() - 1097, pcm.len() / 2 + 3, 0] {
        let count = 1097.min(pcm.len() - offset);
        let response = client
            .get(url)
            .header(
                "range",
                format!("bytes={}-{}", 68 + offset, 68 + offset + count - 1),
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
    let pcm = reference_pcm(&encrypted, OutputLayout::Surround51);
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
        (68, 8191),
        (68 + 32 * 24576 + 3, 68 + 32 * 24576 + 111),
        (63, 79),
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
        let skip = 68u64.saturating_sub(a) as usize;
        let offset = a.saturating_sub(68) as usize;
        assert_eq!(&bytes[skip..], &pcm[offset..offset + bytes.len() - skip]);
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
