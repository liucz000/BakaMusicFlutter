//! Encoded original-file ranges for AVPlayer. Foundation coordinates every
//! physical read, including later seeks; no music/PCM file cache is introduced.
use super::*;
use std::{
    fs::File,
    io::{self, Read, Seek, SeekFrom},
    time::SystemTime,
};
use tokio::sync::mpsc;

#[derive(Clone)]
pub(super) struct Layout {
    size: u64,
    modified: Option<SystemTime>,
    ticket: baka_original_io::scope::Ticket,
    file: Option<Arc<File>>,
}
pub(super) struct Lease {
    sessions: Vec<Arc<Session>>,
    _scope: baka_original_io::scope::ScopeLease,
}
impl Layout {
    fn inspect(file: &File) -> io::Result<Self> {
        let metadata = file.metadata()?;
        if !metadata.is_file() || metadata.len() == 0 || metadata.len() > i64::MAX as u64 {
            return Err(io::Error::other("Invalid original audio bounds"));
        }
        Ok(Self {
            size: metadata.len(),
            modified: metadata.modified().ok(),
            ticket: Default::default(),
            file: None,
        })
    }
    fn check(&self, file: &File) -> io::Result<()> {
        let actual = Self::inspect(file)?;
        if actual.size != self.size || actual.modified != self.modified {
            return Err(io::Error::other("Original audio changed"));
        }
        Ok(())
    }
}

// A duplicated OS handle may share its seek cursor with the library scanner.
// Always use positional reads; each HTTP request keeps its own logical cursor.
fn read_at(file: &File, bytes: &mut [u8], offset: u64) -> io::Result<usize> {
    #[cfg(windows)]
    {
        std::os::windows::fs::FileExt::seek_read(file, bytes, offset)
    }
    #[cfg(unix)]
    {
        std::os::unix::fs::FileExt::read_at(file, bytes, offset)
    }
}
impl MediaProxy {
    /// Prepare an authorized whole original file without copying encoded audio.
    /// The caller opens/duplicates this handle while its local asset grant is live.
    pub async fn prepare_local_playback(
        &self,
        source: Value,
        file: File,
        software_flac: bool,
    ) -> Result<Value> {
        self.prepare_original_playback(source, file, software_flac, None)
            .await
    }

