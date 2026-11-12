//! Original DTS UHD MP4 to a seekable virtual float WAV; no music/PCM file copy.
use super::*;
use baka_dtsx_container::{Mp4Index, Options, PcmTimeline};
use baka_dtsx_stream::{Cancellation, CertifiedSeekOptions, Mp4Stream, Pull, StreamOptions};
use std::{
    io::{self, Read, Seek},
    time::SystemTime,
};
use tokio::sync::mpsc;

type Chunk = io::Result<Bytes>;
const HEADER: u64 = 44;
const ALIGN: u64 = 8;

#[derive(Clone)]
pub(super) struct Layout {
    source_total: u64,
    modified: Option<SystemTime>,
    etag: Option<HeaderValue>,
    ticket: baka_original_io::scope::Ticket,
    frames: u64,
    header: Vec<u8>,
}
impl Layout {
    fn total(&self) -> u64 {
        HEADER + self.frames * ALIGN
    }
}

fn header(frames: u64) -> io::Result<Vec<u8>> {
    let bytes = frames
        .checked_mul(ALIGN)
        .filter(|n| *n <= u64::from(u32::MAX) - 36)
        .ok_or_else(|| io::Error::other("DTS PCM exceeds RIFF size limit"))? as u32;
    let mut out = Vec::with_capacity(44);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&(bytes + 36).to_le_bytes());
    out.extend_from_slice(b"WAVEfmt ");
    out.extend_from_slice(&16u32.to_le_bytes());
    out.extend_from_slice(&3u16.to_le_bytes());
    out.extend_from_slice(&2u16.to_le_bytes());
    out.extend_from_slice(&48000u32.to_le_bytes());
    out.extend_from_slice(&384000u32.to_le_bytes());
    out.extend_from_slice(&8u16.to_le_bytes());
    out.extend_from_slice(&32u16.to_le_bytes());
    out.extend_from_slice(b"data");
    out.extend_from_slice(&bytes.to_le_bytes());
    Ok(out)
}

fn inspect(reader: &mut impl ReadSeek) -> io::Result<(u64, u16)> {
    let index = Mp4Index::read(reader, Options::default()).map_err(io::Error::other)?;
    Ok((
        PcmTimeline::from_index(&index)
            .map_err(io::Error::other)?
            .sample_frames(),
        index.channels,
    ))
}
trait ReadSeek: Read + Seek {}
impl<T: Read + Seek> ReadSeek for T {}

