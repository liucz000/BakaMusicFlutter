use axum::{Router, body::Body, extract::State, http::HeaderMap, response::Response, routing::get};
use baka_proxy::MediaProxy;
use serde_json::json;
use std::sync::{
    Arc,
    atomic::{AtomicUsize, Ordering},
};
use tokio::net::TcpListener;

#[derive(Clone)]
struct Origin {
    bytes: Arc<Vec<u8>>,
    sent: Arc<AtomicUsize>,
    ignore_range: bool,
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
    origin.sent.fetch_add(b - a + 1, Ordering::SeqCst);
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
        .body(Body::from(origin.bytes[a..=b].to_vec()))
        .unwrap()
}
async fn server(bytes: Vec<u8>, ignore_range: bool) -> Server {
    let origin = Origin {
        bytes: Arc::new(bytes),
        sent: Arc::new(AtomicUsize::new(0)),
        ignore_range,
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

const FIXTURE: &[u8] = include_bytes!("fixtures/vorbis12.ogg");
const FIXTURE16: &[u8] = include_bytes!("fixtures/vorbis16.ogg");
const MAP: [&str; 12] = [
    "FL", "FR", "FC", "LFE", "BL", "BR", "SL", "SR", "TFL", "TFR", "TBL", "TBR",
];

#[tokio::test]
async fn apple_stereo_vorbis_uses_pcm_without_changing_rate_or_channel_count() {
    let origin = server(include_bytes!("fixtures/vorbis2.ogg").to_vec(), false).await;
    let proxy = MediaProxy::start().await.unwrap();
    let raw = source(&origin);
    let ordinary = proxy.prepare_playback(raw.clone()).await.unwrap();
    if !cfg!(target_os = "ios") {
        assert_eq!(ordinary["url"], raw["url"]);
    }
    let prepared = proxy.prepare_apple_playback(raw).await.unwrap();
    assert_eq!(prepared["playbackDecoder"], "rust-vorbis-pcm");
    assert_eq!(prepared["audioInfo"]["sourceChannels"], 2);
    assert_eq!(prepared["audioInfo"]["pcmChannels"], 2);
    assert_eq!(prepared["audioInfo"]["sampleRate"], 8000);
    assert_eq!(prepared["audioInfo"]["layoutEvidence"], "codec-default");
    assert!(prepared.get("compatibilitySource").is_none());
    assert_eq!(prepared["headers"], json!({}));
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let url = prepared["url"].as_str().unwrap();
    let head = client.head(url).send().await.unwrap();
    assert_eq!(head.headers()["content-type"], "audio/wav");
    let full = client.get(url).send().await.unwrap().bytes().await.unwrap();
    assert_eq!(head.headers()["content-length"], full.len().to_string());
    assert_eq!(full.len(), 68 + 8000 * 2 * 3);
    assert_eq!(&full[..4], b"RIFF");
    assert_eq!(&full[40..44], &3u32.to_le_bytes());
    assert!(full[68..].iter().any(|byte| *byte != 0));
    assert!(
        full[68..]
            .as_chunks::<6>()
            .0
            .iter()
            .any(|frame| frame[..3] != frame[3..])
    );
    for (a, b) in [
        (0, 67),
        (69, 577),
        (24007, 24987),
        (full.len() - 603, full.len() - 1),
    ] {
        let response = client
            .get(url)
            .header("range", format!("bytes={a}-{b}"))
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 206);
        assert_eq!(&response.bytes().await.unwrap()[..], &full[a..=b]);
    }
}

#[tokio::test]
async fn unknown_layout_is_disclosed_and_seek_is_byte_exact() {
    exercise(FIXTURE.to_vec(), false, false, None).await;
    exercise(FIXTURE.to_vec(), true, false, None).await;
    exercise(FIXTURE.to_vec(), false, true, None).await;
}

#[tokio::test]
async fn page_granule_drift_does_not_interrupt_continuous_pcm_after_seek() {
    // A later page's granule can differ from the decoded frame cursor. Keep
    // packet data, serial and EOS intact, with a valid CRC, so both sequential
    // decoding and the seeked response must produce the same audio bytes.
    let mut bytes = FIXTURE.to_vec();
    let mut start = 0;
    for page in 0..=5 {
        let segments = bytes[start + 26] as usize;
        let size = 27
            + segments
            + bytes[start + 27..start + 27 + segments]
                .iter()
                .map(|b| *b as usize)
                .sum::<usize>();
        if page == 5 {
            let gp = u64::from_le_bytes(bytes[start + 6..start + 14].try_into().unwrap());
            bytes[start + 6..start + 14].copy_from_slice(&(gp + 1).to_le_bytes());
            bytes[start + 22..start + 26].fill(0);
            let crc = bytes[start..start + size]
                .iter()
                .fold(0u32, |mut crc, byte| {
                    crc ^= u32::from(*byte) << 24;
                    for _ in 0..8 {
                        crc = if crc & 0x80000000 != 0 {
                            (crc << 1) ^ 0x04c11db7
                        } else {
                            crc << 1
                        };
                    }
                    crc
                });
            bytes[start + 22..start + 26].copy_from_slice(&crc.to_le_bytes());
        }
        start += size;
    }
    exercise(bytes, false, false, None).await;
}

async fn exercise(bytes: Vec<u8>, declared: bool, compatibility: bool, output: Option<String>) {
    let origin = server(bytes, false).await;
    let proxy = MediaProxy::start().await.unwrap();
    let mut raw = source(&origin);
    if declared {
        raw["pcmChannelMap"] = json!(MAP);
    }
    assert_eq!(proxy.resolve(raw.clone()).await.unwrap(), raw);
    let prepared = proxy.prepare_playback(raw).await.unwrap();
    let prepared = if compatibility {
        prepared["compatibilitySource"].clone()
    } else {
        prepared
    };
    assert_eq!(prepared["audioInfo"]["sourceChannels"], 12);
    assert_eq!(
        prepared["audioInfo"]["pcmChannels"],
        if compatibility { 2 } else { 12 }
    );
    assert_eq!(
        prepared["audioInfo"]["layoutEvidence"],
        if declared {
            "provider-declared"
        } else {
            "unknown"
        }
    );
    assert_eq!(prepared["audioInfo"]["outputVerified"], false);
    let client = baka_plugin_host::http_client_builder().build().unwrap();
    let url = prepared["url"].as_str().unwrap();
    let before = origin.origin.sent.load(Ordering::SeqCst);
    let head = client.head(url).send().await.unwrap();
    assert_eq!(origin.origin.sent.load(Ordering::SeqCst), before);
    let full = client.get(url).send().await.unwrap().bytes().await.unwrap();
    assert_eq!(head.headers()["content-length"], full.len().to_string());
    assert_eq!(&full[..4], b"RIFF");
    assert_eq!(
        &full[22..24],
        &(if compatibility { 2u16 } else { 12u16 }).to_le_bytes()
    );
    if compatibility {
        for frame in full[68..].as_chunks::<6>().0.iter() {
            assert_eq!(&frame[..3], &frame[3..]);
        }
    }
    let rate = u32::from_le_bytes(full[24..28].try_into().unwrap()) as usize;
    let align = u16::from_le_bytes(full[32..34].try_into().unwrap()) as usize;
    for (a, b) in [
        (0, 67),
        (43, 79),
        (69, 577),
        (full.len() / 2 + 7, full.len() / 2 + 987),
        // Span several pages after a seek; a tiny range can end before the
        // next page granule exposes a discontinuous decoder cursor.
        (
            full.len() / 2 + 7,
            (full.len() / 2 + rate * align * 4).min(full.len() - 1),
        ),
        (full.len() - 603, full.len() - 1),
    ] {
        let response = client
            .get(url)
            .header("range", format!("bytes={a}-{b}"))
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 206);
        let bytes = response.bytes().await.unwrap();
        assert!(
            bytes.as_ref() == &full[a..=b],
            "range {a}-{b} differs from sequential PCM"
        );
    }
    if let Some(output) = output {
        std::fs::write(output, full).unwrap();
    }
}
#[tokio::test]
async fn invalid_eos_is_rejected() {
    let mut bytes = FIXTURE.to_vec();
    let n = bytes.len();
    bytes[n - 10] ^= 1;
    let origin = server(bytes, false).await;
    let proxy = MediaProxy::start().await.unwrap();
    assert!(proxy.prepare_playback(source(&origin)).await.is_err());
}
#[tokio::test]
#[ignore = "requires BAKA_VORBIS_SAMPLE and BAKA_PCM_OUTPUT"]
async fn supplied_vorbis_sample() {
    let bytes = std::fs::read(std::env::var("BAKA_VORBIS_SAMPLE").unwrap()).unwrap();
    exercise(
        bytes,
        false,
        false,
        Some(std::env::var("BAKA_PCM_OUTPUT").unwrap()),
    )
    .await;
}

