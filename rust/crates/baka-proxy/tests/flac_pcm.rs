//! Deterministic, locally generated FLAC with verbatim >32KiB frames. No CDN,
//! licensed media, encoder executable or checked-in binary fixture is required.
use axum::{
    Router,
    body::Body,
    extract::State,
    http::{HeaderMap, StatusCode},
    response::Response,
    routing::get,
};
use baka_proxy::MediaProxy;
use serde_json::json;
use std::sync::{
    Arc,
    atomic::{AtomicUsize, Ordering},
};
use tokio::net::TcpListener;

fn crc8(bytes: &[u8]) -> u8 {
    bytes.iter().fold(0u8, |mut c, &b| {
        c ^= b;
        for _ in 0..8 {
            c = if c & 128 != 0 { (c << 1) ^ 7 } else { c << 1 };
        }
        c
    })
}
fn crc16(bytes: &[u8]) -> u16 {
    bytes.iter().fold(0u16, |mut c, &b| {
        c ^= u16::from(b) << 8;
        for _ in 0..8 {
            c = if c & 32768 != 0 {
                (c << 1) ^ 0x8005
            } else {
                c << 1
            };
        }
        c
    })
}
fn u24(out: &mut Vec<u8>, value: u32) {
    out.extend_from_slice(&value.to_be_bytes()[1..]);
}

fn fixture(block: usize, frames: usize, seektable: bool) -> (Vec<u8>, Vec<u8>) {
    fixture_depth(block, frames, seektable, 24, 2)
}

fn fixture_depth(
    block: usize,
    frames: usize,
    seektable: bool,
    bits: usize,
    channels: usize,
) -> (Vec<u8>, Vec<u8>) {
    let samples = block * frames;
    let mut audio = Vec::new();
    let mut pcm = Vec::new();
    let mut table = Vec::new();
    let mut maximum = 0;
    for n in 0..frames {
        table.extend_from_slice(&((n * block) as u64).to_be_bytes());
        table.extend_from_slice(&(audio.len() as u64).to_be_bytes());
        table.extend_from_slice(&(block as u16).to_be_bytes());
        let mut frame = vec![0xff, 0xf8, 0x70, ((channels - 1) << 4) as u8, n as u8];
        frame.extend_from_slice(&((block - 1) as u16).to_be_bytes());
        frame.push(crc8(&frame));
        let value = |i: usize, ch: usize| -> u32 {
            // Full signed 24-bit range including negative and low-bit detail.
            ((i as u32).wrapping_mul(76543) ^ (ch as u32 * 0x918273)) & ((1u64 << bits) - 1) as u32
        };
        for ch in 0..channels {
            frame.push(2); // verbatim subframe, no wasted bits
            for i in n * block..(n + 1) * block {
                frame.extend_from_slice(&value(i, ch).to_be_bytes()[4 - bits / 8..]);
            }
        }
        for i in n * block..(n + 1) * block {
            for ch in 0..channels {
                if bits == 8 {
                    pcm.push(value(i, ch) as u8 ^ 128);
                } else {
                    pcm.extend_from_slice(&value(i, ch).to_le_bytes()[..bits / 8]);
                }
            }
        }
        frame.extend_from_slice(&crc16(&frame).to_be_bytes());
        maximum = maximum.max(frame.len());
        audio.extend(frame);
    }
    let mut flac = b"fLaC".to_vec();
    flac.extend_from_slice(&[if seektable { 0 } else { 128 }, 0, 0, 34]);
    flac.extend_from_slice(&(block as u16).to_be_bytes());
    flac.extend_from_slice(&(block as u16).to_be_bytes());
    u24(&mut flac, maximum as u32);
    u24(&mut flac, maximum as u32);
    flac.extend_from_slice(
        &((192000u64 << 44)
            | (((channels - 1) as u64) << 41)
            | (((bits - 1) as u64) << 36)
            | samples as u64)
            .to_be_bytes(),
    );
    flac.extend_from_slice(&[0; 16]); // unspecified MD5
    if seektable {
        flac.push(0x83);
        u24(&mut flac, table.len() as u32);
        flac.extend(table);
    }
    flac.extend(audio);
    (flac, pcm)
}

