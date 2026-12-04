use super::*;
use serde_json::json;

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
#[ignore = "requires BAKA_AV3A_VALIDATION_ROOT containing accepted private corpus fixtures"]
async fn accepted_real_corpus_admits_edited_fragmented_and_hybrid_av3a() {
    let root = std::path::PathBuf::from(std::env::var_os("BAKA_AV3A_VALIDATION_ROOT").unwrap());
    let proxy = MediaProxy::start().await.unwrap();
    let client = baka_plugin_host::http_client_builder()
        .timeout(Duration::from_secs(20))
        .no_proxy()
        .build()
        .unwrap();
    let expected = std::fs::read(root.join("3440171245-prefix.pcm")).unwrap();
    let (_, order) = speakers(Profile::ChannelBed { configuration: 10 }).unwrap();
    let mut golden = Vec::new();
    for samples in expected[..1024 * 12 * 2].chunks_exact(24) {
        for &channel in order {
            golden.extend_from_slice(&samples[channel * 2..channel * 2 + 2]);
        }
    }
    for fixture in [
        "range-tail.mp4",
        "fragment-pcm/3440171245-fragments.mp4",
        "fragment-pcm/3440171245-hybrid.mp4",
    ] {
        eprintln!("AV3A corpus {fixture}: prepare");
        let path = root.join(fixture);
        let prepared = tokio::time::timeout(
            Duration::from_secs(30),
            proxy.prepare_ios_local_playback(
                json!({"url":Url::from_file_path(&path).unwrap().as_str(),"quality":"av3a"}),
            ),
        )
        .await
        .expect("corpus preparation deadline")
        .unwrap_or_else(|e| panic!("{fixture}: {e}"));
        assert_eq!(prepared["playbackDecoder"], "baka-av3a-rust", "{fixture}");
        let url = prepared["url"].as_str().unwrap();
        eprintln!("AV3A corpus {fixture}: HEAD");
        let head = client.head(url).send().await.unwrap();
        assert_eq!(head.status(), StatusCode::OK, "{fixture}");
        let total = head.headers()["content-length"]
            .to_str()
            .unwrap()
            .parse::<usize>()
            .unwrap();
        if fixture == "range-tail.mp4" {
            let coded_frames = std::fs::metadata(root.join("3440171245.av3a"))
                .unwrap()
                .len()
                / 2415
                * 1024;
            assert_eq!(total as u64, 80 + coded_frames * 12 * 4);
            assert_eq!(
                client
                    .get(url)
                    .header("range", format!("bytes={total}-"))
                    .send()
                    .await
                    .unwrap()
                    .status(),
                StatusCode::RANGE_NOT_SATISFIABLE
            );
        }
        eprintln!("AV3A corpus {fixture}: prefix Range");
        let response = client
            .get(prepared["url"].as_str().unwrap())
            .header("range", format!("bytes=80-{}", 80 + 1024 * 12 * 4 - 1))
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT, "{fixture}");
        let pcm = response.bytes().await.unwrap();
        let actual: Vec<u8> = pcm
            .chunks_exact(4)
            .flat_map(|value| {
                let value = f32::from_le_bytes(value.try_into().unwrap());
                ((value * 32768.0 + 0.5).floor().clamp(-32768.0, 32767.0) as i16).to_le_bytes()
            })
            .collect();
        assert_eq!(actual, golden, "{fixture}");
        proxy.release_playback(prepared["_playbackLease"].as_str().unwrap());
    }
}