    async fn prepare_original_playback(
        &self,
        source: Value,
        file: File,
        software_flac: bool,
        policy: Option<flac::PlaybackPolicy>,
    ) -> Result<Value> {
        let src = Url::parse(source["url"].as_str().ok_or("Missing original audio URL")?)
            .map_err(|_| "Invalid original audio URL")?;
        if !matches!(src.scheme(), "file" | "content")
            || !source.is_object()
            || !src.username().is_empty()
            || src.password().is_some()
        {
            return Err("Invalid original audio URL".into());
        }
        let ticket = src
            .to_file_path()
            .ok()
            .map(|p| baka_original_io::scope::ticket(&p))
            .unwrap_or_default();
        let scope = ticket
            .acquire()
            .map_err(|_| "Original directory unavailable")?;
        let mut layout = Layout::inspect(&file).map_err(|_| "Original audio unavailable")?;
        let file = Arc::new(file);
        let coordinated = policy.is_some() || cfg!(target_os = "ios");
        layout.ticket = ticket;
        layout.file = if coordinated { None } else { Some(file) };
        let mime = match src
            .path()
            .rsplit('.')
            .next()
            .unwrap_or("")
            .to_ascii_lowercase()
            .as_str()
        {
            "m4a" | "mp4" => "audio/mp4",
            "mp3" => "audio/mpeg",
            "flac" => "audio/flac",
            "aac" => "audio/aac",
            "ac4" => "audio/ac4",
            "wav" => "audio/wav",
            "ogg" | "opus" => "audio/ogg",
            "aif" | "aiff" => "audio/aiff",
            _ => "application/octet-stream",
        };
        let original = Arc::new(Session {
            src,
            headers: HeaderMap::new(),
            total: layout.size,
            decoder: Decoder::Original(layout),
            mime,
            policy: Mutex::new(None),
        });
        // Opaque suffix forces the same magic probe as opaque online URLs.
        let encoded = self.register(source, original.clone(), "bin")?;
        let original_url = encoded["url"]
            .as_str()
            .ok_or("Missing original stream")?
            .to_owned();
        let prepared = if let Some(policy) = policy {
            self.prepare_playback_for_policy(encoded, policy).await
        } else {
            self.prepare_playback_with_policy(encoded, software_flac)
                .await
        };
        let mut sessions = self
            .shared
            .sessions
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        // Follow every registered descendant, including compatibility candidates.
        // This also cleans any partially constructed chain on preparation failure.
        let mut retained = vec![original];
        let original_token = Url::parse(&original_url)
            .unwrap()
            .path()
            .trim_start_matches("/stream/")
            .split('.')
            .next()
            .unwrap()
            .to_owned();
        let mut tokens = vec![original_token];
        loop {
            let before = retained.len();
            for (token, entry) in sessions.iter() {
                let parent = &entry.session.src;
                let parent_token = parent
                    .path()
                    .strip_prefix("/stream/")
                    .and_then(|p| p.split('.').next());
                if parent.host_str() == Some("127.0.0.1")
                    && parent.port() == Some(self.port)
                    && parent_token.is_some_and(|p| tokens.iter().any(|token| token == p))
                    && !retained.iter().any(|s| Arc::ptr_eq(s, &entry.session))
                {
                    retained.push(entry.session.clone());
                    tokens.push(token.clone());
                }
            }
            if before == retained.len() {
                break;
            }
        }
        let mut leases = self
            .shared
            .original_leases
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let result = prepared.and_then(|mut value| {
            if leases.len() >= 64 {
                return Err("Original player leases busy".into());
            }
            for candidate in [Some(&value), value.get("compatibilitySource")]
                .into_iter()
                .flatten()
            {
                let url = candidate["url"]
                    .as_str()
                    .and_then(|raw| Url::parse(raw).ok())
                    .ok_or("Invalid original candidate")?;
                let token = url
                    .path()
                    .strip_prefix("/stream/")
                    .and_then(|p| p.split('.').next())
                    .ok_or("Invalid original candidate")?;
                if !sessions.contains_key(token) {
                    return Err("Original candidate expired".into());
                }
            }
            value["_playbackLease"] = Value::String(original_url.clone());
            Ok(value)
        });
        if result.is_ok() {
            leases.insert(
                original_url,
                Lease {
                    sessions: retained,
                    _scope: scope,
                },
            );
        } else {
            sessions.retain(|_, entry| !retained.iter().any(|s| Arc::ptr_eq(s, &entry.session)));
        }
        result
    }

    /// Compatibility wrapper over the same original admission and codec policy.
    pub async fn prepare_apple_local_playback(&self, source: Value) -> Result<Value> {
        let policy = if cfg!(target_os = "ios") {
            flac::PlaybackPolicy::Ios
        } else {
            flac::PlaybackPolicy::Darwin
        };
        self.prepare_local_file_for_policy(source, policy).await
    }

    pub async fn prepare_ios_local_playback(&self, source: Value) -> Result<Value> {
        // File admission changes the URL to an owned HTTP original before the
        // policy runs again, so this bounded recursion cannot reopen the file.
        Box::pin(self.prepare_local_file_for_policy(source, flac::PlaybackPolicy::Ios)).await
    }