#[derive(Clone)]
struct Origin {
    bytes: Arc<Vec<u8>>,
    sent: Arc<AtomicUsize>,
    ignore_range: bool,
    pause_after: Option<usize>,
    resume: Arc<tokio::sync::Semaphore>,
    requests: Arc<AtomicUsize>,
}
struct Server {
    url: String,
    origin: Origin,
    task: tokio::task::JoinHandle<()>,
}
impl Drop for Server {
    fn drop(&mut self) {
        self.task.abort();
    }
}
async fn serve(State(origin): State<Origin>, headers: HeaderMap) -> Response {
    if headers.get("x-fixture").and_then(|v| v.to_str().ok()) != Some("required") {
        return Response::builder().status(403).body(Body::empty()).unwrap();
    }
    let range = headers["range"]
        .to_str()
        .unwrap()
        .strip_prefix("bytes=")
        .unwrap();
    let (a, b) = range.split_once('-').unwrap();
    let a = a.parse::<usize>().unwrap();
    let b = b.parse::<usize>().unwrap().min(origin.bytes.len() - 1);
    let (a, b) = if origin.ignore_range {
        (0, origin.bytes.len() - 1)
    } else {
        (a, b)
    };
    origin.requests.fetch_add(1, Ordering::SeqCst);
    let mut response = Response::builder()
        .status(if origin.ignore_range { 200 } else { 206 })
        .header("content-type", "audio/mpeg") // mislabelled CDN
        .header("content-length", b - a + 1);
    if !origin.ignore_range {
        response = response.header(
            "content-range",
            format!("bytes {a}-{b}/{}", origin.bytes.len()),
        );
    }
    response
        .body(Body::from_stream(async_stream::stream! {
            let split = origin.pause_after.map_or(b + 1, |n| (a + n).min(b + 1));
            origin.sent.fetch_add(split - a, Ordering::SeqCst);
            yield Ok::<_, std::io::Error>(origin.bytes[a..split].to_vec());
            if split <= b {
                let permit = origin.resume.acquire().await.unwrap();
                permit.forget();
                origin.sent.fetch_add(b + 1 - split, Ordering::SeqCst);
                yield Ok(origin.bytes[split..=b].to_vec());
            }
        }))
        .unwrap()
}
async fn server(bytes: Vec<u8>, ignore_range: bool) -> Server {
    gated_server(bytes, ignore_range, None).await
}
async fn gated_server(bytes: Vec<u8>, ignore_range: bool, pause_after: Option<usize>) -> Server {
    let origin = Origin {
        bytes: Arc::new(bytes),
        sent: Arc::new(AtomicUsize::new(0)),
        ignore_range,
        pause_after,
        resume: Arc::new(tokio::sync::Semaphore::new(0)),
        requests: Arc::new(AtomicUsize::new(0)),
    };
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}/opaque", listener.local_addr().unwrap());
    let app = Router::new()
        .route("/opaque", get(serve))
        .with_state(origin.clone());
    let task = tokio::spawn(async move {
        axum::serve(listener, app).await.unwrap();
    });
    Server { url, origin, task }
}
fn source(server: &Server) -> serde_json::Value {
    json!({"url":server.url,"headers":{"x-fixture":"required"}})
}