// Deterministic legal 7.1.4 bed: disabled metadata/TNS/coupling and zero entropy.
// The production embedded model and codebook decode it; no external fixture path.
pub(super) fn packet() -> Vec<u8> {
    fn put(bytes: &mut Vec<u8>, bits: &mut usize, value: u32, width: u8) {
        for bit in (0..width).rev() {
            if bits.is_multiple_of(8) {
                bytes.push(0);
            }
            bytes[*bits / 8] |= (((value >> bit) & 1) as u8) << (7 - *bits % 8);
            *bits += 1;
        }
    }
    let mut bytes = Vec::new();
    let mut bits = 0;
    let mut w = |value, width| put(&mut bytes, &mut bits, value, width);
    for (value, width) in [
        (0xfff, 12),
        (2, 4),
        (0, 1),
        (0, 3),
        (0, 3),
        (3, 4),
        (0, 8),
        (10, 7),
        (1, 2),
        (4, 4),
        (0, 8),
    ] {
        w(value, width);
    }
    w(0, 2);
    for _ in 0..12 {
        w(0, 2);
        for width in [8, 8, 7, 7, 6, 5, 5] {
            w(0, width);
        }
        w(0, 2);
    }
    w(0, 1);
    w(0, 4);
    for _ in 0..11 {
        w(6, 6);
    }
    for channel in 0..12 {
        let budget = if channel == 3 {
            20
        } else if channel == 0 {
            205
        } else {
            207
        };
        w(0, 1);
        w(73, 7);
        w(3, 3);
        w(2, 8);
        for _ in 0..budget {
            w(0, 8);
        }
    }
    w(0, 2);
    let crc = baka_av3a_core::payload_crc(&bytes[7..]);
    bytes[3] = (bytes[3] & 0xe0) | (crc >> 11) as u8;
    bytes[4] = (bytes[4] & 0x1f) | (((crc >> 8) as u8 & 7) << 5);
    bytes[6] = crc as u8;
    FrameHeader::validate_crc(&bytes).unwrap();
    bytes
}

fn atom(kind: &[u8; 4], body: Vec<u8>) -> Vec<u8> {
    [
        ((body.len() + 8) as u32).to_be_bytes().as_slice(),
        kind,
        &body,
    ]
    .concat()
}
fn words(v: &[u32]) -> Vec<u8> {
    v.iter().flat_map(|v| v.to_be_bytes()).collect()
}
fn mp4(raw: &[u8], edited: bool) -> Vec<u8> {
    let edits = if edited {
        Some((0, vec![(1024, 100, 0x10000)]))
    } else {
        None
    };
    mp4_edits(raw, 44100, edits)
}
fn mp4_edits(raw: &[u8], movie_scale: u32, edits: Option<(u8, Vec<(u64, i64, u32)>)>) -> Vec<u8> {
    let ftyp = atom(b"ftyp", b"isom\0\0\0\0isom".to_vec());
    let count = raw.len() / packet().len();
    let mut entry = vec![0; 28];
    entry[6..8].copy_from_slice(&1u16.to_be_bytes());
    entry[16..20].copy_from_slice(&[0, 12, 0, 16]);
    entry[24..28].copy_from_slice(&(44100u32 << 16).to_be_bytes());
    let mut stsd = words(&[0, 1]);
    stsd.extend(atom(b"av3a", entry));
    let mut stbl = atom(b"stsd", stsd);
    stbl.extend(atom(
        b"stsz",
        words(&[0, packet().len() as u32, count as u32]),
    ));
    stbl.extend(atom(b"stco", words(&[0, 1, ftyp.len() as u32 + 8])));
    stbl.extend(atom(b"stsc", words(&[0, 1, 1, count as u32, 1])));
    stbl.extend(atom(b"stts", words(&[0, 1, count as u32, 1024])));
    let mut mdia = atom(b"hdlr", [&[0; 8][..], b"soun"].concat());
    mdia.extend(atom(
        b"mdhd",
        words(&[0, 0, 0, 44100, count as u32 * 1024, 0]),
    ));
    mdia.extend(atom(b"minf", atom(b"stbl", stbl)));
    let mut trak = atom(b"mdia", mdia);
    if let Some((version, entries)) = edits {
        let mut elst = vec![version, 0, 0, 0];
        elst.extend_from_slice(&(entries.len() as u32).to_be_bytes());
        for (duration, start, rate) in entries {
            if version == 0 {
                elst.extend_from_slice(&(duration as u32).to_be_bytes());
                elst.extend_from_slice(&(start as i32).to_be_bytes());
            } else {
                elst.extend_from_slice(&duration.to_be_bytes());
                elst.extend_from_slice(&start.to_be_bytes());
            }
            elst.extend_from_slice(&rate.to_be_bytes());
        }
        trak.extend(atom(b"edts", atom(b"elst", elst)));
    }
    let mut moov = atom(b"mvhd", words(&[0, 0, 0, movie_scale, 0, 0]));
    moov.extend(atom(b"trak", trak));
    [ftyp, atom(b"mdat", raw.to_vec()), atom(b"moov", moov)].concat()
}