#[tokio::test]
async fn cancelled_pcm_releases_worker_slots() {
    for fixture in [FIXTURE, FIXTURE16] {
        let origin = server(fixture.to_vec(), false).await;
        let proxy = MediaProxy::start().await.unwrap();
        let prepared = proxy.prepare_playback(source(&origin)).await.unwrap();
        for _ in 0..7 {
            let mut response = baka_plugin_host::http_client_builder()
                .no_proxy()
                .build()
                .unwrap()
                .get(prepared["url"].as_str().unwrap())
                .header("connection", "close")
                .send()
                .await
                .unwrap();
            assert_eq!(response.status(), 200);
            assert!(response.chunk().await.unwrap().is_some());
            drop(response);
            // Allow the local TCP close to reach the server on Windows before
            // measuring subsequent origin reads. Seven GETs exceed worker capacity.
            tokio::time::sleep(std::time::Duration::from_millis(500)).await;
            let before = origin.origin.sent.load(Ordering::SeqCst);
            tokio::time::sleep(std::time::Duration::from_millis(500)).await;
            assert_eq!(origin.origin.sent.load(Ordering::SeqCst), before);
        }
    }
}
#[tokio::test]
async fn invalid_declared_layout_is_not_guessed() {
    let origin = server(FIXTURE.to_vec(), false).await;
    let proxy = MediaProxy::start().await.unwrap();
    let mut raw = source(&origin);
    raw["pcmChannelMap"] = json!(vec!["FL"; 12]);
    assert!(proxy.prepare_playback(raw).await.is_err());
}

