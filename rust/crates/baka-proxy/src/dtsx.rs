//! Original DTS UHD MP4 to a seekable virtual float WAV; no music/PCM file copy.
use super::*;
use baka_dtsx_container::{Mp4Index, Options, PcmTimeline};
use baka_dtsx_stream::playback::{Delivery, Failure, OpenedSource, Playback, Sink, SourceIdentity};
use baka_dtsx_stream::{Cancellation, OutputLayout, StreamOptions};
use std::{
    io::{self, Read, Seek},
    time::SystemTime,
};
use tokio::sync::mpsc;

type Chunk = io::Result<Bytes>;

#[derive(Clone)]
pub(super) struct Layout {
    source_total: u64,
    modified: Option<SystemTime>,
    etag: Option<HeaderValue>,
    ticket: baka_original_io::scope::Ticket,
    frames: u64,
    output: OutputLayout,
    header: Vec<u8>,
}
impl Layout {
    fn total(&self) -> u64 {
        self.header_len() + self.frames * self.align()
    }
    fn header_len(&self) -> u64 {
        self.header.len() as u64
    }
    fn align(&self) -> u64 {
        self.output.channels() as u64 * 4
    }
}

fn header(frames: u64, output: OutputLayout) -> io::Result<Vec<u8>> {
    let channels = output.channels() as u16;
    let align = channels * 4;
    let header_len = 68;
    let bytes = frames
        .checked_mul(u64::from(align))
        .filter(|n| *n <= u64::from(u32::MAX) - (header_len - 8))
        .ok_or_else(|| io::Error::other("DTS PCM exceeds RIFF size limit"))? as u32;
    let mut out = Vec::with_capacity(header_len as usize);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&(bytes + (header_len - 8) as u32).to_le_bytes());
    out.extend_from_slice(b"WAVEfmt ");
    out.extend_from_slice(&40u32.to_le_bytes());
    out.extend_from_slice(&0xfffeu16.to_le_bytes());
    out.extend_from_slice(&channels.to_le_bytes());
    out.extend_from_slice(&48000u32.to_le_bytes());
    out.extend_from_slice(&(48000 * u32::from(align)).to_le_bytes());
    out.extend_from_slice(&align.to_le_bytes());
    out.extend_from_slice(&32u16.to_le_bytes());
    out.extend_from_slice(&22u16.to_le_bytes());
    out.extend_from_slice(&32u16.to_le_bytes());
    // Explicit platform adapter: Ls/Rs -> SL/SR; Lh/Rh/Lhr/Rhr ->
    // TFL/TFR/TBL/TBR. This preserves discrete channels, not exact DTS angles.
    // A zero mask would let the platform infer speaker positions from count alone.
    let mask = if output == OutputLayout::Surround51 {
        0x60fu32
    } else {
        0x2d60f
    };
    out.extend_from_slice(&mask.to_le_bytes());
    out.extend_from_slice(&[
        3, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71,
    ]);
    out.extend_from_slice(b"data");
    out.extend_from_slice(&bytes.to_le_bytes());
    Ok(out)
}