#[tokio::test]
async fn ios_pro_forces_shared_flac_even_when_frames_fit_platform_buffers() {
    let (bytes, pcm) = fixture(1024, 4, true);
    let origin = server(bytes, false).await;
    let proxy = MediaProxy::start().await.unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    for quality in ["atmos_pro", "vivid"] {
        let mut raw = source(&origin);
        raw["quality"] = json!(quality);
        let prepared = proxy.prepare_ios_playback(raw).await.unwrap();
        assert_eq!(prepared["quality"], quality);
        assert_eq!(prepared["playbackDecoder"], "rust-flac-pcm");
        assert!(prepared.get("compatibilitySource").is_none());
        let wav = client
            .get(prepared["url"].as_str().unwrap())
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap();
        assert_eq!(&wav[44..], pcm);
        assert_eq!(
            proxy.prepare_ios_playback(prepared.clone()).await.unwrap(),
            prepared
        );
    }
    let mut raw = source(&origin);
    raw["quality"] = json!("atmos_plus");
    let prepared = proxy.prepare_ios_playback(raw.clone()).await.unwrap();
    assert_eq!(prepared["url"], raw["url"]);
    assert_eq!(prepared["audioInfo"]["decoder"], "platform");
}

#[tokio::test]
async fn extended_pcm_policy_keeps_software_flac_an_independent_preference() {
    let (bytes, pcm) = fixture(16384, 2, true);
    let origin = server(bytes, false).await;
    let proxy = MediaProxy::start().await.unwrap();
    let raw = source(&origin);
    let platform = proxy
        .prepare_playback_with_policy(raw.clone(), false)
        .await
        .unwrap();
    if !cfg!(target_os = "ios") {
        assert_eq!(platform["url"], raw["url"]);
        assert_eq!(platform["audioInfo"]["decoder"], "platform");
        assert_eq!(
            platform["compatibilitySource"]["playbackDecoder"],
            "rust-flac-pcm"
        );
        // Metadata sniffing does not initialize the software decoder or fetch PCM.
        assert_eq!(origin.origin.sent.load(Ordering::SeqCst), 42);
        let client = baka_plugin_host::http_client_builder()
            .no_proxy()
            .build()
            .unwrap();
        let wav = client
            .get(platform["compatibilitySource"]["url"].as_str().unwrap())
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap();
        assert_eq!(&wav[..4], b"RIFF");
        assert_eq!(&wav[44..], pcm.as_slice());
    }
    let software = proxy.prepare_playback_with_policy(raw, true).await.unwrap();
    assert_eq!(software["playbackDecoder"], "rust-flac-pcm");
}

#[tokio::test]
async fn pcm_starts_before_slow_origin_finishes_read_window() {
    let (flac, pcm) = fixture(16384, 8, true);
    // Enough complete frames to decode, but less than the 256 KiB HTTP window.
    // Hold the remaining body until the consumer has received actual PCM.
    let origin = gated_server(flac, false, Some(224 * 1024)).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy.prepare_apple_playback(source(&origin)).await.unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let mut response = client
        .get(prepared["url"].as_str().unwrap())
        .header("range", "bytes=44-") // Exclude the synthetic WAV header.
        .send()
        .await
        .unwrap();
    let started = std::time::Instant::now();
    let first = tokio::time::timeout(std::time::Duration::from_secs(2), response.chunk()).await;
    let sent_before_pcm = origin.origin.sent.load(Ordering::SeqCst);
    origin.origin.resume.add_permits(16); // Also release the server on assertion failure.
    let first = first
        .expect("decoder waited for the unread window tail")
        .unwrap()
        .unwrap();
    eprintln!(
        "first PCM: {} ms, origin sent {} bytes",
        started.elapsed().as_millis(),
        sent_before_pcm
    );
    assert!(sent_before_pcm < 256 * 1024);
    let mut actual = first.to_vec();
    actual.extend_from_slice(&response.bytes().await.unwrap());
    assert_eq!(actual, pcm);
    assert_eq!(
        origin.origin.requests.load(Ordering::SeqCst),
        5,
        "one header probe and four windows; short reads must reuse the response"
    );
}