impl MediaProxy {
    /// Call after source decryption, only for a requested DTS source. The real
    /// container validates the format; an unsupported/other-format URL fails.
    pub async fn prepare_dtsx_playback(&self, mut source: Value) -> Result<Value> {
        let src = Url::parse(source["url"].as_str().ok_or("Missing DTS URL")?)
            .map_err(|_| "Invalid DTS URL")?;
        if !matches!(src.scheme(), "file" | "http" | "https")
            || !src.username().is_empty()
            || src.password().is_some()
        {
            return Err("Invalid DTS source".into());
        }
        // Only this proxy's registered decryption sessions have native ownership.
        // An arbitrary loopback URL still needs the external entity validator.
        let parent = if src.scheme() == "http"
            && src.host_str() == Some("127.0.0.1")
            && src.port() == Some(self.port)
        {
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
                .filter(|e| matches!(e.session.decoder, Decoder::Qmc(_) | Decoder::Cenc { .. }))
                .map(|e| e.session.clone())
        } else {
            None
        };
        let mut headers = source_headers(&source)?;
        let ticket = src
            .to_file_path()
            .ok()
            .map(|p| baka_original_io::scope::ticket(&p))
            .unwrap_or_default();
        let scope = ticket
            .acquire()
            .map_err(|_| "Original directory unavailable")?;
        let permit = self
            .shared
            .flac_workers
            .clone()
            .try_acquire_owned()
            .map_err(|_| "PCM workers busy")?;
        let (sender, _receiver) = mpsc::channel::<Chunk>(2);
        let shared = self.shared.clone();
        let runtime = tokio::runtime::Handle::current();
        let (source_total, modified, etag, (frames, source_channels)) = if src.scheme() == "file" {
            let path = src.to_file_path().map_err(|_| "Invalid DTS file URL")?;
            tokio::task::spawn_blocking(move || {
                let _permit = permit;
                let _scope = scope;
                baka_original_io::with_read_cancellable(
                    &path,
                    move || sender.is_closed(),
                    |actual| {
                        let mut file = std::fs::File::open(actual)?;
                        let meta = file.metadata()?;
                        if meta.len() == 0 || meta.len() > MAX_MEDIA {
                            return Err(io::Error::other("Invalid DTS file length"));
                        }
                        Ok((meta.len(), meta.modified().ok(), None, inspect(&mut file)?))
                    },
                )
                .map_err(|e| e.to_string())
            })
            .await
            .map_err(|_| "DTS index worker failed")??
        } else {
            let (response, total, skip) =
                upstream(&self.shared.client, &src, &headers, 0, 0).await?;
            if skip != 0 || response.status() != StatusCode::PARTIAL_CONTENT {
                return Err("DTS source requires Range".into());
            }
            if parent.as_ref().is_some_and(|p| p.total != total) {
                return Err("DTS decryption session length changed".into());
            }
            let etag = response.headers().get("etag").cloned().filter(|v| {
                v.to_str()
                    .is_ok_and(|s| s.len() >= 2 && s.starts_with('"') && s.ends_with('"'))
            });
            if parent.is_none() && etag.is_none() {
                return Err("DTS source requires a strong ETag".into());
            }
            if let Some(etag) = &etag {
                headers.insert("if-match", etag.clone());
            }
            let provisional = Arc::new(Session {
                src: src.clone(),
                headers: headers.clone(),
                decoder: Decoder::Relay,
                total,
                mime: "application/octet-stream",
                policy: Mutex::new(None),
            });
            let expected = etag.clone();
            let frames = tokio::task::spawn_blocking(move || {
                let _permit = permit;
                let _scope = scope;
                let mut reader =
                    flac::RemoteReader::new(shared, provisional, runtime, sender, total);
                reader.pin_etag(expected);
                inspect(&mut reader).map_err(|e| e.to_string())
            })
            .await
            .map_err(|_| "DTS index worker failed")??;
            (total, None, etag, frames)
        };
        let layout = Layout {
            source_total,
            modified,
            etag,
            ticket,
            frames,
            header: header(frames).map_err(|e| e.to_string())?,
        };
        let session = Arc::new(Session {
            src,
            headers,
            total: layout.total(),
            decoder: Decoder::Dtsx(layout),
            mime: "audio/wav",
            policy: Mutex::new(None),
        });
        source
            .as_object_mut()
            .ok_or("Invalid DTS source")?
            .remove("compatibilitySource");
        source["playbackDecoder"] = serde_json::json!("baka-dtsx-rust");
        source["audioInfo"] = serde_json::json!({"codec":"dtsx", "decoder":"baka-dtsx-rust", "processing":"decode",
            "pcmBits":32,"sampleRate":48000,"sourceChannels":source_channels,"pcmChannels":2,"outputVerified":false,"spatialOutput":"stereo-downmix"});
        register(&self.shared, source, session, "wav", parent)
    }
}

struct CancelWatch(tokio::task::JoinHandle<()>);
impl Drop for CancelWatch {
    fn drop(&mut self) {
        self.0.abort();
    }
}

