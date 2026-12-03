//! Shared original/remote ALAC transport over the existing seekable PCM reader.
use super::flac::{Chunk, RemoteReader};
use super::local_alac::AlacReader;
use super::*;
use std::io::{self, Read, Seek, SeekFrom};
use symphonia::core::io::MediaSource;
use tokio::sync::mpsc;

#[derive(Clone)]
pub(super) struct Layout {
    source_total: u64,
    etag: Option<HeaderValue>,
    header: Vec<u8>,
    total: u64,
    source_bits: u16,
}
struct DiscoveryReader {
    inner: RemoteReader,
    remaining: u64,
}
impl Read for DiscoveryReader {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        if self.remaining == 0 && !out.is_empty() {
            return Err(io::Error::other("ALAC discovery exceeds byte limit"));
        }
        let len = out.len().min(self.remaining as usize);
        let count = self.inner.read(&mut out[..len])?;
        self.remaining -= count as u64;
        Ok(count)
    }
}
impl Seek for DiscoveryReader {
    fn seek(&mut self, offset: SeekFrom) -> io::Result<u64> {
        self.inner.seek(offset)
    }
}
impl MediaSource for DiscoveryReader {
    fn is_seekable(&self) -> bool {
        true
    }
    fn byte_len(&self) -> Option<u64> {
        self.inner.byte_len()
    }
}
pub(super) fn inspect(
    reader: &mut AlacReader,
    source_total: u64,
    etag: Option<HeaderValue>,
) -> io::Result<Layout> {
    let mut header = vec![0; 44];
    if reader.read_at(0, &mut header)? != header.len() {
        return Err(io::Error::other("Truncated ALAC header"));
    }
    if &header[12..16] != b"fmt " {
        return Err(io::Error::other("Invalid ALAC WAV header"));
    }
    if u32::from_le_bytes(header[16..20].try_into().unwrap()) == 40 {
        header.resize(68, 0);
        if reader.read_at(0, &mut header)? != header.len() {
            return Err(io::Error::other("Truncated ALAC header"));
        }
    }
    Ok(Layout {
        source_total,
        etag,
        header,
        total: reader.len(),
        source_bits: reader.source_bits(),
    })
}
impl MediaProxy {
    pub(super) async fn prepare_alac_playback(
        &self,
        source: Value,
        pcm_primary: bool,
    ) -> Result<Value> {
        let declared = [
            &source["codec"],
            &source["audioCodec"],
            &source["audioInfo"]["codec"],
        ]
        .iter()
        .filter_map(|v| v.as_str())
        .any(|s| s.eq_ignore_ascii_case("alac"));
        // Apple virtual ALAC already uses this very reader through its guarded
        // virtual container; never wrap its PCM output in a second decoder.
        if !declared
            || source["playbackDecoder"] == "rust-alac-pcm"
            || source["audioInfo"]["decoder"] == "symphonia"
        {
            return Ok(source);
        }
        let src = Url::parse(source["url"].as_str().ok_or("Missing ALAC source URL")?)
            .map_err(|_| "Invalid ALAC source URL")?;
        if !matches!(src.scheme(), "http" | "https") {
            return Ok(source);
        }
        let mut headers = source_headers(&source)?;
        let (response, source_total, skip) = upstream(
            &self.shared.client,
            &src,
            &headers,
            0,
            super::flac::WINDOW - 1,
        )
        .await?;
        if response.status() != StatusCode::PARTIAL_CONTENT || skip != 0 {
            return Err("ALAC playback requires HTTP Range".into());
        }
        let etag = response.headers().get("etag").cloned().filter(|v| {
            v.to_str()
                .is_ok_and(|s| s.starts_with('"') && s.ends_with('"') && s.len() >= 2)
        });
        if let Some(etag) = &etag {
            headers.insert("if-match", etag.clone());
        }
        let parent = self.alac_parent(&src);
        let provisional = Arc::new(Session {
            src: src.clone(),
            headers: headers.clone(),
            total: source_total,
            mime: "audio/mp4",
            decoder: Decoder::Relay,
            policy: Mutex::new(None),
        });
        let permit = self
            .shared
            .flac_workers
            .clone()
            .try_acquire_owned()
            .map_err(|_| "PCM workers busy")?;
        let (sender, receiver) = mpsc::channel::<Chunk>(2);
        let shared = self.shared.clone();
        let runtime = tokio::runtime::Handle::current();
        let expected_etag = etag.clone();
        let layout = tokio::task::spawn_blocking(move || {
            let _permit = permit;
            let mut remote = RemoteReader::new(shared, provisional, runtime, sender, source_total);
            remote.pin_etag(expected_etag);
            remote.reuse_initial_response(response);
            let input = DiscoveryReader {
                inner: remote,
                remaining: MAX_LAYOUT,
            };
            let Some(mut reader) = AlacReader::open_media(Box::new(input), false)? else {
                return Ok(None);
            };
            inspect(&mut reader, source_total, etag).map(Some)
        })
        .await
        .map_err(|_| "ALAC discovery worker failed")?
        .map_err(|e: io::Error| format!("ALAC: {e}"))?;
        drop(receiver);
        let Some(layout) = layout else {
            return Ok(source);
        };
        self.prepare_alac_layout(source, src, headers, layout, pcm_primary, parent)
    }

