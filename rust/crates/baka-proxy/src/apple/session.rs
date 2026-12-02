use super::*;

#[derive(Clone)]
pub(crate) struct Layout {
    track: Arc<Track>,
    pcm: bool,
}
struct VirtualReader {
    track: Arc<Track>,
    runtime: tokio::runtime::Handle,
    position: u64,
    total: u64,
    cancelled: Option<mpsc::Sender<io::Result<Bytes>>>,
}
impl Read for VirtualReader {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        if self.cancelled.as_ref().is_some_and(|s| s.is_closed()) {
            return Err(io::Error::other("apple_consumer_cancelled"));
        }
        let bytes = self
            .runtime
            .block_on(async {
                let read = self.track.read(self.position, out.len());
                if let Some(sender) = &self.cancelled {
                    tokio::select! {
                        biased;
                        _ = sender.closed() => Err("apple_consumer_cancelled".to_owned()),
                        result = read => result,
                    }
                } else {
                    read.await
                }
            })
            .map_err(io::Error::other)?;
        out[..bytes.len()].copy_from_slice(&bytes);
        self.position += bytes.len() as u64;
        Ok(bytes.len())
    }
}
impl Seek for VirtualReader {
    fn seek(&mut self, from: SeekFrom) -> io::Result<u64> {
        let p = match from {
            SeekFrom::Start(n) => n as i128,
            SeekFrom::Current(n) => self.position as i128 + n as i128,
            SeekFrom::End(n) => self.total as i128 + n as i128,
        };
        if p < 0 || p > self.total as i128 {
            return Err(io::Error::other("apple_seek_out_of_range"));
        }
        self.position = p as u64;
        Ok(self.position)
    }
}
impl MediaSource for VirtualReader {
    fn is_seekable(&self) -> bool {
        true
    }
    fn byte_len(&self) -> Option<u64> {
        Some(self.total)
    }
}
impl Layout {
    fn reader(&self, cancelled: Option<mpsc::Sender<io::Result<Bytes>>>) -> Result<VirtualReader> {
        Ok(VirtualReader {
            total: self.track.current()?.total,
            track: self.track.clone(),
            runtime: tokio::runtime::Handle::current(),
            position: 0,
            cancelled,
        })
    }
}

impl MediaProxy {
    pub async fn resolve_apple(
        &self,
        source: Value,
        provider: Arc<dyn KeyProvider>,
        guard: &WorkspaceRequestGuard,
    ) -> Result<Value> {
        self.resolve_apple_mode(source, provider, guard, false)
            .await
    }

    /// Clear encoded M4A for downloads, preserving the codec without PCM conversion.
    pub async fn resolve_apple_download(
        &self,
        source: Value,
        provider: Arc<dyn KeyProvider>,
        guard: &WorkspaceRequestGuard,
    ) -> Result<Value> {
        guard.current_download()?;
        self.resolve_apple_mode(source, provider, guard, true).await
    }