    async fn prepare_local_file_for_policy(
        &self,
        source: Value,
        policy: flac::PlaybackPolicy,
    ) -> Result<Value> {
        let src = Url::parse(source["url"].as_str().ok_or("Missing original audio URL")?)
            .map_err(|_| "Invalid original audio URL")?;
        if src.scheme() != "file" {
            return Ok(source);
        }
        let path = src
            .to_file_path()
            .map_err(|_| "Invalid original file URL")?;
        let scope = baka_original_io::scope::acquire(&path)
            .map_err(|_| "Original directory unavailable")?;
        let file = tokio::task::spawn_blocking(move || {
            baka_original_io::with_read(&path, |actual| File::open(actual))
        })
        .await
        .map_err(|_| "Original audio worker failed")?
        .map_err(|_| "Original audio unavailable")?;
        let mut prepared = self
            .prepare_original_playback(source, file, true, Some(policy))
            .await?;
        drop(scope);
        prepared["_applePlaybackLease"] = prepared["_playbackLease"].clone();
        Ok(prepared)
    }

    /// Idempotent. In-flight HTTP bodies retain their own session until closed.
    pub fn release_playback(&self, lease: &str) {
        // Match registration's lock order. Tokens expire immediately on release;
        // already-running workers own their own scope/session until they finish.
        let mut sessions = self
            .shared
            .sessions
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let mut leases = self
            .shared
            .original_leases
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        if let Some(released) = leases.remove(lease) {
            sessions.retain(|_, entry| {
                !released
                    .sessions
                    .iter()
                    .any(|session| Arc::ptr_eq(session, &entry.session))
            });
        }
    }
    /// Legacy ABI alias. Resource ownership is platform-independent.
    pub fn release_apple_local_playback(&self, lease: &str) {
        self.release_playback(lease);
    }
}

pub(super) async fn validate(session: Arc<Session>) -> Result<()> {
    let Decoder::Original(layout) = &session.decoder else {
        return Ok(());
    };
    let layout = layout.clone();
    if let Some(file) = layout.file.clone() {
        return tokio::task::spawn_blocking(move || layout.check(&file))
            .await
            .map_err(|_| "Original audio worker failed")?
            .map_err(|_| "Original audio unavailable".into());
    }
    let path = session
        .src
        .to_file_path()
        .map_err(|_| "Invalid original file URL")?;
    tokio::task::spawn_blocking(move || {
        let _scope = layout.ticket.acquire()?;
        baka_original_io::with_read(&path, |actual| layout.check(&File::open(actual)?))
    })
    .await
    .map_err(|_| "Original audio worker failed")?
    .map_err(|_| "Original audio unavailable".into())
}