    pub(super) fn alac_parent(&self, src: &Url) -> Option<Arc<Session>> {
        if src.host_str() != Some("127.0.0.1") || src.port() != Some(self.port) {
            return None;
        }
        let token = src
            .path()
            .strip_prefix("/stream/")
            .and_then(|p| p.split('.').next());
        let sessions = self
            .shared
            .sessions
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        token
            .and_then(|t| sessions.get(t))
            .map(|e| e.session.clone())
    }

    pub(super) fn prepare_alac_layout(
        &self,
        mut source: Value,
        src: Url,
        mut headers: HeaderMap,
        layout: Layout,
        pcm_primary: bool,
        parent: Option<Arc<Session>>,
    ) -> Result<Value> {
        if source["playbackDecoder"] == "rust-alac-pcm"
            || source["audioInfo"]["decoder"] == "symphonia"
        {
            return Ok(source);
        }
        if let Some(etag) = &layout.etag {
            headers.insert("if-match", etag.clone());
        }
        let header = &layout.header;
        let channels = u16::from_le_bytes(header[22..24].try_into().unwrap());
        let rate = u32::from_le_bytes(header[24..28].try_into().unwrap());
        let bits = u16::from_le_bytes(header[34..36].try_into().unwrap());
        let mut encoded = source.clone();
        source["audioInfo"] = serde_json::json!({"codec":"alac", "decoder":"rust-alac-pcm",
            "sourceChannels":channels, "sampleRate":rate, "sourceBits":layout.source_bits,
            "pcmChannels":channels, "pcmBits":bits, "processing":"decode",
            "layoutEvidence":"codec-default", "outputVerified":false, "spatialOutput":"unverified"});
        let session = Arc::new(Session {
            src,
            headers,
            total: layout.total,
            mime: "audio/wav",
            decoder: Decoder::Alac(layout),
            policy: Mutex::new(None),
        });
        let mut prepared = register(&self.shared, source, session, "wav", parent)?;
        prepared["playbackDecoder"] = serde_json::json!("rust-alac-pcm");
        if pcm_primary {
            Ok(prepared)
        } else {
            encoded["audioInfo"] = prepared["audioInfo"].clone();
            let info = encoded["audioInfo"]
                .as_object_mut()
                .ok_or("Invalid ALAC audio metadata")?;
            info.insert("decoder".into(), serde_json::json!("platform"));
            info.insert("processing".into(), serde_json::json!("none"));
            info.remove("pcmChannels");
            info.remove("pcmBits");
            encoded["compatibilitySource"] = prepared;
            Ok(encoded)
        }
    }
}

pub(super) async fn stream(
    shared: Arc<Shared>,
    session: Arc<Session>,
    layout: Layout,
    start: u64,
    end: u64,
) -> Result<Body> {
    if end < layout.header.len() as u64 {
        return Ok(Body::from(
            layout.header[start as usize..=end as usize].to_vec(),
        ));
    }
    let permit = shared
        .flac_workers
        .clone()
        .try_acquire_owned()
        .map_err(|_| "PCM workers busy")?;
    let (sender, mut receiver) = mpsc::channel::<Chunk>(2);
    let runtime = tokio::runtime::Handle::current();
    tokio::task::spawn_blocking(move || {
        let _permit = permit;
        let mut remote = RemoteReader::new(
            shared,
            session,
            runtime,
            sender.clone(),
            layout.source_total,
        );
        remote.pin_etag(layout.etag.clone());
        let result = (|| {
            let mut reader = AlacReader::open_media(Box::new(remote), false)?
                .ok_or_else(|| io::Error::other("ALAC source changed codec"))?;
            let actual = inspect(&mut reader, layout.source_total, layout.etag.clone())?;
            if actual.total != layout.total
                || actual.header != layout.header
                || actual.source_bits != layout.source_bits
            {
                return Err(io::Error::other("ALAC source layout changed"));
            }
            let mut position = start;
            while position <= end {
                if sender.is_closed() {
                    return Err(io::Error::other("PCM request cancelled"));
                }
                let mut bytes = vec![0; (end - position + 1).min(64 * 1024) as usize];
                let n = reader.read_at(position, &mut bytes)?;
                if n == 0 {
                    return Err(io::Error::other("Truncated ALAC PCM"));
                }
                bytes.truncate(n);
                position += n as u64;
                sender
                    .blocking_send(Ok(Bytes::from(bytes)))
                    .map_err(|_| io::Error::other("PCM request cancelled"))?;
            }
            Ok(())
        })();
        if let Err(error) = result {
            let _ = sender.blocking_send(Err(error));
        }
    });
    Ok(Body::from_stream(async_stream::stream! {
        while let Some(chunk) = receiver.recv().await { yield chunk; }
    }))
}