#[tokio::test]
async fn sixteen_channels_fold_without_provider_filename_or_software_flac_gate() {
    let origin = server(FIXTURE16.to_vec(), false).await;
    let proxy = MediaProxy::start().await.unwrap();
    let mut raw = source(&origin); // Opaque URL, misleading CDN MIME, no quality/provider.
    raw["pcmChannelMap"] = json!(["unrelated"]); // Count policy supersedes provider maps.
    let prepared = proxy
        .prepare_playback_with_policy(raw, false)
        .await
        .unwrap();
    assert_eq!(prepared["audioInfo"]["sourceChannels"], 16);
    assert_eq!(prepared["audioInfo"]["pcmChannels"], 12);
    assert_eq!(
        prepared["audioInfo"]["layoutEvidence"],
        "application-policy"
    );
    assert_eq!(prepared["audioInfo"]["pcmChannelMap"], json!(MAP));
    assert_eq!(prepared["audioInfo"]["processing"], "16-to-12-linked-peak");
    assert!(prepared.get("compatibilitySource").is_none());
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let url = prepared["url"].as_str().unwrap();
    let before = origin.origin.sent.load(Ordering::SeqCst);
    let head = client.head(url).send().await.unwrap();
    assert_eq!(origin.origin.sent.load(Ordering::SeqCst), before);
    let full = client.get(url).send().await.unwrap().bytes().await.unwrap();
    assert_eq!(head.headers()["content-length"], full.len().to_string());
    assert_eq!(full.len(), 68 + 56000 * 36); // Includes all lookahead frames at EOS.
    assert_eq!(&full[22..24], &12u16.to_le_bytes());
    assert_eq!(&full[40..44], &0x2d63fu32.to_le_bytes());

    // Reference routing comes from the independently measured impulse paths.
    // Brute-force finite ramps deliberately do not reuse the streaming deques.
    let routes = [
        vec![(0, 1.0), (8, 0.875880063)],
        vec![(1, 1.0), (9, 0.875880063)],
        vec![(2, 1.0)],
        vec![(3, 1.0)],
        vec![(4, 1.0), (8, 0.482418120)],
        vec![(5, 1.0), (9, 0.482418120)],
        vec![(6, 1.0)],
        vec![(7, 1.0)],
        vec![(10, 1.0), (12, 0.707106769)],
        vec![(11, 1.0), (13, 0.707106769)],
        vec![(14, 1.0), (12, 0.707106769)],
        vec![(15, 1.0), (13, 0.707106769)],
    ];
    let mut decoder =
        lewton::inside_ogg::OggStreamReader::new(std::io::Cursor::new(FIXTURE16)).unwrap();
    let mut mixed = Vec::<[f64; 12]>::new();
    while let Some(packet) = decoder.read_dec_packet_generic::<Vec<Vec<f32>>>().unwrap() {
        for i in 0..packet[0].len() {
            mixed.push(std::array::from_fn(|out| {
                routes[out]
                    .iter()
                    .map(|(ch, coefficient)| f64::from(packet[*ch][i]) * coefficient)
                    .sum()
            }));
        }
    }
    mixed.truncate(56000);
    assert_eq!(mixed.len(), 56000);
    let targets: Vec<_> = mixed
        .iter()
        .map(|frame| {
            let peak = frame.iter().fold(0.0f64, |p, v| p.max(v.abs()));
            if peak > 0.999 { 0.999 / peak } else { 1.0 }
        })
        .collect();
    assert!(targets.iter().any(|g| *g < 0.6)); // Fixture actually exercises limiting.
    for (i, frame) in full[68..].as_chunks::<36>().0.iter().enumerate() {
        let mut gain = targets[i];
        for (k, required) in targets
            .iter()
            .enumerate()
            .take((i + 41).min(targets.len()))
            .skip(i.saturating_sub(800))
        {
            let ramp = if k < i {
                (i - k) as f64 / 800.0
            } else {
                (k - i) as f64 / 40.0
            };
            gain = gain.min(required + ramp);
        }
        for ch in 0..12 {
            let bytes = &frame[ch * 3..ch * 3 + 3];
            let actual = i32::from_le_bytes([
                bytes[0],
                bytes[1],
                bytes[2],
                if bytes[2] & 128 != 0 { 255 } else { 0 },
            ]);
            let reference = (mixed[i][ch] * gain * 8388608.0).round() as i32;
            assert!((actual - reference).abs() <= 1, "frame {i} channel {ch}");
            assert!(f64::from(actual).abs() <= 0.999 * 8388608.0 + 1.0);
        }
    }
    for (a, b) in [
        (0, 67),
        (43, 79),
        (69, 577),
        (68 + 24000 * 36 + 1, 68 + 26000 * 36 + 7), // Peak and release after seek.
        (68 + 44000 * 36 + 5, 68 + 53000 * 36 + 19),
        (full.len() - 1601, full.len() - 1), // Final overloaded lookahead/drain.
    ] {
        let response = client
            .get(url)
            .header("range", format!("bytes={a}-{b}"))
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 206);
        assert_eq!(
            &response.bytes().await.unwrap()[..],
            &full[a..=b],
            "range {a}-{b}"
        );
    }
}
