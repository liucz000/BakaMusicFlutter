use super::*;
use baka_core::workspace::NetworkCapability;
use baka_plugin_host::workspace_transport::WorkspaceTransport;
use futures_util::FutureExt;
use serde_json::json;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};

fn template_json() -> Value {
    json!({"ctx":STANDARD.encode((0..0x8000).map(|i|((i*37+11)%256) as u8).collect::<Vec<_>>()),
        "state":STANDARD.encode((0..0x2000).map(|i|((i*13+7)%256) as u8).collect::<Vec<_>>()),
        "rdx":"0","rcx":"0","rax":"0","r9":"0","rbp":"0"})
}
#[test]
fn temari_matches_pinned_upstream_dll_reference_and_rejects_invalid_templates() {
    // Generated with the unmodified ../Temari 85c6762 Windows release DLL,
    // tmpl_from_json + decrypt_sample_ffi. Synthetic context, no account material.
    let expected = "096f6d676977358f00777d5f2187cddf71aa1ff0cd8e7bdc008a5708fd16bba4611a6f20fd7e8b6c00fa8718ed262b14518aff10edae1bfc006af7e8ddf69b0441facf401d9e2b8c00daa7f8cd060bf4505152";
    let key = template(&template_json()).unwrap();
    assert_eq!(
        hex::encode(temari::rounds::decrypt(&key, &(0..83).collect::<Vec<u8>>())),
        expected
    );
    for field in ["ctx", "state", "rdx"] {
        let mut value = template_json();
        value[field] = json!("not-hex");
        assert!(template(&value).is_err());
    }
}
fn b<'a>(data: &'a [u8], kind: &[u8]) -> mp4::BoxRef<'a> {
    mp4::boxes(data)
        .unwrap()
        .into_iter()
        .find(|b| b.kind == kind)
        .unwrap()
}
fn u(d: &[u8], a: usize) -> u32 {
    mp4::u32_at(d, a).unwrap()
}
fn full(kind: &[u8], flags: u32, body: Vec<u8>) -> Vec<u8> {
    mp4::atom(kind, [flags.to_be_bytes().to_vec(), body].concat())
}
fn encrypted_init(data: &[u8]) -> Vec<u8> {
    fn transform(b: mp4::BoxRef<'_>) -> Vec<u8> {
        if b.kind == b"stsd" {
            let entry = mp4::boxes(&b.body[8..]).unwrap()[0];
            let mut tenc = vec![0; 24];
            tenc[6] = 1;
            let sinf = mp4::atom(
                b"sinf",
                [
                    mp4::atom(b"frma", entry.kind),
                    full(
                        b"schm",
                        0,
                        [b"cbcs".to_vec(), 0x10000u32.to_be_bytes().to_vec()].concat(),
                    ),
                    mp4::atom(b"schi", mp4::atom(b"tenc", tenc)),
                ]
                .concat(),
            );
            return mp4::atom(
                b"stsd",
                [
                    b.body[..8].to_vec(),
                    mp4::atom(b"enca", [entry.body.to_vec(), sinf].concat()),
                ]
                .concat(),
            );
        }
        if matches!(b.kind, b"moov" | b"trak" | b"mdia" | b"minf" | b"stbl") {
            mp4::atom(
                b.kind,
                mp4::boxes(b.body)
                    .unwrap()
                    .into_iter()
                    .flat_map(transform)
                    .collect::<Vec<_>>(),
            )
        } else {
            b.bytes.to_vec()
        }
    }
    [b(data, b"ftyp").bytes.to_vec(), transform(b(data, b"moov"))].concat()
}
#[test]
fn equivalent_protected_descriptions_collapse_and_fragment_indexes_are_checked() {
    fn duplicate(b: mp4::BoxRef<'_>, incompatible: bool) -> Vec<u8> {
        if b.kind == b"stsd" {
            let first = mp4::boxes(&b.body[8..]).unwrap()[0];
            let mut second = first.bytes.to_vec();
            // A different protection KID must not change the clear audio entry.
            let tenc = second.windows(4).position(|v| v == b"tenc").unwrap();
            second[tenc + 4 + 8] ^= 1;
            if incompatible {
                second[8 + 17] ^= 1; // channel count differs
            }
            return full(
                b"stsd",
                0,
                [2u32.to_be_bytes().to_vec(), first.bytes.to_vec(), second].concat(),
            );
        }
        if matches!(b.kind, b"moov" | b"trak" | b"mdia" | b"minf" | b"stbl") {
            return mp4::atom(
                b.kind,
                mp4::boxes(b.body)
                    .unwrap()
                    .into_iter()
                    .flat_map(|b| duplicate(b, incompatible))
                    .collect::<Vec<_>>(),
            );
        }
        b.bytes.to_vec()
    }
    let fixture = fixture("tone16.m4a", 2);
    let original = &fixture.media[..fixture.init as usize];
    let init = mp4::Init::parse(original).unwrap();
    let multiple = [
        b(original, b"ftyp").bytes.to_vec(),
        duplicate(b(original, b"moov"), false),
    ]
    .concat();
    let mut parsed = mp4::Init::parse(&multiple).unwrap();
    assert_eq!(parsed.description_count, 2);
    assert_eq!(parsed.moov, init.moov);
    let (start, len) = fixture.ranges[0];
    let segment = &fixture.media[start as usize..(start + len) as usize];
    parsed.default_description = 2;
    assert!(mp4::fragment(segment, start, len, &parsed).is_ok());
    parsed.default_description = 3;
    assert_eq!(
        mp4::fragment(segment, start, len, &parsed).unwrap_err(),
        "apple_sample_description_changed"
    );
    let incompatible = [
        b(original, b"ftyp").bytes.to_vec(),
        duplicate(b(original, b"moov"), true),
    ]
    .concat();
    assert!(matches!(mp4::Init::parse(&incompatible),
        Err(e) if e == "apple_incompatible_sample_descriptions"));
}
#[derive(Clone)]
struct Fixture {
    media: Arc<Vec<u8>>,
    ranges: Vec<(u64, u64)>,
    init: u64,
}
fn fixture(name: &str, group: usize) -> Fixture {
    fixture_with_edit_offset(name, group, 0)
}