#[tokio::test]
async fn pcm_is_exact_and_ranges_are_sample_accurate_with_and_without_seektable() {
    for seektable in [true, false] {
        let (flac, pcm) = fixture(16384, 8, seektable);
        let origin = server(flac, false).await;
        let proxy = MediaProxy::start().await.unwrap();
        let raw = source(&origin);
        assert_eq!(
            proxy.resolve(raw.clone()).await.unwrap(),
            raw,
            "download stays FLAC"
        );
        let prepared = proxy.prepare_playback(raw).await.unwrap();
        assert_eq!(prepared["playbackDecoder"], "rust-flac-pcm");
        assert_eq!(
            origin.origin.sent.load(Ordering::SeqCst),
            42,
            "prepare never decodes whole file"
        );
        let url = prepared["url"].as_str().unwrap();
        let client = baka_plugin_host::http_client_builder().build().unwrap();
        let head = client.head(url).send().await.unwrap();
        assert_eq!(head.status(), 200);
        assert_eq!(
            head.headers()["content-length"],
            (44 + pcm.len()).to_string()
        );
        assert_eq!(
            origin.origin.sent.load(Ordering::SeqCst),
            42,
            "HEAD is local"
        );
        let full = client.get(url).send().await.unwrap().bytes().await.unwrap();
        assert_eq!(&full[..4], b"RIFF");
        assert_eq!(&full[24..28], &192000u32.to_le_bytes());
        assert_eq!(&full[34..36], &24u16.to_le_bytes());
        assert_eq!(&full[44..], &pcm);
        for (start, end) in [
            (0, 20),
            (37, 121),
            (45, 1001),
            (300007, 303019),
            (full.len() - 13, full.len() - 1),
        ] {
            let r = client
                .get(url)
                .header("range", format!("bytes={start}-{end}"))
                .send()
                .await
                .unwrap();
            assert_eq!(r.status(), 206);
            assert_eq!(&r.bytes().await.unwrap()[..], &full[start..=end]);
        }
        let tail = client
            .get(url)
            .header("range", "bytes=-19")
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap();
        assert_eq!(&tail[..], &full[full.len() - 19..]);
        assert_eq!(
            client
                .get(url)
                .header("range", format!("bytes={}-", full.len()))
                .send()
                .await
                .unwrap()
                .status(),
            StatusCode::RANGE_NOT_SATISFIABLE
        );
    }
}

#[tokio::test]
async fn small_frames_and_non_flac_are_not_rewritten() {
    for bytes in [
        fixture(1024, 2, true).0,
        fixture_depth(256, 3, true, 16, 6).0,
        fixture_depth(256, 3, true, 24, 8).0,
        vec![b'x'; 100],
    ] {
        let origin = server(bytes, false).await;
        let proxy = MediaProxy::start().await.unwrap();
        let raw = source(&origin);
        let prepared = proxy.prepare_playback(raw.clone()).await.unwrap();
        assert_eq!(prepared["url"], raw["url"]);
        assert_eq!(prepared["headers"], raw["headers"]);
        assert!(prepared.get("playbackDecoder").is_none());
    }
}

#[tokio::test]
async fn far_seek_uses_ranges_instead_of_decoding_from_start() {
    let (bytes, pcm) = fixture(16384, 80, true);
    let origin = server(bytes, false).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy.prepare_playback(source(&origin)).await.unwrap();
    let start = pcm.len() - 1027;
    let data = baka_plugin_host::http_client_builder()
        .build()
        .unwrap()
        .get(prepared["url"].as_str().unwrap())
        .header("range", format!("bytes={}-", 44 + start))
        .send()
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();
    assert_eq!(&data[..], &pcm[start..]);
    assert!(
        origin.origin.sent.load(Ordering::SeqCst) < 1024 * 1024,
        "seek should read only metadata and nearby frames"
    );
}

#[tokio::test]
async fn truncated_frames_fail_instead_of_emitting_short_successful_pcm() {
    let (mut bytes, _) = fixture(16384, 3, true);
    bytes.truncate(bytes.len() - 50000);
    let origin = server(bytes, false).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy.prepare_playback(source(&origin)).await.unwrap();
    let response = baka_plugin_host::http_client_builder()
        .no_proxy()
        .timeout(std::time::Duration::from_secs(3))
        .build()
        .unwrap()
        .get(prepared["url"].as_str().unwrap())
        .send()
        .await;
    // A fast decoder failure can abort before headers reach the consumer.
    let error = match response {
        Ok(response) => response.bytes().await.unwrap_err(),
        Err(error) => error,
    };
    assert!(
        !error.is_timeout(),
        "truncation must abort without client timeout: {error:?}"
    );
}

