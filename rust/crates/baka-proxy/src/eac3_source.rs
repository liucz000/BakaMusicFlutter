//! Clear remote E-AC-3 MP4 playback through bounded native PCM workers.
use super::eac3::{Eac3Metadata, Eac3Reader};
use super::flac::{Chunk, RemoteReader};
use super::*;
use std::io::{self, Read, Seek, SeekFrom};
use symphonia::core::io::MediaSource;
use tokio::sync::{OnceCell, mpsc};

#[derive(Clone)]
pub(super) struct Layout {
    ready: Arc<OnceCell<Ready>>,
}
#[derive(Clone)]
struct Ready {
    headers: HeaderMap,
    source_total: u64,
    etag: Option<HeaderValue>,
    metadata: Eac3Metadata,
    header: Vec<u8>,
}
impl Ready {
    fn total(&self) -> u64 {
        self.header.len() as u64
            + self.metadata.sample_frames * u64::from(self.metadata.channels) * 4
    }
}

// Metadata decides whether discovery is warranted, never the actual codec.
// In particular AC-4/A-JOC sources retain their existing preparation policy.
fn candidate(source: &Value) -> bool {
    if source["playbackDecoder"]
        .as_str()
        .is_some_and(|s| s.starts_with("rust-eac3"))
        || apple::is_source(source)
    {
        return false;
    }
    let codecs = [
        &source["codec"],
        &source["audioCodec"],
        &source["audioInfo"]["codec"],
    ];
    let normalized: Vec<String> = codecs
        .iter()
        .filter_map(|v| v.as_str())
        .map(|v| v.to_ascii_lowercase().replace(['-', '_', ' ', '.'], ""))
        .collect();
    if normalized
        .iter()
        .any(|v| matches!(v.as_str(), "ac4" | "ajoc" | "ac4ajoc"))
    {
        return false;
    }
    if normalized
        .iter()
        .any(|v| matches!(v.as_str(), "eac3" | "ec3" | "eac3joc" | "ec3joc"))
    {
        return true;
    }
    [&source["quality"], &source["qualityId"], &source["format"]]
        .iter()
        .filter_map(|v| v.as_str())
        .any(|value| {
            let value = value.to_ascii_lowercase();
            matches!(
                value.as_str(),
                "dolby" | "dolby_768" | "dolbyeac3" | "eac3" | "ec-3" | "e-ac-3"
            ) || value
                .strip_prefix("dolbyd")
                .is_some_and(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
        })
}

// MP4 layout and initial access-unit discovery have an independent I/O budget.
// This cannot turn a malformed metadata table into a full-track startup read.
struct DiscoveryReader {
    inner: RemoteReader,
    remaining: usize,
}
impl Read for DiscoveryReader {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        if self.remaining == 0 && !out.is_empty() {
            return Err(io::Error::other("E-AC-3 discovery exceeds byte limit"));
        }
        let size = out.len().min(self.remaining);
        let count = self.inner.read(&mut out[..size])?;
        self.remaining -= count;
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

impl MediaProxy {
    /// Forced playback accepts only this proxy's E-AC-3 session, validates its
    /// first decoded layout and returns PCM without an encoded retry candidate.
    pub(super) async fn prepare_eac3_primary(&self, source: Value) -> Result<Value> {
        let owned = |value: &Value| {
            value["url"]
                .as_str()
                .and_then(|raw| Url::parse(raw).ok())
                .and_then(|url| self.alac_parent(&url))
                .filter(|session| matches!(&session.decoder, Decoder::Eac3(_)))
        };
        let prepared = if owned(&source).is_some() {
            source
        } else {
            self.prepare_eac3_playback(source).await?
        };
        let (candidate, session) = if let Some(session) = owned(&prepared) {
            (&prepared, session)
        } else {
            let candidate = &prepared["compatibilitySource"];
            let session = owned(candidate).ok_or("E-AC-3 native playback session unavailable")?;
            (candidate, session)
        };
        let session = materialize(self.shared.clone(), session).await?;
        let Decoder::Eac3(layout) = &session.decoder else {
            unreachable!("validated E-AC-3 session");
        };
        let metadata = &layout
            .ready
            .get()
            .ok_or("Missing E-AC-3 PCM layout")?
            .metadata;
        let mut primary = candidate.clone();
        primary
            .as_object_mut()
            .ok_or("Invalid media source")?
            .remove("compatibilitySource");
        for key in ["_playbackLease", "_applePlaybackLease"] {
            if let Some(lease) = prepared.get(key) {
                primary[key] = lease.clone();
            }
        }
        primary["playbackDecoder"] = serde_json::json!("rust-eac3-pcm");
        primary["audioInfo"] = serde_json::json!({
            "codec":"eac3", "decoder":"rust-eac3-pcm", "processing":"decode",
            "sampleRate":metadata.sample_rate, "sourceChannels":metadata.channels,
            "pcmChannels":metadata.channels, "pcmBits":32, "channelMask":metadata.channel_mask,
            "isJoc":metadata.is_joc, "layoutEvidence":"decoder-channel-mask",
            "outputVerified":false, "spatialOutput":"unverified"
        });
        Ok(primary)
    }

    /// Playback only: download resolution preserves original encoded bytes.
    pub async fn prepare_eac3_playback(&self, mut source: Value) -> Result<Value> {
        if !candidate(&source) || source["compatibilitySource"].is_object() {
            return Ok(source);
        }
        let Some(src) = source["url"].as_str().and_then(|raw| Url::parse(raw).ok()) else {
            return Ok(source);
        };
        if !matches!(src.scheme(), "http" | "https")
            || src.host_str().is_none()
            || !src.username().is_empty()
            || src.password().is_some()
        {
            return Ok(source);
        }
        let parent = if src.host_str() == Some("127.0.0.1") && src.port() == Some(self.port) {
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
                .filter(|e| e.touched.elapsed() < TTL || Arc::strong_count(&e.session) > 1)
                .filter(|e| {
                    matches!(
                        e.session.decoder,
                        Decoder::Original(_)
                            | Decoder::Qmc(_)
                            | Decoder::Cenc { .. }
                            | Decoder::Apple(_)
                    )
                })
                .map(|e| e.session.clone())
        } else {
            None
        };
        let Ok(headers) = source_headers(&source) else {
            return Ok(source);
        };
        let layout = Layout {
            ready: Arc::new(OnceCell::new()),
        };
        let session = Arc::new(Session {
            src,
            headers,
            total: 1,
            mime: "audio/wav",
            decoder: Decoder::Eac3(layout),
            policy: Mutex::new(None),
        });
        let mut fallback = source.clone();
        fallback
            .as_object_mut()
            .ok_or("Invalid media source")?
            .remove("compatibilitySource");
        fallback["playbackDecoder"] = serde_json::json!("rust-eac3-pcm");
        fallback["audioInfo"] = serde_json::json!({"codec":"eac3", "decoder":"rust-eac3-pcm",
            "processing":"decode", "outputVerified":false, "spatialOutput":"unverified"});
        if let Ok(fallback) = register(&self.shared, fallback, session, "wav", parent) {
            source["compatibilitySource"] = fallback;
        }
        Ok(source)
    }
}

/// Materialize on optional fallback requests or before forced PCM installation.
pub(super) async fn materialize(
    shared: Arc<Shared>,
    session: Arc<Session>,
) -> Result<Arc<Session>> {
    let Decoder::Eac3(pending) = &session.decoder else {
        return Ok(session);
    };
    let admission = session.admission()?;
    let prepare = async {
        pending
            .ready
            .get_or_try_init(|| async {
                let client = session.client(&shared.client);
                let mut headers = session.headers.clone();
                let (response, source_total, skip) =
                    upstream(&client, &session.src, &headers, 0, 0).await?;
                if response.status() != StatusCode::PARTIAL_CONTENT || skip != 0 {
                    return Err("E-AC-3 fallback requires HTTP Range".to_owned());
                }
                let etag = response.headers().get("etag").cloned().filter(|value| {
                    value
                        .to_str()
                        .is_ok_and(|s| s.len() >= 2 && s.starts_with('"') && s.ends_with('"'))
                });
                drop(response);
                if let Some(value) = &etag {
                    headers.insert("if-match", value.clone());
                }
                let policy = session
                    .policy
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .clone();
                let provisional = Arc::new(Session {
                    src: session.src.clone(),
                    headers: headers.clone(),
                    total: source_total,
                    mime: "application/octet-stream",
                    decoder: Decoder::Relay,
                    policy: Mutex::new(policy),
                });
                let permit = shared
                    .flac_workers
                    .clone()
                    .try_acquire_owned()
                    .map_err(|_| "PCM workers busy")?;
                let (sender, receiver) = mpsc::channel::<Chunk>(2);
                let shared = shared.clone();
                let runtime = tokio::runtime::Handle::current();
                let expected_etag = etag.clone();
                let (metadata, header) = tokio::task::spawn_blocking(move || {
                    let _permit = permit;
                    let mut remote =
                        RemoteReader::new(shared, provisional, runtime, sender, source_total);
                    remote.pin_etag(expected_etag);
                    let source = DiscoveryReader {
                        inner: remote,
                        remaining: MAX_LAYOUT as usize + 1024 * 1024,
                    };
                    let mut reader = Eac3Reader::open_media(Box::new(source))?;
                    let metadata = reader.metadata().clone();
                    let mut header = vec![0; 68];
                    if reader.read_at(0, &mut header)? != header.len() {
                        return Err(io::Error::other("Truncated E-AC-3 PCM header"));
                    }
                    Ok::<_, io::Error>((metadata, header))
                })
                .await
                .map_err(|_| "E-AC-3 discovery worker failed")?
                .map_err(|e| format!("E-AC-3: {e}"))?;
                drop(receiver);
                Ok::<_, String>(Ready {
                    headers,
                    source_total,
                    etag,
                    metadata,
                    header,
                })
            })
            .await
            .cloned()
    };
    let ready = match admission {
        Some(request) => request.run(prepare).await?,
        None => prepare.await?,
    };
    let policy = session
        .policy
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clone();
    Ok(Arc::new(Session {
        src: session.src.clone(),
        headers: ready.headers.clone(),
        total: ready.total(),
        mime: "audio/wav",
        decoder: Decoder::Eac3(pending.clone()),
        policy: Mutex::new(policy),
    }))
}

pub(super) async fn stream(
    shared: Arc<Shared>,
    session: Arc<Session>,
    layout: Layout,
    start: u64,
    end: u64,
) -> Result<Body> {
    let layout = layout
        .ready
        .get()
        .ok_or("E-AC-3 fallback layout not ready")?
        .clone();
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
        let result = (|| {
            let mut remote = RemoteReader::new(
                shared,
                session,
                runtime,
                sender.clone(),
                layout.source_total,
            );
            remote.pin_etag(layout.etag.clone());
            let mut reader = Eac3Reader::open_media(Box::new(remote))?;
            if reader.metadata() != &layout.metadata || reader.len() != layout.total() {
                return Err(io::Error::other("E-AC-3 source layout changed"));
            }
            let mut offset = start;
            while offset <= end {
                if sender.is_closed() {
                    return Err(io::Error::other("PCM request cancelled"));
                }
                let mut bytes = vec![0; (end - offset + 1).min(64 * 1024) as usize];
                let count = reader.read_at(offset, &mut bytes)?;
                if count == 0 {
                    return Err(io::Error::other("Truncated E-AC-3 PCM"));
                }
                bytes.truncate(count);
                sender
                    .blocking_send(Ok(Bytes::from(bytes)))
                    .map_err(|_| io::Error::other("PCM request cancelled"))?;
                offset += count as u64;
            }
            Ok::<_, io::Error>(())
        })();
        if let Err(error) = result {
            let _ = sender.blocking_send(Err(error));
        }
    });
    Ok(Body::from_stream(
        async_stream::stream! { while let Some(chunk) = receiver.recv().await { yield chunk; } },
    ))
}

#[cfg(test)]
mod tests;