#[test]
fn windows_masks_and_finite_float_contract() {
    for (config, channels) in [
        (0, 1),
        (1, 2),
        (2, 6),
        (3, 8),
        (7, 8),
        (8, 10),
        (9, 10),
        (10, 12),
    ] {
        let (mask, order) = speakers(Profile::ChannelBed {
            configuration: config,
        })
        .unwrap();
        assert_eq!(mask.count_ones(), channels);
        assert_eq!(order.len(), channels as usize);
        let mut sorted = order.to_vec();
        sorted.sort_unstable();
        assert_eq!(sorted, (0..channels as usize).collect::<Vec<_>>());
        let h = wave_header(48000, mask, 2048).unwrap();
        assert_eq!(h.len(), 80);
        assert_eq!(u32::from_le_bytes(h[40..44].try_into().unwrap()), mask);
    }
    assert!(speakers(Profile::Objects { count: 2 }).is_err());
    assert!(speakers(Profile::Hoa { order: 1 }).is_err());
    assert!(wave_header(48000, 0x2d63f, u64::MAX).is_err());
    let a = Assets::embedded().unwrap();
    let mut decoder = PcmDecoder::new(&a);
    let mut pcm = vec![0; MAX_PCM];
    decoder.decode(&packet(), &mut pcm, false).unwrap();
    assert!(
        pcm[..1024 * 12 * 4]
            .chunks_exact(4)
            .all(|v| f32::from_le_bytes(v.try_into().unwrap()).is_finite())
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn edited_mp4_presentation_preserves_trim_gaps_multiple_edits_and_ranges() {
    let raw = packet().repeat(6);
    let assets = Assets::embedded().unwrap();
    let mut decoder = PcmDecoder::new(&assets);
    let mut coded = Vec::new();
    let mut output = vec![0; MAX_PCM];
    for p in raw.chunks_exact(packet().len()) {
        let n = decoder.decode(p, &mut output, false).unwrap();
        coded.extend_from_slice(&output[..n]);
    }
    let align = 12 * 4;
    let proxy = MediaProxy::start().await.unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    for version in [0, 1] {
        for edits in [
            vec![(1801, 103, 0x10000)],
            vec![(37, -1, 0x10000), (2087, 1007, 0x10000)],
            vec![
                (503, 2001, 0x10000),
                (19, -1, 0x10000),
                (2111, 37, 0x10000),
                (23, -1, 0x10000),
            ],
            vec![(31, -1, 0x10000)],
        ] {
            let mut expected = Vec::new();
            let mut boundaries = vec![80];
            for &(frames, start, _) in &edits {
                if start == -1 {
                    expected.resize(expected.len() + frames as usize * align, 0);
                } else {
                    expected.extend_from_slice(
                        &coded[start as usize * align..(start as usize + frames as usize) * align],
                    );
                }
                boundaries.push(80 + expected.len());
            }
            let file = tempfile::NamedTempFile::new().unwrap();
            std::fs::write(file.path(), mp4_edits(&raw, 44100, Some((version, edits)))).unwrap();
            let prepared=proxy.prepare_ios_local_playback(json!({"url":Url::from_file_path(file.path()).unwrap().as_str(),"quality":"atmos_pro"})).await.unwrap();
            let url = prepared["url"].as_str().unwrap();
            let wave = client.get(url).send().await.unwrap().bytes().await.unwrap();
            assert_eq!(&wave[80..], expected);
            assert_eq!(
                u32::from_le_bytes(wave[68..72].try_into().unwrap()) as usize,
                expected.len() / align
            );
            for (start, end) in [
                (0, 3),
                (71, 91),
                (81, 107),
                (wave.len() - 13, wave.len() - 1),
            ]
            .into_iter()
            .chain(
                boundaries
                    .iter()
                    .map(|&at| (at.saturating_sub(5), (at + 7).min(wave.len() - 1))),
            ) {
                let response = client
                    .get(url)
                    .header("range", format!("bytes={start}-{end}"))
                    .send()
                    .await
                    .unwrap();
                assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
                assert_eq!(response.bytes().await.unwrap(), &wave[start..=end]);
            }
            assert_eq!(
                client
                    .get(url)
                    .header("range", format!("bytes={}-", wave.len()))
                    .send()
                    .await
                    .unwrap()
                    .status(),
                StatusCode::RANGE_NOT_SATISFIABLE
            );
            proxy.release_playback(prepared["_playbackLease"].as_str().unwrap());
        }
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn gap_only_range_never_reads_original_media() {
    struct Unavailable;
    impl Read for Unavailable {
        fn read(&mut self, _: &mut [u8]) -> io::Result<usize> {
            panic!("gap range read original");
        }
    }
    impl Seek for Unavailable {
        fn seek(&mut self, _: SeekFrom) -> io::Result<u64> {
            panic!("gap range sought original");
        }
    }
    let proxy = MediaProxy::start().await.unwrap();
    let file = tempfile::NamedTempFile::new().unwrap();
    std::fs::write(
        file.path(),
        mp4_edits(
            &packet().repeat(2),
            44100,
            Some((0, vec![(4096, -1, 0x10000), (1024, 0, 0x10000)])),
        ),
    )
    .unwrap();
    let prepared = proxy
        .prepare_av3a_playback(json!({"url":Url::from_file_path(file.path()).unwrap().as_str()}))
        .await
        .unwrap();
    let url = Url::parse(prepared["url"].as_str().unwrap()).unwrap();
    let session = proxy.alac_parent(&url).unwrap();
    let Decoder::Av3a(layout) = &session.decoder else {
        panic!("expected AV3A layout");
    };
    let (sender, mut receiver) = mpsc::channel(2);
    let layout = layout.clone();
    tokio::task::spawn_blocking(move || {
        decode(&mut Unavailable, &layout, 83, 1000, &sender).unwrap();
    })
    .await
    .unwrap();
    assert_eq!(receiver.recv().await.unwrap().unwrap(), vec![0; 918]);
    assert!(receiver.recv().await.is_none());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn raw_mp4_ranges_replay_history_and_reject_invalid_inputs() {
    let raw = packet().repeat(4);
    let a = Assets::embedded().unwrap();
    let mut decoder = PcmDecoder::new(&a);
    let mut pcm = Vec::new();
    let mut output = vec![0; MAX_PCM];
    for p in raw.chunks_exact(packet().len()) {
        let count = decoder.decode(p, &mut output, false).unwrap();
        pcm.extend_from_slice(&output[..count]);
    }
    let proxy = MediaProxy::start().await.unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    for (bytes, ext) in [(raw.clone(), "av3a"), (mp4(&raw, false), "m4a")] {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join(format!("track.{ext}"));
        std::fs::write(&path, &bytes).unwrap();
        let original = Url::from_file_path(&path).unwrap();
        let prepared = proxy
            .prepare_ios_local_playback(json!({"url":original.as_str()}))
            .await
            .unwrap();
        assert_eq!(prepared["playbackDecoder"], "baka-av3a-rust");
        assert!(prepared.get("compatibilitySource").is_none());
        let url = prepared["url"].as_str().unwrap();
        let wave = client.get(url).send().await.unwrap().bytes().await.unwrap();
        assert_eq!(&wave[80..], pcm);
        for (start, end) in [
            (0, 0),
            (71, 93),
            (50001, 50123),
            (81, 311),
            (wave.len() - 17, wave.len() - 1),
            (80 + 49152 - 9, 80 + 49152 + 13),
        ] {
            let response = client
                .get(url)
                .header("range", format!("bytes={start}-{end}"))
                .send()
                .await
                .unwrap();
            assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
            assert_eq!(response.bytes().await.unwrap(), &wave[start..=end]);
        }
        let (left, right) = tokio::join!(
            client.get(url).header("range", "bytes=50000-50500").send(),
            client.get(url).header("range", "bytes=81-199").send()
        );
        assert_eq!(left.unwrap().bytes().await.unwrap(), &wave[50000..=50500]);
        assert_eq!(right.unwrap().bytes().await.unwrap(), &wave[81..=199]);
        assert_eq!(
            client
                .get(url)
                .header("range", format!("bytes={}-", wave.len()))
                .send()
                .await
                .unwrap()
                .status(),
            StatusCode::RANGE_NOT_SATISFIABLE
        );
        drop(client.get(url).send().await.unwrap());
        tokio::time::timeout(Duration::from_secs(5), async {
            while proxy.shared.flac_workers.available_permits() != 4 {
                tokio::task::yield_now().await;
            }
        })
        .await
        .unwrap();
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
        let lease = prepared["_playbackLease"].as_str().unwrap();
        proxy.release_playback(lease);
        assert_eq!(
            client.head(url).send().await.unwrap().status(),
            StatusCode::NOT_FOUND
        );
    }
    for bytes in [vec![0xff, 0xf2, 0], {
        let mut p = packet();
        p[100] ^= 1;
        p
    }] {
        let file = tempfile::NamedTempFile::new().unwrap();
        std::fs::write(file.path(), bytes).unwrap();
        let url = Url::from_file_path(file.path()).unwrap();
        assert!(
            proxy
                .prepare_av3a_playback(json!({"url":url.as_str()}))
                .await
                .is_err()
        );
    }
    let bytes = mp4(&raw, false);
    assert!(is_av3a(&mut io::Cursor::new(&bytes), bytes.len() as u64).unwrap());
    let mut malformed = bytes.clone();
    let stsz = malformed.windows(4).position(|w| w == b"stsz").unwrap();
    malformed[stsz + 12..stsz + 16].copy_from_slice(&u32::MAX.to_be_bytes());
    assert!(is_av3a(&mut io::Cursor::new(&malformed), malformed.len() as u64).unwrap());
    let file = tempfile::NamedTempFile::new().unwrap();
    std::fs::write(file.path(), malformed).unwrap();
    assert!(
        proxy
            .prepare_ios_playback(json!({"url":Url::from_file_path(file.path()).unwrap().as_str()}))
            .await
            .is_err()
    );
    let mut other = bytes;
    let i = other.windows(4).position(|v| v == b"av3a").unwrap();
    other[i..i + 4].copy_from_slice(b"mp4a");
    assert!(!is_av3a(&mut io::Cursor::new(&other), other.len() as u64).unwrap());
}

#[test]
fn shared_packet_reset_and_rejection_preserve_android_contract() {
    let assets = Assets::embedded().unwrap();
    let mut decoder = PcmDecoder::new(&assets);
    let p = packet();
    let mut out = vec![0xab; MAX_PCM + 31];
    let count = decoder.decode(&p, &mut out, false).unwrap();
    let first = out[..count].to_vec();
    assert_eq!((decoder.rate, decoder.channels), (44100, 12));
    assert_eq!(
        super::super::av3a_packet::channel_mask(&p).unwrap(),
        0xb58fc
    );
    assert!(out[count..].iter().all(|&b| b == 0xab));
    assert!(decoder.decode(&[], &mut out, false).is_err());
    assert!(decoder.decode(&p, &mut [], false).is_err());
    decoder.decode(&p, &mut out, true).unwrap();
    assert_eq!(&out[..count], first);
    assert!(Assets::parse(&[], &[]).is_err());
}

#[test]
fn embedded_assets_match_versioned_integrity_manifest() {
    use sha2::{Digest, Sha256};
    let manifest: Value = serde_json::from_slice(include_bytes!(
        "../../../../android/app/src/main/assets/av3a/assets.json"
    ))
    .unwrap();
    for (name, bytes) in [
        (
            "model.bin",
            include_bytes!("../../../../android/app/src/main/assets/av3a/model.bin").as_slice(),
        ),
        (
            "lsf.bin",
            include_bytes!("../../../../android/app/src/main/assets/av3a/lsf.bin").as_slice(),
        ),
    ] {
        assert_eq!(manifest[name]["bytes"], bytes.len());
        assert_eq!(manifest[name]["sha256"], hex::encode(Sha256::digest(bytes)));
    }
}

#[test]
fn malformed_nested_metadata_has_bounded_walk_depth() {
    let mut metadata = atom(b"edts", Vec::new());
    for _ in 0..512 {
        metadata = atom(b"moov", metadata);
    }
    assert!(!av3a_entry(&metadata, false, 0));
}

#[test]
fn codec_discovery_stops_at_complete_moov_before_stalled_tail() {
    struct StopAtMoov {
        bytes: io::Cursor<Vec<u8>>,
        boundary: u64,
    }
    impl Read for StopAtMoov {
        fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
            let available = self.boundary.saturating_sub(self.bytes.position()) as usize;
            if available == 0 {
                return Err(io::Error::other(
                    "read past complete moov into stalled tail",
                ));
            }
            let count = out.len().min(available).min(113);
            self.bytes.read(&mut out[..count])
        }
    }
    impl Seek for StopAtMoov {
        fn seek(&mut self, position: SeekFrom) -> io::Result<u64> {
            self.bytes.seek(position)
        }
    }
    for av3a in [true, false] {
        let mut bytes = mp4(&packet(), false);
        if !av3a {
            let at = bytes.windows(4).position(|v| v == b"av3a").unwrap();
            bytes[at..at + 4].copy_from_slice(b"alac");
        }
        let boundary = bytes.len() as u64;
        bytes.extend(atom(b"free", vec![0; 100_000]));
        let total = bytes.len() as u64;
        let mut reader = StopAtMoov {
            bytes: io::Cursor::new(bytes),
            boundary,
        };
        assert_eq!(is_av3a(&mut reader, total).unwrap(), av3a);
        assert_eq!(reader.bytes.position(), boundary);
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn cancelling_known_av3a_preparation_closes_pending_origin_body() {
    use axum::routing::get;
    use std::sync::atomic::{AtomicBool, Ordering};
    struct BodyOwner(Arc<AtomicBool>);
    impl Drop for BodyOwner {
        fn drop(&mut self) {
            self.0.store(true, Ordering::SeqCst);
        }
    }
    let closed = Arc::new(AtomicBool::new(false));
    let closed_origin = closed.clone();
    let started = Arc::new(tokio::sync::Notify::new());
    let started_origin = started.clone();
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let server = tokio::spawn(async move {
        axum::serve(
            listener,
            Router::new().route(
                "/slow",
                get(move || {
                    let closed = closed_origin.clone();
                    let started = started_origin.clone();
                    async move {
                        let stream = async_stream::stream! {
                            let _owner=BodyOwner(closed);
                            started.notify_one();
                            yield Ok::<_,io::Error>(Bytes::from_static(&[0xff,0xf2]));
                            std::future::pending::<()>().await;
                        };
                        (
                            StatusCode::PARTIAL_CONTENT,
                            [("content-range", "bytes 0-31/10000"), ("etag", "\"slow\"")],
                            Body::from_stream(stream),
                        )
                    }
                }),
            ),
        )
        .await
        .unwrap();
    });
    let proxy = Arc::new(MediaProxy::start().await.unwrap());
    let preparing = proxy.clone();
    let request = tokio::spawn(async move {
        preparing
            .prepare_ios_playback(json!({"url":format!("http://{addr}/slow"),"codec":"av3a"}))
            .await
    });
    tokio::time::timeout(Duration::from_secs(5), started.notified())
        .await
        .unwrap();
    request.abort();
    let _ = request.await;
    tokio::time::timeout(Duration::from_secs(5), async {
        while !closed.load(Ordering::SeqCst) {
            tokio::task::yield_now().await;
        }
    })
    .await
    .unwrap();
    assert_eq!(proxy.shared.flac_workers.available_permits(), 4);
    assert!(proxy.shared.sessions.lock().unwrap().is_empty());
    server.abort();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn workspace_revocation_denies_and_interrupts_av3a_pcm() {
    use baka_core::workspace::NetworkCapability;
    use baka_plugin_host::workspace_transport::WorkspaceTransport;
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
    let gate = WorkspaceTransport::default();
    command(&gate, json!({"op":"restore","preferences":null}));
    let revision = command(&gate, json!({"op":"snapshot"}))["revision"].clone();
    command(
        &gate,
        json!({"op":"commit","revision":revision,"transition":{"type":"unlock","confirmed":true}}),
    );
    switch(&gate, "online");
    let proxy = MediaProxy::start().await.unwrap();
    let file = tempfile::NamedTempFile::new().unwrap();
    std::fs::write(file.path(), packet().repeat(128)).unwrap();
    let source = proxy
        .prepare_ios_local_playback(
            json!({"url":Url::from_file_path(file.path()).unwrap().as_str(),"codec":"av3a"}),
        )
        .await
        .unwrap();
    let guard = gate.admit(NetworkCapability::Stream).unwrap().guard();
    proxy.bind_playback_policy(&source, &guard).unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let url = source["url"].as_str().unwrap();
    let mut response = client.get(url).send().await.unwrap();
    assert_eq!(response.status(), StatusCode::OK);
    assert!(response.chunk().await.unwrap().is_some());
    switch(&gate, "local");
    assert!(response.bytes().await.is_err());
    assert_eq!(
        client.head(url).send().await.unwrap().status(),
        StatusCode::FORBIDDEN
    );
    tokio::time::timeout(Duration::from_secs(5), async {
        while proxy.shared.flac_workers.available_permits() != 4 {
            tokio::task::yield_now().await;
        }
    })
    .await
    .unwrap();
    proxy.release_playback(source["_playbackLease"].as_str().unwrap());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn ios_remote_known_and_opaque_discovery_pin_headers_and_representation() {
    use axum::routing::get;
    use std::sync::atomic::{AtomicBool, Ordering};
    #[derive(Clone)]
    struct Origin {
        bytes: Arc<Vec<u8>>,
        changed: Arc<AtomicBool>,
    }
    async fn origin(State(origin): State<Origin>, headers: HeaderMap) -> Response {
        if headers.get("x-fixture-key").is_none_or(|v| v != "native") {
            return StatusCode::FORBIDDEN.into_response();
        }
        let Some(raw) = headers
            .get("range")
            .and_then(|v| v.to_str().ok())
            .and_then(|v| v.strip_prefix("bytes="))
        else {
            return StatusCode::BAD_REQUEST.into_response();
        };
        let (start, end) = raw.split_once('-').unwrap();
        let start = start.parse::<usize>().unwrap();
        let end = end.parse::<usize>().unwrap().min(origin.bytes.len() - 1);
        let etag = if origin.changed.load(Ordering::SeqCst) {
            "\"new\""
        } else {
            "\"original\""
        };
        (
            StatusCode::PARTIAL_CONTENT,
            [
                (
                    "content-range",
                    format!("bytes {start}-{end}/{}", origin.bytes.len()),
                ),
                ("etag", etag.into()),
            ],
            origin.bytes[start..=end].to_vec(),
        )
            .into_response()
    }
    let raw = packet().repeat(4);
    let proxy = MediaProxy::start().await.unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    for bytes in [raw.clone(), mp4(&raw, false)] {
        let changed = Arc::new(AtomicBool::new(false));
        let state = Origin {
            bytes: Arc::new(bytes),
            changed: changed.clone(),
        };
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            axum::serve(
                listener,
                Router::new()
                    .route("/opaque", get(origin))
                    .route("/opaque.aac", get(origin))
                    .with_state(state),
            )
            .await
            .unwrap();
        });
        let cases = [("dolby", "av3a"), ("dolby", "")].into_iter().chain(
            ["atmos_pro", "vivid"].into_iter().flat_map(|quality| {
                ["", "audio", "av3a", "AV3A", "audio/av3a"]
                    .into_iter()
                    .map(move |codec| (quality, codec))
            }),
        );
        for (quality, codec) in cases {
            let path = if quality == "dolby" {
                "opaque"
            } else {
                "opaque.aac"
            };
            let mut source = json!({"url":format!("http://{addr}/{path}"),"quality":quality,"headers":{"x-fixture-key":"native"}});
            if !codec.is_empty() {
                source["codec"] = json!(codec);
            }
            let prepared = proxy
                .prepare_ios_playback(source)
                .await
                .unwrap_or_else(|e| panic!("quality={quality} codec={codec}: {e}"));
            assert_eq!(prepared["playbackDecoder"], "baka-av3a-rust");
            assert_eq!(prepared["quality"], quality);
            let url = prepared["url"].as_str().unwrap();
            let wave = client.get(url).send().await.unwrap().bytes().await.unwrap();
            assert_eq!(wave.len(), 80 + 4 * 1024 * 12 * 4);
            changed.store(true, Ordering::SeqCst);
            let response = client
                .get(url)
                .header("range", "bytes=80-100")
                .send()
                .await;
            match response {
                Ok(response) => assert!(
                    response.status() == StatusCode::BAD_GATEWAY || response.bytes().await.is_err()
                ),
                // The body can fail before Hyper writes response headers. That
                // closes HTTP/1 rather than exposing a successful changed source.
                Err(error) => assert!(
                    error.is_request() && !error.is_timeout() && !error.is_connect(),
                    "{error}"
                ),
            }
            changed.store(false, Ordering::SeqCst);
        }
        server.abort();
    }
    assert!(
        proxy
            .prepare_ios_playback(
                json!({"url":"https://user:secret@example.invalid/song","codec":"av3a"})
            )
            .await
            .is_err()
    );
}