fn inspect(reader: &mut impl ReadSeek) -> io::Result<(u64, OutputLayout)> {
    let index = Mp4Index::read(reader, Options::default()).map_err(io::Error::other)?;
    let output = match (index.channels, index.config.channel_mask) {
        (6, 0x3f) => OutputLayout::Surround51,
        (10, 0x0180_a03f) => OutputLayout::Surround514,
        _ => return Err(io::Error::other("Unsupported DTS native channel layout")),
    };
    Ok((
        PcmTimeline::from_index(&index)
            .map_err(io::Error::other)?
            .sample_frames(),
        output,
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
        // Registered original/decryption sessions have native ownership.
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
                .filter(|e| {
                    matches!(
                        e.session.decoder,
                        Decoder::Original(_) | Decoder::Qmc(_) | Decoder::Cenc { .. }
                    )
                })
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
        let (source_total, modified, etag, (frames, output)) = if src.scheme() == "file" {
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
            output,
            header: header(frames, output).map_err(|e| e.to_string())?,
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
            "pcmBits":32,"sampleRate":48000,"sourceChannels":output.channels(),"pcmChannels":output.channels(),
            "pcmLayout":if output == OutputLayout::Surround51 {"5.1"} else {"5.1.4"},
            "pcmSpeakers":if output == OutputLayout::Surround51 {vec!["L","R","C","LFE1","Ls","Rs"]}
                else {vec!["L","R","C","LFE1","Ls","Rs","Lh","Rh","Lhr","Rhr"]},
            "mapping":"explicit-dts-to-wave",
            "platformSpeakers":if output == OutputLayout::Surround51 {vec!["FL","FR","FC","LFE","SL","SR"]}
                else {vec!["FL","FR","FC","LFE","SL","SR","TFL","TFR","TBL","TBR"]},
            "heightMapping":if output == OutputLayout::Surround514 {"dts-height-to-wave-top"} else {"none"},
            "outputVerified":false,"spatialOutput":"native-multichannel"});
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
    if end < layout.header_len() {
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

trait WorkerReader: Read + Seek + Send + 'static {
    fn bind_cancellation(&mut self, _token: Cancellation) {}
    fn received_bytes(&self) -> Option<Arc<std::sync::atomic::AtomicU64>> {
        None
    }
}
impl WorkerReader for std::fs::File {}
impl WorkerReader for flac::RemoteReader {
    fn bind_cancellation(&mut self, token: Cancellation) {
        self.pin_cancellation(token);
    }
    fn received_bytes(&self) -> Option<Arc<std::sync::atomic::AtomicU64>> {
        Some(flac::RemoteReader::received_bytes(self))
    }
}

/// One staged PCM chunk. Blocking HTTP delivery runs outside the worker's
/// publication gate; Media3 backpressure bounds both decoding and source reads.
struct RangeSink {
    start: u64,
    end: u64,
    header_len: u64,
    output: OutputLayout,
    pending: Option<Bytes>,
    complete: bool,
}
impl Sink for RangeSink {
    type Error = io::Error;
    fn reset(&mut self, _generation: u64) -> io::Result<()> {
        self.pending = None;
        Ok(())
    }
    fn set_paused(&mut self, _paused: bool) -> io::Result<()> {
        Ok(())
    }
    fn configure(&mut self, layout: OutputLayout, rate: u32) -> io::Result<bool> {
        Ok(layout == self.output && rate == 48000)
    }
    fn write(&mut self, first_sample: u64, pcm: &[f32]) -> io::Result<usize> {
        if self.pending.is_some() || self.complete {
            return Ok(0);
        }
        let channels = self.output.channels();
        let frames = pcm.len() / channels;
        let first = self.header_len + first_sample * channels as u64 * 4;
        let last = first + pcm.len() as u64 * 4;
        let a = self.start.saturating_sub(first) as usize;
        let b = (self.end + 1).min(last).saturating_sub(first) as usize;
        if b > a {
            let mut bytes = Vec::with_capacity(pcm.len() * 4);
            bytes.extend(pcm.iter().flat_map(|sample| sample.to_le_bytes()));
            self.pending = Some(Bytes::from(bytes).slice(a..b));
        }
        self.complete = last > self.end;
        Ok(frames)
    }
}

fn decode<R: WorkerReader>(
    reader: R,
    layout: &Layout,
    start: u64,
    end: u64,
    sender: &mpsc::Sender<Chunk>,
    token: Cancellation,
) -> io::Result<()> {
    let started = std::time::Instant::now();
    let received_bytes = reader.received_bytes();
    let mut reported_first_pcm = false;
    let send = |bytes: Vec<u8>| {
        sender
            .blocking_send(Ok(Bytes::from(bytes)))
            .map_err(|_| io::Error::other("DTS request cancelled"))
    };
    let header_len = layout.header_len();
    let align = layout.align();
    let mut playback = Playback::new(baka_dtsx_stream::playback::Options {
        stream: StreamOptions {
            output_layout: layout.output,
            ..StreamOptions::default()
        },
        ..Default::default()
    })
    .map_err(io::Error::other)?;
    let control = playback.control();
    // This request transfers its already validated reader exactly once. It
    // never reopens a URL under a weaker identity after an interruption.
    let identity = SourceIdentity::new(
        format!(
            "{}:{:?}:{:?}",
            layout.source_total, layout.modified, layout.etag
        )
        .as_bytes(),
    )
    .map_err(io::Error::other)?;
    let mut reader = Some(reader);
    control
        .select(
            Box::new(move |cancellation| {
                let mut reader = reader.take().ok_or(Failure::Open)?;
                reader.bind_cancellation(cancellation);
                Ok(OpenedSource::new(reader, identity.clone()))
            }),
            start.saturating_sub(header_len) / align,
        )
        .map_err(io::Error::other)?;
    control.set_paused(false).map_err(io::Error::other)?;
    if start < header_len {
        send(layout.header[start as usize..].to_vec())?;
    }
    let mut sink = RangeSink {
        start,
        end,
        header_len,
        output: layout.output,
        pending: None,
        complete: false,
    };
    loop {
        if token.is_cancelled() || sender.is_closed() {
            return Err(io::Error::other("DTS request cancelled"));
        }
        let snapshot = control.snapshot();
        if snapshot
            .sample_frames
            .is_some_and(|frames| frames != layout.frames)
        {
            return Err(io::Error::other("DTS timeline changed"));
        }
        match playback.output().pump(&mut sink) {
            Delivery::Samples(_) => {
                if let Some(bytes) = sink.pending.take() {
                    sender
                        .blocking_send(Ok(bytes))
                        .map_err(|_| io::Error::other("DTS request cancelled"))?;
                    if !reported_first_pcm {
                        reported_first_pcm = true;
                        baka_logging::record("INFO", "playback", "DtsWorker", "First PCM delivered", &serde_json::json!({
                            "ms": started.elapsed().as_millis(),
                            "sourceBytes": received_bytes.as_ref().map(|n| n.load(std::sync::atomic::Ordering::Relaxed)),
                            "sourceTotal": layout.source_total,
                            "targetSample": start.saturating_sub(header_len) / align,
                            "channels": layout.output.channels(),
                        }).to_string());
                    }
                }
                if sink.complete {
                    return Ok(());
                }
            }
            Delivery::Idle | Delivery::Paused => std::thread::sleep(Duration::from_millis(2)),
            Delivery::End => return Err(io::Error::other("Truncated DTS PCM")),
            Delivery::Failed(error) => return Err(io::Error::other(error)),
            Delivery::Closed => return Err(io::Error::other("DTS worker closed")),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn worker_drop_cancels_in_flight_range_while_pcm_receiver_remains_open() {
        use axum::{Router, routing::get};
        let entered = Arc::new(tokio::sync::Notify::new());
        let notify = entered.clone();
        let router = Router::new().route(
            "/source",
            get(move || {
                let notify = notify.clone();
                async move {
                    notify.notify_one();
                    std::future::pending::<&'static str>().await
                }
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = Url::parse(&format!("http://{}/source", listener.local_addr().unwrap())).unwrap();
        let server = tokio::spawn(async move {
            axum::serve(listener, router).await.unwrap();
        });
        let proxy = MediaProxy::start().await.unwrap();
        // Rapid switches must cancel worker I/O, independently of the HTTP body
        // receiver and the ordinary 15-second network timeout.
        for _ in 0..20 {
            let mut playback = Playback::new(Default::default()).unwrap();
            let control = playback.control();
            let (sender, receiver) = mpsc::channel::<Chunk>(2);
            let shared = proxy.shared.clone();
            let runtime = tokio::runtime::Handle::current();
            let session = Arc::new(Session {
                src: url.clone(),
                headers: Default::default(),
                total: 100,
                decoder: Decoder::Relay,
                mime: "application/octet-stream",
                policy: Mutex::new(None),
            });
            control
                .select(
                    Box::new(move |token| {
                        let mut reader = flac::RemoteReader::new(
                            shared.clone(),
                            session.clone(),
                            runtime.clone(),
                            sender.clone(),
                            100,
                        );
                        reader.pin_cancellation(token);
                        Ok(OpenedSource::new(
                            reader,
                            SourceIdentity::new(b"test-entity").unwrap(),
                        ))
                    }),
                    0,
                )
                .unwrap();
            control.set_paused(false).unwrap();
            tokio::time::timeout(Duration::from_secs(2), entered.notified())
                .await
                .unwrap();
            tokio::time::timeout(
                Duration::from_millis(250),
                tokio::task::spawn_blocking(move || {
                    let mut sink = RangeSink {
                        start: 0,
                        end: 10,
                        header_len: 68,
                        output: OutputLayout::Stereo,
                        pending: None,
                        complete: false,
                    };
                    assert_eq!(playback.shutdown(&mut sink), Delivery::Closed);
                }),
            )
            .await
            .expect("worker stop must interrupt origin I/O")
            .unwrap();
            assert!(control.snapshot().closed);
            drop(receiver);
        }
        server.abort();
    }

    #[test]
    fn wave_headers_match_android_extractor_fixtures_and_bound_riff_size() {
        for (output, fixture) in [
            (
                OutputLayout::Surround51,
                &include_bytes!(
                    "../../../../third_party/just_audio/android/src/test/resources/dtsx51.wav"
                )[..],
            ),
            (
                OutputLayout::Surround514,
                &include_bytes!(
                    "../../../../third_party/just_audio/android/src/test/resources/dtsx514.wav"
                )[..],
            ),
        ] {
            assert_eq!(header(2, output).unwrap(), fixture[..68]);
            let max_frames = (u64::from(u32::MAX) - 60) / (output.channels() as u64 * 4);
            assert!(header(max_frames, output).is_ok());
            assert!(header(max_frames + 1, output).is_err());
            assert!(header(u64::MAX, output).is_err());
        }
    }
}