#[tokio::test]
async fn integer_pcm_depths_and_unknown_frame_size_preserve_samples() {
    for (bits, channels) in [(8, 1), (16, 2), (24, 1), (32, 2)] {
        let (mut bytes, pcm) = fixture_depth(1024, 3, true, bits, channels);
        bytes[15..18].fill(0); // unknown frame maximum requires software decoding
        let origin = server(bytes, false).await;
        let proxy = MediaProxy::start().await.unwrap();
        let prepared = proxy.prepare_playback(source(&origin)).await.unwrap();
        let data = baka_plugin_host::http_client_builder()
            .build()
            .unwrap()
            .get(prepared["url"].as_str().unwrap())
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap();
        assert_eq!(&data[44..], &pcm, "{bits}-bit {channels}-channel");
    }
}

#[tokio::test]
async fn dropped_stream_releases_workers_and_stops_origin_reads() {
    let (bytes, _) = fixture(16384, 80, true);
    let origin = server(bytes, false).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy.prepare_playback(source(&origin)).await.unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let url = prepared["url"].as_str().unwrap();
    for _ in 0..6 {
        let mut response = client
            .get(url)
            .header("connection", "close")
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 200);
        assert!(response.chunk().await.unwrap().is_some());
        drop(response);
        // Observe cancellation after the TCP close has reached the Windows server.
        tokio::time::sleep(std::time::Duration::from_millis(500)).await;
        let before = origin.origin.sent.load(Ordering::SeqCst);
        tokio::time::sleep(std::time::Duration::from_millis(500)).await;
        assert_eq!(
            origin.origin.sent.load(Ordering::SeqCst),
            before,
            "cancelled worker kept fetching"
        );
    }
}

#[tokio::test]
async fn ignored_ranges_fail_far_seek_without_downloading_origin_prefix() {
    let (bytes, pcm) = fixture(16384, 8, true);
    let origin = server(bytes, true).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy.prepare_playback(source(&origin)).await.unwrap();
    let result = baka_plugin_host::http_client_builder()
        .build()
        .unwrap()
        .get(prepared["url"].as_str().unwrap())
        .header("range", format!("bytes={}-", pcm.len() - 100))
        .send()
        .await;
    assert!(match result {
        Ok(response) => response.bytes().await.is_err(),
        Err(_) => true,
    });
}

#[tokio::test]
async fn multichannel_pcm_preserves_channels_depth_and_byte_ranges() {
    for channels in 3..=8 {
        for bits in [8, 16, 24, 32] {
            for (block, seektable) in [(256, true), (4096, true), (4096, false)] {
                let (mut flac, pcm) = fixture_depth(block, 4, seektable, bits, channels);
                flac[15..18].fill(0); // unknown maximum exercises PCM for every layout
                let origin = server(flac, false).await;
                let proxy = MediaProxy::start().await.unwrap();
                let raw = source(&origin);
                assert_eq!(proxy.resolve(raw.clone()).await.unwrap(), raw);
                let prepared = proxy.prepare_playback(raw).await.unwrap();
                assert_eq!(prepared["playbackDecoder"], "rust-flac-pcm");
                let client = baka_plugin_host::http_client_builder().build().unwrap();
                let url = prepared["url"].as_str().unwrap();
                let head = client.head(url).send().await.unwrap();
                assert_eq!(
                    head.headers()["content-length"],
                    (68 + pcm.len()).to_string()
                );
                assert_eq!(origin.origin.sent.load(Ordering::SeqCst), 42);
                let full = client.get(url).send().await.unwrap().bytes().await.unwrap();
                assert_eq!(&full[4..8], &((full.len() - 8) as u32).to_le_bytes());
                assert_eq!(&full[20..22], &0xfffeu16.to_le_bytes());
                assert_eq!(&full[22..24], &(channels as u16).to_le_bytes());
                assert_eq!(&full[38..40], &(bits as u16).to_le_bytes());
                let masks = [0x7u32, 0x33, 0x37, 0x3f, 0x70f, 0x63f];
                assert_eq!(&full[40..44], &masks[channels - 3].to_le_bytes());
                assert_eq!(&full[60..64], b"data");
                assert_eq!(&full[68..], &pcm, "{channels}ch {bits}bit block={block}");
                for (start, end) in [
                    (0, 67),
                    (43, 79),
                    (67, 68),
                    (69, 199),
                    (full.len() - 103, full.len() - 1),
                ] {
                    let part = client
                        .get(url)
                        .header("range", format!("bytes={start}-{end}"))
                        .send()
                        .await
                        .unwrap();
                    assert_eq!(part.status(), 206);
                    assert_eq!(&part.bytes().await.unwrap()[..], &full[start..=end]);
                }
            }
        }
    }
}