    async fn resolve_apple_mode(
        &self,
        mut source: Value,
        provider: Arc<dyn KeyProvider>,
        guard: &WorkspaceRequestGuard,
        download: bool,
    ) -> Result<Value> {
        let redirect_guard = guard.clone();
        let redirect_provider = provider.clone();
        let client = baka_plugin_host::http_client_builder()
            .no_proxy()
            .no_gzip()
            .no_brotli()
            .no_deflate()
            .no_zstd()
            .connect_timeout(Duration::from_secs(15))
            .read_timeout(Duration::from_secs(30))
            .redirect(reqwest::redirect::Policy::custom(move |attempt| {
                if !redirect_guard.is_current() || redirect_provider.check().is_err() {
                    return attempt.error("apple_request_expired");
                }
                if attempt.previous().len() >= 5 || media_url(attempt.url().clone()).is_err() {
                    return attempt.error("apple_invalid_redirect");
                }
                attempt.follow()
            }))
            .build()
            .map_err(|_| "apple_client_unavailable")?;
        let data = build_data(&source, &client, guard, provider.clone()).await?;
        let src =
            Url::parse(&spec(&source)?.playlist_url).map_err(|_| "apple_invalid_playlist_url")?;
        let codec = data.init.codec.clone();
        let alac = codec == "alac";
        let pcm = alac && !download;
        let total = data.total;
        let track = Arc::new(Track {
            data: RwLock::new(Arc::new(data)),
            client,
            guard: guard.clone(),
            provider,
            cache: tokio::sync::Mutex::new(Cache {
                entries: VecDeque::new(),
                bytes: 0,
                refreshed: false,
            }),
        });
        let layout = Layout { track, pcm };
        let total = if pcm {
            let reader = layout.reader(None)?;
            let _permit = self
                .shared
                .flac_workers
                .clone()
                .acquire_owned()
                .await
                .map_err(|_| "apple_workers_unavailable")?;
            tokio::task::spawn_blocking(move || {
                let _permit = _permit;
                super::local_alac::AlacReader::open_media(Box::new(reader), false)
                    .map_err(|_| "apple_alac_decoder_unavailable".to_owned())?
                    .map(|r| r.len())
                    .ok_or_else(|| "apple_not_alac".to_owned())
            })
            .await
            .map_err(|_| "apple_probe_worker_failed")??
        } else {
            total
        };
        let object = source.as_object_mut().ok_or("apple_invalid_source")?;
        object.remove("appleMusic");
        object.remove("type");
        object.remove("headers");
        object.insert("audioInfo".into(),serde_json::json!({"codec":match codec.as_str(){"mp4a"=>"aac","ec-3"=>"eac3",_=>codec.as_str()},"decoder":if pcm{"symphonia"}else{"platform"},"outputVerified":false}));
        let session = Arc::new(Session {
            src,
            headers: HeaderMap::new(),
            decoder: Decoder::Apple(layout),
            total,
            mime: if pcm { "audio/wav" } else { "audio/mp4" },
            policy: Mutex::new(None),
        });
        let source =
            guard.publish(|| self.register(source, session, if pcm { "wav" } else { "m4a" }))?;
        if codec == "ec-3" && !download {
            let prepared = self.prepare_eac3_playback(source).await?;
            guard.publish(|| Ok(prepared))
        } else {
            Ok(source)
        }
    }
}
pub(crate) async fn stream(
    shared: Arc<Shared>,
    _session: Arc<Session>,
    layout: Layout,
    start: u64,
    end: u64,
) -> Result<Body> {
    layout.track.check()?;
    let permit = shared
        .flac_workers
        .clone()
        .try_acquire_owned()
        .map_err(|_| "apple_workers_busy")?;
    let (sender, mut receiver) = mpsc::channel::<io::Result<Bytes>>(2);
    let mut reader = layout.reader(Some(sender.clone()))?;
    tokio::task::spawn_blocking(move || {
        let _permit = permit;
        let result = (|| -> io::Result<()> {
            let mut pcm = if layout.pcm {
                Some(
                    super::local_alac::AlacReader::open_media(
                        Box::new(VirtualReader {
                            track: reader.track.clone(),
                            runtime: reader.runtime.clone(),
                            position: 0,
                            total: reader.total,
                            cancelled: reader.cancelled.clone(),
                        }),
                        false,
                    )?
                    .ok_or_else(|| io::Error::other("apple_not_alac"))?,
                )
            } else {
                None
            };
            reader.seek(SeekFrom::Start(start.min(reader.total)))?;
            let mut pos = start;
            while pos <= end && !sender.is_closed() {
                layout.track.check().map_err(io::Error::other)?;
                let mut bytes = vec![0; (end - pos + 1).min(64 * 1024) as usize];
                let n = if let Some(pcm) = pcm.as_mut() {
                    pcm.read_at(pos, &mut bytes)?
                } else {
                    reader.read(&mut bytes)?
                };
                if n == 0 {
                    return Err(io::Error::other("apple_unexpected_eof"));
                }
                bytes.truncate(n);
                pos += n as u64;
                sender
                    .blocking_send(Ok(Bytes::from(bytes)))
                    .map_err(|_| io::Error::other("apple_consumer_cancelled"))?;
            }
            Ok(())
        })();
        if let Err(e) = result {
            let _ = sender.blocking_send(Err(e));
        }
    });
    Ok(Body::from_stream(
        async_stream::stream! {while let Some(chunk)=receiver.recv().await {yield chunk;}},
    ))
}
