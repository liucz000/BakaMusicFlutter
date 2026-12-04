//! Bounded codec discovery shared by every finite MP4 playback source.
use super::flac::{Chunk, RemoteReader};
use super::*;
use std::io::{self, Read, Seek, SeekFrom};
use symphonia::core::{
    codecs::audio::well_known::{CODEC_ID_ALAC, CODEC_ID_EAC3},
    common::Limit,
    formats::{
        FormatOptions,
        probe::{Hint, Probe},
    },
    io::{MediaSource, MediaSourceStream},
    meta::MetadataOptions,
};
use tokio::sync::mpsc;

pub(super) enum Codec {
    Dtsx,
    Alac(super::alac::Layout),
    Eac3,
    Av3a,
}

#[cfg(test)]
impl Codec {
    fn name(&self) -> &'static str {
        match self {
            Self::Dtsx => "dtsx",
            Self::Alac(_) => "alac",
            Self::Eac3 => "eac3",
            Self::Av3a => "av3a",
        }
    }
}

struct BoundedReader {
    inner: RemoteReader,
    remaining: u64,
}
impl Read for BoundedReader {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        if self.remaining == 0 && !out.is_empty() {
            return Err(io::Error::other("MP4 discovery exceeds byte limit"));
        }
        let len = out.len().min(self.remaining as usize);
        let n = self.inner.read(&mut out[..len])?;
        self.remaining -= n as u64;
        Ok(n)
    }
}
impl Seek for BoundedReader {
    fn seek(&mut self, offset: SeekFrom) -> io::Result<u64> {
        self.inner.seek(offset)
    }
}
impl MediaSource for BoundedReader {
    fn is_seekable(&self) -> bool {
        true
    }
    fn byte_len(&self) -> Option<u64> {
        self.inner.byte_len()
    }
}

pub(super) async fn mp4_codec(
    shared: Arc<Shared>,
    src: Url,
    mut headers: HeaderMap,
    total: u64,
    discover_av3a: bool,
) -> Result<Option<Codec>> {
    let permit = shared
        .flac_workers
        .clone()
        .try_acquire_owned()
        .map_err(|_| "PCM discovery workers busy")?;
    // Keep the validated first response unread until a fresh offset-zero reader
    // owns it. Initial network failures remain optional discovery failures.
    let Ok(Ok((response, source_total, skip))) = tokio::time::timeout(
        Duration::from_secs(15),
        upstream(&shared.client, &src, &headers, 0, super::flac::WINDOW - 1),
    )
    .await
    else {
        return Ok(None);
    };
    if source_total != total || skip != 0 {
        return Ok(None);
    }
    let range_admitted = response.status() == StatusCode::PARTIAL_CONTENT;
    let etag = response.headers().get("etag").cloned().filter(|v| {
        v.to_str()
            .is_ok_and(|s| s.starts_with('"') && s.ends_with('"') && s.len() >= 2)
    });
    if let Some(etag) = &etag {
        headers.insert("if-match", etag.clone());
    }
    let session = Arc::new(Session {
        src,
        headers,
        total,
        decoder: Decoder::Relay,
        mime: "audio/mp4",
        policy: Mutex::new(None),
    });
    let runtime = tokio::runtime::Handle::current();
    let (sender, receiver) = mpsc::channel::<Chunk>(2);
    let codec = tokio::task::spawn_blocking(move || {
        let _permit = permit;
        let mut remote = RemoteReader::new(
            shared.clone(),
            session.clone(),
            runtime.clone(),
            sender.clone(),
            total,
        );
        remote.pin_etag(etag.clone());
        remote.reuse_initial_response(response);
        remote.retain_prefix();
        let mut reader = BoundedReader {
            inner: remote,
            remaining: MAX_LAYOUT,
        };
        if discover_av3a {
            if super::av3a::is_av3a(&mut reader, total).unwrap_or(false) {
                return Ok(Some(Codec::Av3a));
            }
            if reader.seek(SeekFrom::Start(0)).is_err() {
                return Ok(None);
            }
            reader.remaining = MAX_LAYOUT;
        }
        if baka_dtsx_container::Mp4Index::read(&mut reader, Default::default()).is_ok() {
            return Ok(Some(Codec::Dtsx));
        }
        if reader.seek(SeekFrom::Start(0)).is_err() {
            return Ok(None);
        }
        reader.remaining = MAX_LAYOUT;
        identify(reader, total, etag, range_admitted)
    })
    .await
    .map_err(|_| "MP4 discovery worker failed")?;
    drop(receiver);
    codec
}