fn fixture_with_edit_offset(name: &str, group: usize, edit_offset: i32) -> Fixture {
    let bytes = std::fs::read(
        std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("tests/fixtures/alac")
            .join(name),
    )
    .unwrap();
    let trak = b(b(&bytes, b"moov").body, b"trak");
    let mdia = b(trak.body, b"mdia");
    let stbl = b(b(mdia.body, b"minf").body, b"stbl");
    let track = b(trak.body, b"tkhd");
    let track = u(track.body, 12);
    let stsz = b(stbl.body, b"stsz");
    let count = u(stsz.body, 8) as usize;
    let fixed_size = u(stsz.body, 4);
    let sizes = (0..count)
        .map(|i| {
            if fixed_size == 0 {
                u(stsz.body, 12 + i * 4)
            } else {
                fixed_size
            }
        })
        .collect::<Vec<_>>();
    let stts = b(stbl.body, b"stts");
    let mut durations = vec![];
    for i in 0..u(stts.body, 4) as usize {
        durations.extend(std::iter::repeat_n(
            u(stts.body, 12 + i * 8),
            u(stts.body, 8 + i * 8) as usize,
        ));
    }
    assert_eq!(sizes.len(), durations.len());
    let stco = b(stbl.body, b"stco");
    assert_eq!(u(stco.body, 4), 1);
    let mut offset = u(stco.body, 8) as usize;
    let packets = sizes
        .iter()
        .map(|n| {
            let p = bytes[offset..offset + *n as usize].to_vec();
            offset += *n as usize;
            p
        })
        .collect::<Vec<_>>();
    let mut media = encrypted_init(&bytes);
    if name == "tone-eac3.m4a" {
        // Real fragmented E-AC-3 initialization has an unknown-duration edit.
        // Keep its media offset and materialize the remaining duration.
        let root = b(&media, b"moov");
        let trak = b(root.body, b"trak");
        let edit = full(
            b"elst",
            0,
            [1u32, 0, edit_offset as u32, 0x10000]
                .into_iter()
                .flat_map(u32::to_be_bytes)
                .collect(),
        );
        let track = mp4::atom(
            b"trak",
            [trak.body.to_vec(), mp4::atom(b"edts", edit)].concat(),
        );
        let moov = mp4::atom(
            b"moov",
            mp4::boxes(root.body)
                .unwrap()
                .into_iter()
                .flat_map(|part| {
                    if part.kind == b"trak" {
                        track.clone()
                    } else {
                        part.bytes.to_vec()
                    }
                })
                .collect::<Vec<_>>(),
        );
        media = [b(&media, b"ftyp").bytes.to_vec(), moov].concat();
    }
    let init = media.len() as u64;
    let mut tick = 0;
    let mut ranges = vec![];
    for chunk in (0..count).collect::<Vec<_>>().chunks(group) {
        let build = |delta: u32| {
            let tfhd = full(b"tfhd", 0x20000, track.to_be_bytes().to_vec());
            let tfdt = full(b"tfdt", 0, (tick as u32).to_be_bytes().to_vec());
            let mut trun = vec![chunk.len() as u32, delta];
            for i in chunk {
                trun.extend([durations[*i], sizes[*i]]);
            }
            let trun = full(
                b"trun",
                0x301,
                trun.into_iter().flat_map(u32::to_be_bytes).collect(),
            );
            let mut senc = (chunk.len() as u32).to_be_bytes().to_vec();
            for i in chunk {
                assert!(sizes[*i] <= u16::MAX as u32);
                // Real ALAC/AAC packets in an all-clear subsample fixture. Crypto
                // itself is independently checked above against upstream output.
                senc.extend(1u16.to_be_bytes());
                senc.extend((sizes[*i] as u16).to_be_bytes());
                senc.extend(0u32.to_be_bytes());
            }
            mp4::atom(
                b"moof",
                mp4::atom(b"traf", [tfhd, tfdt, trun, full(b"senc", 2, senc)].concat()),
            )
        };
        let probe = build(0);
        let moof = build(probe.len() as u32 + 8);
        let segment = [
            moof,
            mp4::atom(
                b"mdat",
                chunk
                    .iter()
                    .flat_map(|i| packets[*i].clone())
                    .collect::<Vec<_>>(),
            ),
        ]
        .concat();
        ranges.push((media.len() as u64, segment.len() as u64));
        media.extend(segment);
        tick += chunk.iter().map(|i| durations[*i] as u64).sum::<u64>();
    }
    Fixture {
        media: Arc::new(media),
        ranges,
        init,
    }
}
struct Provider {
    value: Value,
    descriptor: Value,
    calls: Mutex<Vec<Value>>,
    refreshes: AtomicUsize,
    active: AtomicBool,
}
impl KeyProvider for Provider {
    fn key(&self, request: Value) -> BoxFuture<'_, Result<Value>> {
        async move {
            self.check()?;
            self.calls.lock().unwrap().push(request);
            Ok(self.value.clone())
        }
        .boxed()
    }
    fn refresh(&self) -> BoxFuture<'_, Result<Value>> {
        async move {
            self.refreshes.fetch_add(1, Ordering::SeqCst);
            Ok(self.descriptor.clone())
        }
        .boxed()
    }
    fn check(&self) -> Result<()> {
        if self.active.load(Ordering::SeqCst) {
            Ok(())
        } else {
            Err("plugin_stopped".into())
        }
    }
}
#[derive(Clone)]
struct Origin {
    fixture: Fixture,
    expired: Arc<AtomicBool>,
    sent: Arc<AtomicUsize>,
}
struct Server {
    url: String,
    task: JoinHandle<()>,
    origin: Origin,
}
impl Drop for Server {
    fn drop(&mut self) {
        self.task.abort();
    }
}
async fn server(fixture: Fixture) -> Server {
    let origin = Origin {
        fixture,
        expired: Arc::new(AtomicBool::new(false)),
        sent: Arc::new(AtomicUsize::new(0)),
    };
    async fn serve(
        State(origin): State<Origin>,
        uri: axum::http::Uri,
        headers: HeaderMap,
    ) -> Response {
        assert!(!headers.contains_key("x-api-key"));
        let fresh = uri.path().starts_with("/fresh");
        if uri.path().ends_with("m3u8") {
            let media = if fresh { "fresh" } else { "media" };
            let mut text = format!(
                "#EXTM3U\n#EXT-X-MAP:URI=\"{media}\",BYTERANGE=\"{}@0\"\n",
                origin.fixture.init
            );
            for (index, (start, len)) in origin.fixture.ranges.iter().enumerate() {
                text.push_str(&format!("#EXT-X-KEY:METHOD=SAMPLE-AES,KEYFORMAT=\"com.apple.streamingkeydelivery\",URI=\"skd://itunes.apple.com/P{index}/s1/e1\"\n#EXT-X-BYTERANGE:{len}@{start}\n{media}\n"));
            }
            text.push_str("#EXT-X-ENDLIST\n");
            return Body::from(text).into_response();
        }
        if origin.expired.load(Ordering::SeqCst) && !fresh {
            return StatusCode::FORBIDDEN.into_response();
        }
        let (start, end) = super::super::parse_range(
            headers.get("range").and_then(|h| h.to_str().ok()),
            origin.fixture.media.len() as u64,
        )
        .unwrap();
        origin
            .sent
            .fetch_add((end - start + 1) as usize, Ordering::SeqCst);
        Response::builder()
            .status(206)
            .header(
                "Content-Range",
                format!("bytes {start}-{end}/{}", origin.fixture.media.len()),
            )
            .body(Body::from(
                origin.fixture.media[start as usize..=end as usize].to_vec(),
            ))
            .unwrap()
    }
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    let app = Router::new()
        .route("/{*path}", any(serve))
        .with_state(origin.clone());
    let task = tokio::spawn(async move {
        axum::serve(listener, app).await.unwrap();
    });
    Server { url, task, origin }
}
fn descriptor(url: &str) -> Value {
    json!({"type":"apple-hls","quality":"flac","appleMusic":{"version":1,"playlistUrl":url,"adamId":"123","keyEndpoint":"/music/key"}})
}
fn guard() -> WorkspaceRequestGuard {
    WorkspaceTransport::default()
        .admit_platform(NetworkCapability::Plugin, None)
        .unwrap()
        .guard()
}
fn provider(server: &Server) -> Arc<Provider> {
    Arc::new(Provider {
        value: template_json(),
        descriptor: descriptor(&format!("{}/fresh.m3u8", server.url)),
        calls: Mutex::new(vec![]),
        refreshes: AtomicUsize::new(0),
        active: AtomicBool::new(true),
    })
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn apple_alac_streams_bit_exact_pcm_and_arbitrary_ranges_for_16_and_24_bits() {
    use sha2::{Digest, Sha256};
    let truth: Value =
        serde_json::from_str(include_str!("../../tests/fixtures/alac/expected.json")).unwrap();
    for bits in [16, 24] {
        let server = server(fixture(&format!("tone{bits}.m4a"), 10)).await;
        let proxy = MediaProxy::start().await.unwrap();
        let provider = provider(&server);
        let guard = guard();
        let source = proxy
            .resolve_apple(
                descriptor(&format!("{}/p.m3u8", server.url)),
                provider.clone(),
                &guard,
            )
            .await
            .unwrap();
        proxy.bind_playback_policy(&source, &guard).unwrap();
        assert!(source.get("appleMusic").is_none());
        assert!(source["headers"].as_object().unwrap().is_empty());
        let url = source["url"].as_str().unwrap();
        let client = baka_plugin_host::http_client_builder().build().unwrap();
        let wav = client
            .get(url)
            .send()
            .await
            .unwrap()
            .error_for_status()
            .unwrap()
            .bytes()
            .await
            .unwrap();
        assert_eq!(&wav[..4], b"RIFF");
        assert_eq!(u16::from_le_bytes(wav[34..36].try_into().unwrap()), bits);
        assert_eq!(
            hex::encode(Sha256::digest(&wav[44..])),
            truth[bits.to_string()]["sha256"].as_str().unwrap()
        );
        for start in [0, 43, 47, 50001, wav.len() - 41, 99] {
            let end = (start + 117).min(wav.len() - 1);
            let result = client
                .get(url)
                .header("Range", format!("bytes={start}-{end}"))
                .send()
                .await
                .unwrap();
            assert_eq!(result.status(), 206);
            assert_eq!(result.bytes().await.unwrap().as_ref(), &wav[start..=end]);
        }
        assert_eq!(
            provider.calls.lock().unwrap().len(),
            server.origin.fixture.ranges.len()
        );
        provider.active.store(false, Ordering::SeqCst);
        let stopped = client.get(url).send().await.unwrap();
        assert!(!stopped.status().is_success() || stopped.bytes().await.is_err());
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn apple_aac_reconstructs_seekable_mp4_without_downloading_every_payload_at_prepare() {
    let fixture = fixture("tone-aac.m4a", 8);
    let server = server(fixture).await;
    let proxy = MediaProxy::start().await.unwrap();
    let provider = provider(&server);
    let source = proxy
        .resolve_apple(
            descriptor(&format!("{}/p.m3u8", server.url)),
            provider,
            &guard(),
        )
        .await
        .unwrap();
    assert!(server.origin.sent.load(Ordering::SeqCst) < server.origin.fixture.media.len());
    let bytes = baka_plugin_host::http_client_builder()
        .build()
        .unwrap()
        .get(source["url"].as_str().unwrap())
        .send()
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();
    let root = mp4::boxes(&bytes).unwrap();
    assert!(root.iter().any(|b| b.kind == b"mdat"));
    let init =
        mp4::Init::parse(&server.origin.fixture.media[..server.origin.fixture.init as usize])
            .unwrap();
    assert_eq!(init.codec, "mp4a");
    // Flat MP4 is independently demuxed by Symphonia; all AAC packet boundaries survive.
    use symphonia::core::{
        formats::{
            FormatOptions,
            probe::{Hint, Probe},
        },
        io::MediaSourceStream,
        meta::MetadataOptions,
    };
    let mut probe = Probe::default();
    probe.register_format::<symphonia::default::formats::IsoMp4Reader>();
    let mut format = probe
        .probe(
            &Hint::new(),
            MediaSourceStream::new(
                Box::new(io::Cursor::new(bytes.to_vec())),
                Default::default(),
            ),
            FormatOptions::default(),
            MetadataOptions::default(),
        )
        .unwrap();
    let mut count = 0;
    while format.next_packet().unwrap().is_some() {
        count += 1;
    }
    assert!(count > 40);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn apple_expired_media_refreshes_once_without_replacing_layout_or_exposing_credentials() {
    let server = server(fixture("tone-aac.m4a", 8)).await;
    let proxy = MediaProxy::start().await.unwrap();
    let provider = provider(&server);
    let source = proxy
        .resolve_apple(
            descriptor(&format!("{}/p.m3u8", server.url)),
            provider.clone(),
            &guard(),
        )
        .await
        .unwrap();
    server.origin.expired.store(true, Ordering::SeqCst);
    let response = baka_plugin_host::http_client_builder()
        .build()
        .unwrap()
        .get(source["url"].as_str().unwrap())
        .send()
        .await
        .unwrap();
    assert!(response.bytes().await.unwrap().len() > 10000);
    assert_eq!(provider.refreshes.load(Ordering::SeqCst), 1);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn apple_encrypted_sample_reaches_http_as_upstream_reference_plaintext() {
    let original = fixture("tone-aac.m4a", 8);
    let init = original.media[..original.init as usize].to_vec();
    let parsed = mp4::Init::parse(&init).unwrap();
    let build = |delta: u32| {
        mp4::atom(
            b"moof",
            mp4::atom(
                b"traf",
                [
                    full(b"tfhd", 0x20000, parsed.track.to_be_bytes().to_vec()),
                    full(
                        b"trun",
                        0x301,
                        [1u32, delta, 1024, 83]
                            .into_iter()
                            .flat_map(u32::to_be_bytes)
                            .collect(),
                    ),
                    full(b"senc", 0, 1u32.to_be_bytes().to_vec()),
                ]
                .concat(),
            ),
        )
    };
    let probe = build(0);
    let moof = build(probe.len() as u32 + 8);
    let segment = [moof, mp4::atom(b"mdat", (0..83).collect::<Vec<u8>>())].concat();
    let len = segment.len() as u64;
    let server = server(Fixture {
        media: Arc::new([init, segment].concat()),
        ranges: vec![(original.init, len)],
        init: original.init,
    })
    .await;
    let proxy = MediaProxy::start().await.unwrap();
    let provider = provider(&server);
    let source = proxy
        .resolve_apple(
            descriptor(&format!("{}/p.m3u8", server.url)),
            provider,
            &guard(),
        )
        .await
        .unwrap();
    let plain = baka_plugin_host::http_client_builder()
        .build()
        .unwrap()
        .get(source["url"].as_str().unwrap())
        .send()
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();
    let mdat = b(&plain, b"mdat");
    assert_eq!(
        hex::encode(mdat.body),
        "096f6d676977358f00777d5f2187cddf71aa1ff0cd8e7bdc008a5708fd16bba4611a6f20fd7e8b6c00fa8718ed262b14518aff10edae1bfc006af7e8ddf69b0441facf401d9e2b8c00daa7f8cd060bf4505152"
    );
}

#[tokio::test]
async fn apple_unknown_versions_and_missing_callbacks_fail_before_network() {
    let mut value = descriptor("https://example.invalid/never-request");
    value["appleMusic"]["version"] = json!(2);
    assert!(spec(&value).is_err());
    value["appleMusic"]["version"] = json!(1);
    value["appleMusic"]["playlistUrl"] = json!("https://secret@example.invalid/x");
    assert!(spec(&value).is_err());
    let proxy = MediaProxy::start().await.unwrap();
    assert_eq!(
        proxy.resolve(value).await.unwrap_err(),
        "apple_requires_owning_plugin_callback"
    );
}

#[test]
fn apple_fragment_parser_rejects_corrupt_counts_ranges_and_tracks_without_panics() {
    let fixture = fixture("tone24.m4a", 10);
    let init = mp4::Init::parse(&fixture.media[..fixture.init as usize]).unwrap();
    let (start, len) = fixture.ranges[0];
    let segment = &fixture.media[start as usize..(start + len) as usize];
    let reference = mp4::fragment(segment, start, len, &init).unwrap();
    assert_eq!(reference.samples.len(), 10);
    for prefix in 0..segment.len().min(512) {
        let _ = mp4::fragment(&segment[..prefix], start, len, &init);
    }
    let mut corrupt = segment.to_vec();
    let at = corrupt.windows(4).position(|b| b == b"trun").unwrap() + 8;
    corrupt[at..at + 4].copy_from_slice(&u32::MAX.to_be_bytes());
    assert!(mp4::fragment(&corrupt, start, len, &init).is_err());
    assert!(mp4::fragment(segment, start, 32, &init).is_err());
}

#[test]
fn apple_eac3_configuration_survives_clear_rewrite_and_rejects_invalid_dec3() {
    let fixture = fixture("tone-eac3.m4a", 4);
    let data = &fixture.media[..fixture.init as usize];
    let init = mp4::Init::parse(data).unwrap();
    assert_eq!(init.codec, "ec-3");
    assert!(init.moov.windows(4).any(|value| value == b"dec3"));
    assert!(!init.moov.windows(4).any(|value| value == b"sinf"));
    let mut invalid = data.to_vec();
    let at = invalid
        .windows(4)
        .position(|value| value == b"dec3")
        .unwrap()
        + 4;
    invalid[at + 2] |= 0xc0; // Reserved fscod, not a supported audio configuration.
    assert!(mp4::Init::parse(&invalid).is_err());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn apple_eac3_prefers_system_with_native_fallback_ranges_and_revocation() {
    use std::io::Cursor;
    let original = std::fs::read(
        std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/alac/tone-eac3.m4a"),
    )
    .unwrap();
    let mut reference =
        crate::eac3::Eac3Reader::open_media(Box::new(Cursor::new(original))).unwrap();
    let mut expected = vec![0; reference.len() as usize];
    assert_eq!(reference.read_at(0, &mut expected).unwrap(), expected.len());
    let channels = reference.metadata().channels as usize;
    let edit_offset_bytes = 2048 * channels * 4;
    let server = server(fixture_with_edit_offset("tone-eac3.m4a", 4, 2048)).await;
    let proxy = MediaProxy::start().await.unwrap();
    let provider = provider(&server);
    let guard = guard();
    let mut input = descriptor(&format!("{}/p.m3u8", server.url));
    input["quality"] = json!("dolby");
    input["appleMusic"]["codec"] = json!("ec-3");
    let source = proxy
        .resolve_apple(input, provider.clone(), &guard)
        .await
        .unwrap();
    proxy.bind_playback_policy(&source, &guard).unwrap();
    assert_eq!(source["audioInfo"]["codec"], "eac3");
    assert_eq!(source["audioInfo"]["decoder"], "platform");
    assert!(source["url"].as_str().unwrap().ends_with(".m4a"));
    let fallback = &source["compatibilitySource"];
    assert_eq!(fallback["audioInfo"]["decoder"], "rust-eac3-pcm");
    assert!(fallback["url"].as_str().unwrap().ends_with(".wav"));
    let client = baka_plugin_host::http_client_builder().build().unwrap();
    let encoded = client
        .get(source["url"].as_str().unwrap())
        .send()
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();
    assert!(encoded.windows(4).any(|b| b == b"ec-3"));
    assert!(!encoded.starts_with(b"RIFF"));
    let url = fallback["url"].as_str().unwrap();
    let actual = client
        .get(url)
        .send()
        .await
        .unwrap()
        .error_for_status()
        .unwrap()
        .bytes()
        .await
        .unwrap();
    assert_eq!(actual.len(), expected.len() - edit_offset_bytes);
    assert_eq!(&actual[68..], &expected[68 + edit_offset_bytes..]);
    for start in [0, 67, 71, 9219, actual.len() - 1, 103] {
        let end = (start + 117).min(actual.len() - 1);
        let response = client
            .get(url)
            .header("Range", format!("bytes={start}-{end}"))
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(
            response.bytes().await.unwrap().as_ref(),
            &actual[start..=end]
        );
    }
    provider.active.store(false, Ordering::SeqCst);
    let stopped = client.get(url).send().await.unwrap();
    assert!(!stopped.status().is_success() || stopped.bytes().await.is_err());
}

#[path = "lifecycle_tests.rs"]
mod lifecycle_tests;