// Optional private sample validation; media and PCM output remain outside Git.
#[tokio::test]
#[ignore = "requires BAKA_FLAC_SAMPLE and BAKA_PCM_OUTPUT"]
async fn supplied_multichannel_sample() {
    let bytes = std::fs::read(std::env::var("BAKA_FLAC_SAMPLE").unwrap()).unwrap();
    let origin = server(bytes, false).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy.prepare_playback(source(&origin)).await.unwrap();
    let full = baka_plugin_host::http_client_builder()
        .build()
        .unwrap()
        .get(prepared["url"].as_str().unwrap())
        .send()
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();
    assert_eq!(&full[20..22], &0xfffeu16.to_le_bytes());
    std::fs::write(std::env::var("BAKA_PCM_OUTPUT").unwrap(), &full).unwrap();
}

#[tokio::test]
async fn workspace_revocation_cancels_pcm_and_rejects_its_old_range_url() {
    use baka_core::workspace::NetworkCapability;
    use baka_plugin_host::workspace_transport::WorkspaceTransport;
    let gate = WorkspaceTransport::default();
    let command = |command| {
        gate.command(json!({"version":1,"command":command}))
            .unwrap()
    };
    command(json!({"op":"restore","preferences":null}));
    let transition = |transition| {
        let revision = command(json!({"op":"snapshot"}))["revision"].clone();
        command(json!({"op":"commit","revision":revision,"transition":transition}));
    };
    transition(json!({"type":"unlock","confirmed":true}));
    transition(json!({"type":"switch","mode":"online"}));
    let (bytes, _) = fixture(16384, 80, true);
    let origin = server(bytes, false).await;
    let proxy = MediaProxy::start().await.unwrap();
    let prepared = proxy.prepare_playback(source(&origin)).await.unwrap();
    let admission = gate.admit(NetworkCapability::Stream).unwrap();
    proxy
        .bind_playback_policy(&prepared, &admission.guard())
        .unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let url = prepared["url"].as_str().unwrap();
    let mut response = client.get(url).send().await.unwrap();
    assert!(response.chunk().await.unwrap().is_some());
    transition(json!({"type":"switch","mode":"local"}));
    // A few previously buffered chunks may still be in the HTTP client's own
    // buffers. No new native PCM output or origin window may be produced.
    let ended = tokio::time::timeout(std::time::Duration::from_secs(3), async {
        while let Ok(Some(_)) = response.chunk().await {}
    })
    .await;
    assert!(ended.is_ok());
    tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    let before = origin.origin.sent.load(Ordering::SeqCst);
    tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    assert_eq!(origin.origin.sent.load(Ordering::SeqCst), before);
    transition(json!({"type":"switch","mode":"online"}));
    assert_eq!(
        client
            .get(url)
            .header("range", "bytes=100-199")
            .send()
            .await
            .unwrap()
            .status(),
        403
    );
    assert_eq!(origin.origin.sent.load(Ordering::SeqCst), before);
}