fn identify(
    reader: BoundedReader,
    total: u64,
    etag: Option<HeaderValue>,
    range_admitted: bool,
) -> Result<Option<Codec>> {
    let mut probe = Probe::default();
    probe.register_format::<symphonia::default::formats::IsoMp4Reader>();
    let mut hint = Hint::new();
    hint.with_extension("m4a");
    let Ok(format) = probe.probe(
        &hint,
        MediaSourceStream::new(Box::new(reader), Default::default()),
        FormatOptions::default(),
        MetadataOptions::default()
            .limit_tag_bytes(Limit::Maximum(64 * 1024))
            .limit_visual_bytes(Limit::Maximum(0)),
    ) else {
        return Ok(None);
    };
    for track in format.tracks() {
        let Some(params) = track.codec_params.as_ref().and_then(|p| p.audio()) else {
            continue;
        };
        if params.codec == CODEC_ID_ALAC {
            if !range_admitted {
                return Err("ALAC playback requires HTTP Range".into());
            }
            let mut reader = super::local_alac::AlacReader::from_format(format, false)
                .map_err(|e| format!("ALAC: {e}"))?
                .ok_or("ALAC source changed codec")?;
            return super::alac::inspect(&mut reader, total, etag)
                .map(|layout| Some(Codec::Alac(layout)))
                .map_err(|e| format!("ALAC: {e}"));
        }
        if params.codec == CODEC_ID_EAC3 {
            return Ok(Some(Codec::Eac3));
        }
    }
    Ok(None)
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::{extract::State, routing::get};
    use std::sync::atomic::{AtomicUsize, Ordering};

    #[derive(Clone)]
    struct Origin {
        bytes: Arc<Vec<u8>>,
        requests: Arc<AtomicUsize>,
        bytes_requested: Arc<AtomicUsize>,
        first_chunk_gate: Option<Arc<tokio::sync::Notify>>,
    }

    async fn serve(State(origin): State<Origin>, headers: HeaderMap) -> Response {
        let range = headers["range"]
            .to_str()
            .unwrap()
            .strip_prefix("bytes=")
            .unwrap();
        let (start, end) = range.split_once('-').unwrap();
        let start = start.parse::<usize>().unwrap();
        let end = end.parse::<usize>().unwrap().min(origin.bytes.len() - 1);
        origin.requests.fetch_add(1, Ordering::SeqCst);
        origin
            .bytes_requested
            .fetch_add(end - start + 1, Ordering::SeqCst);
        let body = if start == 0 {
            if let Some(gate) = origin.first_chunk_gate {
                let bytes = origin.bytes.clone();
                Body::from_stream(async_stream::stream! {
                    yield Ok::<_, io::Error>(Bytes::copy_from_slice(&bytes[..64]));
                    gate.notified().await;
                    yield Ok::<_, io::Error>(Bytes::copy_from_slice(&bytes[64..=end]));
                })
            } else {
                Body::from(origin.bytes[start..=end].to_vec())
            }
        } else {
            Body::from(origin.bytes[start..=end].to_vec())
        };
        Response::builder()
            .status(206)
            .header("content-length", end - start + 1)
            .header(
                "content-range",
                format!("bytes {start}-{end}/{}", origin.bytes.len()),
            )
            .body(body)
            .unwrap()
    }

    // Unoptimized-reader comparator: independent parsers, with prefix retention
    // disabled. ALAC layout validation still uses the shared constructor.
    async fn baseline(shared: Arc<Shared>, src: Url, total: u64) -> Option<&'static str> {
        let runtime = tokio::runtime::Handle::current();
        let (sender, _receiver) = mpsc::channel(2);
        tokio::task::spawn_blocking(move || {
            let session = Arc::new(Session {
                src,
                headers: HeaderMap::new(),
                total,
                decoder: Decoder::Relay,
                mime: "audio/mp4",
                policy: Mutex::new(None),
            });
            let reader = || BoundedReader {
                inner: RemoteReader::new(
                    shared.clone(),
                    session.clone(),
                    runtime.clone(),
                    sender.clone(),
                    total,
                ),
                remaining: MAX_LAYOUT,
            };
            if baka_dtsx_container::Mp4Index::read(&mut reader(), Default::default()).is_ok() {
                Some("dtsx")
            } else {
                identify(reader(), total, None, true)
                    .ok()
                    .flatten()
                    .map(|codec| codec.name())
            }
        })
        .await
        .unwrap()
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn retained_probe_prefix_reduces_requests_without_extra_requested_bytes() {
        let proxy = MediaProxy::start().await.unwrap();
        for (name, bytes, expected) in [
            (
                "alac16",
                include_bytes!("../tests/fixtures/alac/tone16.m4a").as_slice(),
                Some("alac"),
            ),
            (
                "alac24",
                include_bytes!("../tests/fixtures/alac/tone24.m4a").as_slice(),
                Some("alac"),
            ),
            (
                "aac",
                include_bytes!("../tests/fixtures/alac/tone-aac.m4a").as_slice(),
                None,
            ),
            (
                "eac3",
                include_bytes!("../tests/fixtures/alac/tone-eac3.m4a").as_slice(),
                Some("eac3"),
            ),
        ] {
            let total = bytes.len() as u64;
            let origin = Origin {
                bytes: Arc::new(bytes.to_vec()),
                requests: Arc::new(AtomicUsize::new(0)),
                bytes_requested: Arc::new(AtomicUsize::new(0)),
                first_chunk_gate: None,
            };
            let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
            let url =
                Url::parse(&format!("http://{}/media", listener.local_addr().unwrap())).unwrap();
            let app = Router::new()
                .route("/media", get(serve))
                .with_state(origin.clone());
            let server = tokio::spawn(async move {
                axum::serve(listener, app).await.unwrap();
            });
            assert_eq!(
                baseline(proxy.shared.clone(), url.clone(), total).await,
                expected
            );
            let before = origin.requests.swap(0, Ordering::SeqCst);
            let bytes_before = origin.bytes_requested.swap(0, Ordering::SeqCst);
            assert_eq!(
                mp4_codec(proxy.shared.clone(), url, HeaderMap::new(), total, false)
                    .await
                    .unwrap()
                    .map(|codec| codec.name()),
                expected
            );
            let after = origin.requests.load(Ordering::SeqCst);
            let bytes_after = origin.bytes_requested.load(Ordering::SeqCst);
            eprintln!(
                "{name}: requests {before}->{after}, requested bytes {bytes_before}->{bytes_after}"
            );
            assert!(after < before, "{name}: {before}->{after}");
            assert!(
                bytes_after <= bytes_before,
                "{name}: {bytes_before}->{bytes_after}"
            );
            server.abort();
        }
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn retained_prefix_resumes_partial_body_and_observes_budget_and_cancellation() {
        let proxy = MediaProxy::start().await.unwrap();
        let gate = Arc::new(tokio::sync::Notify::new());
        let bytes = Arc::new((0..4096).map(|n| (n % 251) as u8).collect::<Vec<_>>());
        let origin = Origin {
            bytes: bytes.clone(),
            requests: Arc::new(AtomicUsize::new(0)),
            bytes_requested: Arc::new(AtomicUsize::new(0)),
            first_chunk_gate: Some(gate.clone()),
        };
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let src = Url::parse(&format!("http://{}/media", listener.local_addr().unwrap())).unwrap();
        let app = Router::new()
            .route("/media", get(serve))
            .with_state(origin.clone());
        let server = tokio::spawn(async move {
            axum::serve(listener, app).await.unwrap();
        });
        let runtime = tokio::runtime::Handle::current();
        let shared = proxy.shared.clone();
        tokio::time::timeout(
            Duration::from_secs(10),
            tokio::task::spawn_blocking(move || {
                let (sender, receiver) = mpsc::channel(2);
                let session = Arc::new(Session {
                    src,
                    headers: HeaderMap::new(),
                    total: bytes.len() as u64,
                    decoder: Decoder::Relay,
                    mime: "audio/mp4",
                    policy: Mutex::new(None),
                });
                let mut inner = RemoteReader::new(
                    shared.clone(),
                    session.clone(),
                    runtime.clone(),
                    sender,
                    bytes.len() as u64,
                );
                inner.retain_prefix();
                let mut reader = BoundedReader {
                    inner,
                    remaining: 8,
                };
                let mut out = [0; 8];
                reader.read_exact(&mut out).unwrap();
                assert_eq!(&out, &bytes[..8]);
                assert!(
                    reader
                        .read(&mut out)
                        .unwrap_err()
                        .to_string()
                        .contains("byte limit")
                );
                reader.remaining = MAX_LAYOUT;
                reader.seek(SeekFrom::Start(3000)).unwrap();
                reader.read_exact(&mut out).unwrap();
                assert_eq!(&out, &bytes[3000..3008]);
                reader.seek(SeekFrom::Start(0)).unwrap();
                reader.read_exact(&mut out).unwrap();
                assert_eq!(&out, &bytes[..8]);
                gate.notify_one();
                reader.seek(SeekFrom::Start(64)).unwrap();
                reader.read_exact(&mut out).unwrap();
                assert_eq!(&out, &bytes[64..72]);
                assert_eq!(origin.requests.load(Ordering::SeqCst), 2);
                reader.seek(SeekFrom::Start(3000)).unwrap();
                reader.read_exact(&mut out).unwrap();
                assert_eq!(&out, &bytes[3000..3008]);
                reader.seek(SeekFrom::End(0)).unwrap();
                assert_eq!(reader.read(&mut out).unwrap(), 0);
                reader.seek(SeekFrom::Start(0)).unwrap();
                reader.read_exact(&mut out).unwrap();
                assert_eq!(&out, &bytes[..8]);
                drop(receiver);
                assert!(
                    reader
                        .read(&mut out)
                        .unwrap_err()
                        .to_string()
                        .contains("cancelled")
                );
                // Retire a second reader while its initial response is parked
                // and still blocked at the origin, before replaying cached data.
                let (sender, receiver) = mpsc::channel(2);
                let mut pending =
                    RemoteReader::new(shared, session, runtime, sender, bytes.len() as u64);
                pending.retain_prefix();
                pending.read_exact(&mut out).unwrap();
                pending.seek(SeekFrom::Start(3000)).unwrap();
                pending.read_exact(&mut out).unwrap();
                pending.seek(SeekFrom::Start(0)).unwrap();
                drop(receiver);
                assert!(
                    pending
                        .read(&mut out)
                        .unwrap_err()
                        .to_string()
                        .contains("cancelled")
                );
            }),
        )
        .await
        .unwrap()
        .unwrap();
        server.abort();
    }
}