pub(super) async fn stream(
    shared: Arc<Shared>,
    session: Arc<Session>,
    layout: Layout,
    start: u64,
    end: u64,
) -> Result<Body> {
    if end < HEADER {
        return Ok(Body::from(
            layout.header[start as usize..=end as usize].to_vec(),
        ));
    }
    let scope = layout
        .ticket
        .acquire()
        .map_err(|_| "Original directory unavailable")?;
    let permit = shared
        .flac_workers
        .clone()
        .try_acquire_owned()
        .map_err(|_| "PCM workers busy")?;
    let (sender, mut receiver) = mpsc::channel::<Chunk>(2);
    let token = Cancellation::new();
    let stop = token.clone();
    let closed = sender.clone();
    let watch = CancelWatch(tokio::spawn(async move {
        closed.closed().await;
        stop.cancel();
    }));
    let runtime = tokio::runtime::Handle::current();
    tokio::task::spawn_blocking(move || {
        let _watch = watch;
        let _permit = permit;
        let _scope = scope;
        let result = if session.src.scheme() == "file" {
            session
                .src
                .to_file_path()
                .map_err(|_| io::Error::other("Invalid DTS file URL"))
                .and_then(|path| {
                    let cancelled = sender.clone();
                    baka_original_io::with_read_cancellable(
                        &path,
                        move || cancelled.is_closed(),
                        |actual| {
                            let file = std::fs::File::open(actual)?;
                            let meta = file.metadata()?;
                            if meta.len() != layout.source_total
                                || meta.modified().ok() != layout.modified
                            {
                                return Err(io::Error::other("DTS original changed"));
                            }
                            decode(file, &layout, start, end, &sender, token)
                        },
                    )
                })
        } else {
            let mut reader = flac::RemoteReader::new(
                shared,
                session,
                runtime,
                sender.clone(),
                layout.source_total,
            );
            reader.pin_etag(layout.etag.clone());
            decode(reader, &layout, start, end, &sender, token)
        };
        if let Err(error) = result {
            let _ = sender.blocking_send(Err(error));
        }
    });
    Ok(Body::from_stream(
        async_stream::stream! { while let Some(chunk) = receiver.recv().await { yield chunk; } },
    ))
}

fn decode<R: Read + Seek>(
    reader: R,
    layout: &Layout,
    start: u64,
    end: u64,
    sender: &mpsc::Sender<Chunk>,
    token: Cancellation,
) -> io::Result<()> {
    let send = |bytes: Vec<u8>| {
        sender
            .blocking_send(Ok(Bytes::from(bytes)))
            .map_err(|_| io::Error::other("DTS request cancelled"))
    };
    let mut stream = Mp4Stream::open(reader, StreamOptions::default(), token.clone())
        .map_err(io::Error::other)?;
    if stream.timeline().sample_frames() != layout.frames {
        return Err(io::Error::other("DTS timeline changed"));
    }
    stream
        .prepare_seek_to_sample(
            start.saturating_sub(HEADER) / ALIGN,
            CertifiedSeekOptions::default(),
        )
        .map_err(io::Error::other)?;
    if start < HEADER {
        send(layout.header[start as usize..].to_vec())?;
    }
    let mut pcm = [0.; 2048];
    let mut bytes = [0; 8192];
    loop {
        if token.is_cancelled() || sender.is_closed() {
            return Err(io::Error::other("DTS request cancelled"));
        }
        match stream.poll_into(&mut pcm).map_err(io::Error::other)? {
            Pull::Progress => {}
            Pull::End => return Err(io::Error::other("Truncated DTS PCM")),
            Pull::Samples {
                first_sample,
                frames,
            } => {
                let first = HEADER + first_sample * ALIGN;
                let last = first + frames as u64 * ALIGN;
                for (sample, bytes) in pcm[..frames * 2]
                    .iter()
                    .zip(bytes.as_chunks_mut::<4>().0.iter_mut())
                {
                    bytes.copy_from_slice(&sample.to_le_bytes());
                }
                let a = start.saturating_sub(first) as usize;
                let b = (end + 1).min(last).saturating_sub(first) as usize;
                if b > a {
                    send(bytes[a..b].to_vec())?;
                }
                if last > end {
                    return Ok(());
                }
            }
        }
    }
}