pub(super) async fn stream(
    shared: Arc<Shared>,
    session: Arc<Session>,
    layout: Layout,
    start: u64,
    end: u64,
) -> Result<Body> {
    let path = session.src.to_file_path().ok();
    let scope = layout
        .ticket
        .acquire()
        .map_err(|_| "Original directory unavailable")?;
    // Decoder workers fetch this original endpoint while holding their own
    // permits. Independent I/O admission prevents recursive worker starvation.
    let permit = shared
        .original_workers
        .clone()
        .try_acquire_owned()
        .map_err(|_| "Original audio workers busy")?;
    let (sender, mut receiver) = mpsc::channel(2);
    tokio::task::spawn_blocking(move || {
        let _permit = permit;
        let _scope = scope;
        let _session = session;
        if let Some(file) = layout.file.clone() {
            let result = (|| {
                layout.check(&file)?;
                let mut position = start;
                while position <= end {
                    if sender.is_closed() {
                        return Err(io::Error::other("Original audio request cancelled"));
                    }
                    layout.check(&file)?;
                    let mut bytes = vec![0; (end - position + 1).min(64 * 1024) as usize];
                    let n = read_at(&file, &mut bytes, position)?;
                    if n == 0 {
                        return Err(io::Error::other("Original audio truncated"));
                    }
                    bytes.truncate(n);
                    position += n as u64;
                    layout.check(&file)?;
                    sender
                        .blocking_send(Ok::<_, io::Error>(Bytes::from(bytes)))
                        .map_err(|_| io::Error::other("Original audio request cancelled"))?;
                }
                Ok(())
            })();
            if let Err(error) = result {
                let _ = sender.blocking_send(Err(error));
            }
            return;
        }
        let Some(path) = path else {
            return;
        };
        let cancelled = sender.clone();
        let result = baka_original_io::with_read_cancellable(
            &path,
            move || cancelled.is_closed(),
            |actual| {
                let mut file = File::open(actual)?;
                layout.check(&file)?;
                file.seek(SeekFrom::Start(start))?;
                let mut remaining = end - start + 1;
                while remaining > 0 {
                    if sender.is_closed() {
                        return Err(io::Error::other("Original audio request cancelled"));
                    }
                    let mut bytes = vec![0; remaining.min(64 * 1024) as usize];
                    file.read_exact(&mut bytes)?;
                    remaining -= bytes.len() as u64;
                    sender
                        .blocking_send(Ok::<_, io::Error>(Bytes::from(bytes)))
                        .map_err(|_| io::Error::other("Original audio request cancelled"))?;
                }
                Ok(())
            },
        );
        if let Err(error) = result {
            let _ = sender.blocking_send(Err(error));
        }
    });
    Ok(Body::from_stream(async_stream::stream! {
        while let Some(chunk) = receiver.recv().await { yield chunk; }
    }))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    struct Original(std::path::PathBuf);
    impl Original {
        fn new(bytes: &[u8], extension: &str) -> Self {
            let mut nonce = [0; 16];
            getrandom::fill(&mut nonce).unwrap();
            let path = std::env::temp_dir().join(format!(
                "baka-original-{}.{}",
                hex::encode(nonce),
                extension
            ));
            std::fs::write(&path, bytes).unwrap();
            Self(path)
        }
        fn url(&self) -> String {
            Url::from_file_path(&self.0).unwrap().to_string()
        }
    }
    impl Drop for Original {
        fn drop(&mut self) {
            let _ = std::fs::remove_file(&self.0);
        }
    }
    fn client() -> Client {
        baka_plugin_host::http_client_builder()
            .no_proxy()
            .build()
            .unwrap()
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn coordinated_original_survives_concurrent_decoder_ranges() {
        let original = Original::new(include_bytes!("../tests/fixtures/vorbis12.ogg"), "ogg");
        let proxy = MediaProxy::start().await.unwrap();
        let prepared = proxy
            .prepare_apple_local_playback(json!({"url":original.url()}))
            .await
            .unwrap();
        assert_eq!(prepared["playbackDecoder"], "rust-vorbis-pcm");
        let lease = prepared["_playbackLease"].as_str().unwrap();
        {
            let retained = proxy.shared.original_leases.lock().unwrap();
            assert!(retained[lease].sessions.iter().any(|s| matches!(&s.decoder,
                Decoder::Original(layout) if layout.file.is_none())));
        }
        let http = client();
        let url = prepared["url"].as_str().unwrap();
        let requests = (0..4).map(|i| {
            let http = &http;
            async move {
                let start = 69 + i * 150_000;
                let response = http
                    .get(url)
                    .header("range", format!("bytes={start}-{}", start + 150_000))
                    .send()
                    .await
                    .unwrap();
                assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
                assert_eq!(response.bytes().await.unwrap().len(), 150_001);
            }
        });
        tokio::time::timeout(
            Duration::from_secs(10),
            futures_util::future::join_all(requests),
        )
        .await
        .unwrap();
        proxy.release_playback(lease);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn local_candidate_eviction_fails_cleanly_instead_of_returning_dead_fallback() {
        let proxy = MediaProxy::start().await.unwrap();
        let pinned = Arc::new(Session {
            src: Url::parse("https://example.test/pinned").unwrap(),
            headers: HeaderMap::new(),
            total: 1,
            decoder: Decoder::Relay,
            mime: "application/octet-stream",
            policy: Mutex::new(None),
        });
        for i in 0..MAX_SESSIONS - 2 {
            proxy.shared.sessions.lock().unwrap().insert(
                format!("pinned{i}"),
                Entry {
                    session: pinned.clone(),
                    touched: Instant::now(),
                    _parent: None,
                },
            );
        }
        let original = Original::new(include_bytes!("../tests/fixtures/vorbis12.ogg"), "ogg");
        let result = proxy
            .prepare_local_playback(
                json!({"url":original.url()}),
                File::open(&original.0).unwrap(),
                false,
            )
            .await;
        assert!(result.is_err());
        assert!(proxy.shared.original_leases.lock().unwrap().is_empty());
        assert_eq!(
            proxy.shared.sessions.lock().unwrap().len(),
            MAX_SESSIONS - 2
        );
    }

    #[tokio::test(flavor = "multi_thread")]
    #[ignore = "requires BAKA_LOCAL_AUDIO_SAMPLE"]
    async fn supplied_local_sample_prepares_and_seeks_pcm() {
        let path = std::path::PathBuf::from(std::env::var("BAKA_LOCAL_AUDIO_SAMPLE").unwrap());
        let proxy = MediaProxy::start().await.unwrap();
        let prepared = proxy
            .prepare_local_playback(
                json!({"url":Url::from_file_path(&path).unwrap().to_string()}),
                File::open(&path).unwrap(),
                false,
            )
            .await
            .unwrap();
        assert_eq!(prepared["audioInfo"]["sourceChannels"], 12);
        assert_eq!(prepared["playbackDecoder"], "rust-vorbis-pcm");
        for range in [
            "bytes=0-67",
            "bytes=18000001-18000301",
            "bytes=32000001-32000301",
        ] {
            let response = client()
                .get(prepared["url"].as_str().unwrap())
                .header("range", range)
                .send()
                .await
                .unwrap();
            assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
            let bytes = response.bytes().await.unwrap();
            assert!(!bytes.is_empty());
            assert!(bytes.iter().any(|b| *b != 0));
        }
        proxy.release_apple_local_playback(prepared["_playbackLease"].as_str().unwrap());
    }
    #[tokio::test(flavor = "multi_thread")]
    async fn local_eac3_uses_shared_lazy_chain_and_ac4_retains_original() {
        let proxy = MediaProxy::start().await.unwrap();
        for (bytes, extension, eac3) in [
            (include_bytes!("eac3/stereo.m4a").as_slice(), "m4a", true),
            (
                include_bytes!("../../baka-ac4-core/tests/fixtures/p83_iframe_plus5.ac4")
                    .as_slice(),
                "ac4",
                false,
            ),
        ] {
            let original = Original::new(bytes, extension);
            let prepared = proxy
                .prepare_local_playback(
                    json!({"url":original.url()}),
                    File::open(&original.0).unwrap(),
                    false,
                )
                .await
                .unwrap();
            assert_eq!(
                client()
                    .get(prepared["url"].as_str().unwrap())
                    .send()
                    .await
                    .unwrap()
                    .bytes()
                    .await
                    .unwrap()
                    .as_ref(),
                bytes
            );
            if eac3 {
                assert_eq!(
                    prepared["compatibilitySource"]["playbackDecoder"],
                    "rust-eac3-pcm"
                );
                let response = client()
                    .get(prepared["compatibilitySource"]["url"].as_str().unwrap())
                    .header("range", "bytes=0-100")
                    .send()
                    .await
                    .unwrap();
                assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
                assert_eq!(&response.bytes().await.unwrap()[..4], b"RIFF");
            }
            assert_eq!(std::fs::read(&original.0).unwrap(), bytes);
            proxy.release_apple_local_playback(prepared["_playbackLease"].as_str().unwrap());
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn local_vorbis_matches_online_and_retains_chain() {
        for fixture in [
            include_bytes!("../tests/fixtures/vorbis12.ogg").as_slice(),
            include_bytes!("../tests/fixtures/vorbis16.ogg").as_slice(),
        ] {
            let original = Original::new(fixture, "ogg");
            let proxy = MediaProxy::start().await.unwrap();
            let mut encoded_layout = Layout::inspect(&File::open(&original.0).unwrap()).unwrap();
            encoded_layout.file = Some(Arc::new(File::open(&original.0).unwrap()));
            let origin = proxy
                .register(
                    json!({"url":original.url()}),
                    Arc::new(Session {
                        src: Url::parse(&original.url()).unwrap(),
                        headers: HeaderMap::new(),
                        total: fixture.len() as u64,
                        decoder: Decoder::Original(encoded_layout),
                        mime: "audio/ogg",
                        policy: Mutex::new(None),
                    }),
                    "ogg",
                )
                .unwrap();
            let online = proxy
                .prepare_playback_with_policy(json!({"url":origin["url"]}), false)
                .await
                .unwrap();
            let mut observer = File::open(&original.0).unwrap();
            observer.seek(SeekFrom::Start(137)).unwrap();
            let local = proxy
                .prepare_local_playback(
                    json!({"url":"content://music/original/42"}),
                    observer.try_clone().unwrap(),
                    false,
                )
                .await
                .unwrap();
            assert_eq!(local["audioInfo"], online["audioInfo"]);
            assert_eq!(local["playbackDecoder"], "rust-vorbis-pcm");
            let lease = local["_playbackLease"].as_str().unwrap();
            assert_eq!(
                proxy.shared.original_leases.lock().unwrap()[lease]
                    .sessions
                    .len(),
                if local["audioInfo"]["sourceChannels"] == 12 {
                    3
                } else {
                    2
                }
            );
            let retained = proxy.shared.original_leases.lock().unwrap()[lease]
                .sessions
                .clone();
            for entry in proxy.shared.sessions.lock().unwrap().values_mut() {
                if retained.iter().any(|s| Arc::ptr_eq(s, &entry.session)) {
                    entry.touched = Instant::now() - TTL - Duration::from_secs(1);
                }
            }
            let http = client();
            for (candidate, reference) in [
                (&local, &online),
                (
                    &local["compatibilitySource"],
                    &online["compatibilitySource"],
                ),
            ] {
                if candidate.is_null() {
                    continue;
                }
                let url = candidate["url"].as_str().unwrap();
                let full = http.get(url).send().await.unwrap().bytes().await.unwrap();
                let expected = http
                    .get(reference["url"].as_str().unwrap())
                    .send()
                    .await
                    .unwrap()
                    .bytes()
                    .await
                    .unwrap();
                assert!(full == expected, "Local and online PCM differ");
                let mid = full.len() / 2 + 7;
                for (a, b) in [
                    (0, 67),
                    (43, 79),
                    (69, 577),
                    (mid, (mid + 150_000).min(full.len() - 1)),
                    (full.len() - 603, full.len() - 1),
                ] {
                    let response = http
                        .get(url)
                        .header("range", format!("bytes={a}-{b}"))
                        .send()
                        .await
                        .unwrap();
                    assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
                    assert_eq!(response.bytes().await.unwrap().as_ref(), &full[a..=b]);
                }
            }
            #[cfg(unix)]
            assert_eq!(observer.stream_position().unwrap(), 137);
            assert_eq!(std::fs::read(&original.0).unwrap(), fixture);
            assert_eq!(
                http.head(lease).send().await.unwrap().status(),
                StatusCode::OK
            );
            proxy.release_apple_local_playback(lease);
            for candidate in [&local, &local["compatibilitySource"]] {
                if candidate.is_null() {
                    continue;
                }
                assert_eq!(
                    http.head(candidate["url"].as_str().unwrap())
                        .send()
                        .await
                        .unwrap()
                        .status(),
                    StatusCode::NOT_FOUND
                );
            }
            assert_eq!(
                http.head(lease).send().await.unwrap().status(),
                StatusCode::NOT_FOUND
            );
        }
    }
    #[tokio::test(flavor = "multi_thread")]
    async fn local_failure_removes_chain_and_rejects_remote_url() {
        let original = Original::new(include_bytes!("../tests/fixtures/vorbis12.ogg"), "m4a");
        let proxy = MediaProxy::start().await.unwrap();
        assert!(
            proxy
                .prepare_local_playback(
                    json!({"url":original.url(), "pcmChannelMap":["FL"]}),
                    File::open(&original.0).unwrap(),
                    false
                )
                .await
                .is_err()
        );
        assert!(proxy.shared.sessions.lock().unwrap().is_empty());
        assert!(proxy.shared.original_leases.lock().unwrap().is_empty());
        assert!(
            proxy
                .prepare_local_playback(
                    json!({"url":"https://example.test/song"}),
                    File::open(&original.0).unwrap(),
                    false
                )
                .await
                .is_err()
        );
    }
    #[tokio::test(flavor = "multi_thread")]
    async fn local_original_ranges_preserve_cursor_and_detect_changes() {
        let bytes: Vec<u8> = (0..300_000).map(|n| (n % 251) as u8).collect();
        let original = Original::new(&bytes, "mp3");
        let proxy = MediaProxy::start().await.unwrap();
        let mut observer = File::open(&original.0).unwrap();
        observer.seek(SeekFrom::Start(1234)).unwrap();
        let prepared = proxy
            .prepare_local_playback(
                json!({"url":original.url()}),
                observer.try_clone().unwrap(),
                false,
            )
            .await
            .unwrap();
        let url = prepared["url"].as_str().unwrap();
        let http = client();
        let requests = [(7, 103), (65531, 131079), (299990, 299999)].map(|(a, b)| {
            let http = &http;
            let bytes = &bytes;
            async move {
                let response = http
                    .get(url)
                    .header("range", format!("bytes={a}-{b}"))
                    .send()
                    .await
                    .unwrap();
                assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
                assert_eq!(response.bytes().await.unwrap().as_ref(), &bytes[a..=b]);
            }
        });
        futures_util::future::join_all(requests).await;
        #[cfg(unix)]
        assert_eq!(observer.stream_position().unwrap(), 1234);
        std::fs::write(&original.0, [1, 2, 3]).unwrap();
        assert_eq!(
            http.head(url).send().await.unwrap().status(),
            StatusCode::BAD_GATEWAY
        );
        assert_eq!(
            http.get(url).send().await.unwrap().status(),
            StatusCode::BAD_GATEWAY
        );
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn encoded_original_is_range_exact_and_source_changes_fail() {
        let bytes: Vec<u8> = (0..300_000).map(|n| (n % 251) as u8).collect();
        let original = Original::new(&bytes, "mp3");
        let proxy = MediaProxy::start().await.unwrap();
        let prepared = proxy
            .prepare_apple_local_playback(json!({"url":original.url(),
            "audioInfo":{"codec":"mp3","sourceBits":null}}))
            .await
            .unwrap();
        let url = prepared["url"].as_str().unwrap();
        assert!(url.starts_with("http://127.0.0.1:"));
        assert!(!url.contains("baka-original"));
        assert_eq!(prepared["audioInfo"]["codec"], "mp3");
        assert!(prepared["playbackDecoder"].is_null());
        let client = client();
        let head = client.head(url).send().await.unwrap();
        assert_eq!(head.status(), StatusCode::OK);
        assert_eq!(head.headers()["content-length"], "300000");
        assert_eq!(head.headers()["content-type"], "audio/mpeg");
        assert_eq!(
            client
                .get(url)
                .send()
                .await
                .unwrap()
                .bytes()
                .await
                .unwrap()
                .as_ref(),
            &bytes
        );
        for (a, b) in [(0, 3), (65531, 131079), (7, 103), (299990, 299999)] {
            let response = client
                .get(url)
                .header("range", format!("bytes={a}-{b}"))
                .send()
                .await
                .unwrap();
            assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
            assert_eq!(response.bytes().await.unwrap().as_ref(), &bytes[a..=b]);
        }
        let response = client
            .get(url)
            .header("range", "bytes=300000-")
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), StatusCode::RANGE_NOT_SATISFIABLE);
        std::fs::write(&original.0, [1, 2, 3]).unwrap();
        assert_eq!(
            client.head(url).send().await.unwrap().status(),
            StatusCode::BAD_GATEWAY
        );
        assert_eq!(
            client.get(url).send().await.unwrap().status(),
            StatusCode::BAD_GATEWAY
        );
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn ac4_original_remains_encoded_and_keeps_lazy_fallback() {
        let bytes = include_bytes!("../../baka-ac4-core/tests/fixtures/p83_iframe_plus5.ac4");
        let original = Original::new(bytes, "ac4");
        let proxy = MediaProxy::start().await.unwrap();
        let prepared = proxy
            .prepare_apple_local_playback(json!({"url":original.url()}))
            .await
            .unwrap();
        assert_eq!(
            prepared["compatibilitySource"]["playbackDecoder"],
            "baka-ac4-rust"
        );
        let response = client()
            .get(prepared["url"].as_str().unwrap())
            .send()
            .await
            .unwrap();
        assert_eq!(response.headers()["content-type"], "audio/ac4");
        assert_eq!(response.bytes().await.unwrap().as_ref(), bytes);
        assert_eq!(std::fs::read(&original.0).unwrap(), bytes);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn installed_original_and_late_fallback_survive_ttl_until_replaced() {
        let bytes = include_bytes!("../../baka-ac4-core/tests/fixtures/p83_iframe_plus5.ac4");
        let original = Original::new(bytes, "ac4");
        let proxy = MediaProxy::start().await.unwrap();
        let prepared = proxy
            .prepare_apple_local_playback(json!({"url":original.url()}))
            .await
            .unwrap();
        let expire = || {
            for entry in proxy.shared.sessions.lock().unwrap().values_mut() {
                entry.touched = Instant::now() - TTL - Duration::from_secs(1);
            }
        };
        expire();
        // A new registration also exercises capacity/TTL pruning.
        let other = Original::new(&[1, 2, 3], "mp3");
        let second = proxy
            .prepare_apple_local_playback(json!({"url":other.url()}))
            .await
            .unwrap();
        let http = client();
        assert_eq!(
            http.head(prepared["url"].as_str().unwrap())
                .send()
                .await
                .unwrap()
                .status(),
            StatusCode::OK
        );
        // Retention must not materialize/decode the fallback on the system path.
        assert_eq!(
            proxy.shared.original_leases.lock().unwrap()
                [prepared["_playbackLease"].as_str().unwrap()]
            .sessions
            .len(),
            2
        );
        proxy.release_apple_local_playback(prepared["_playbackLease"].as_str().unwrap());
        proxy.release_apple_local_playback(prepared["_playbackLease"].as_str().unwrap());
        expire();
        for candidate in [&prepared, &prepared["compatibilitySource"]] {
            assert_eq!(
                http.head(candidate["url"].as_str().unwrap())
                    .send()
                    .await
                    .unwrap()
                    .status(),
                StatusCode::NOT_FOUND
            );
        }
        assert_eq!(proxy.shared.original_leases.lock().unwrap().len(), 1);
        proxy.release_apple_local_playback(second["_playbackLease"].as_str().unwrap());
        assert!(proxy.shared.original_leases.lock().unwrap().is_empty());
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn dropped_encoded_response_releases_original_workers() {
        let original = Original::new(&vec![1; 8 * 1024 * 1024], "mp3");
        let proxy = MediaProxy::start().await.unwrap();
        let prepared = proxy
            .prepare_apple_local_playback(json!({"url":original.url()}))
            .await
            .unwrap();
        let url = prepared["url"].as_str().unwrap();
        let client = client();
        drop(client.get(url).send().await.unwrap());
        tokio::time::timeout(Duration::from_secs(5), async {
            while proxy.shared.flac_workers.available_permits() != 4 {
                tokio::task::yield_now().await;
            }
        })
        .await
        .unwrap();
        assert_eq!(
            client
                .get(url)
                .header("range", "bytes=0-3")
                .send()
                .await
                .unwrap()
                .bytes()
                .await
                .unwrap()
                .as_ref(),
            &[1; 4]
        );
    }
}
