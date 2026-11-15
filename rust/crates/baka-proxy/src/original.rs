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

impl MediaProxy {
    pub async fn prepare_apple_local_playback(&self, source: Value) -> Result<Value> {
        let src = Url::parse(source["url"].as_str().ok_or("Missing original audio URL")?)
            .map_err(|_| "Invalid original audio URL")?;
        if src.scheme() != "file" {
            return Ok(source);
        }
        let path = src
            .to_file_path()
            .map_err(|_| "Invalid original audio URL")?;
        let ticket = baka_original_io::scope::ticket(&path);
        let scope = ticket
            .acquire()
            .map_err(|_| "Original directory unavailable")?;
        let mut source = self.prepare_apple_playback(source).await?;
        let mut layout = tokio::task::spawn_blocking(move || {
            baka_original_io::with_read(&path, |actual| Layout::inspect(&File::open(actual)?))
        })
        .await
        .map_err(|_| "Original audio worker failed")?
        .map_err(|_| "Original audio unavailable")?;
        layout.ticket = ticket;
        let (mime, extension) = match src
            .path()
            .rsplit('.')
            .next()
            .unwrap_or("")
            .to_ascii_lowercase()
            .as_str()
        {
            "m4a" | "mp4" => ("audio/mp4", "m4a"),
            "mp3" => ("audio/mpeg", "mp3"),
            "flac" => ("audio/flac", "flac"),
            "aac" => ("audio/aac", "aac"),
            "ac4" => ("audio/ac4", "ac4"),
            "wav" => ("audio/wav", "wav"),
            "ogg" | "opus" => ("audio/ogg", "ogg"),
            "aif" | "aiff" => ("audio/aiff", "aiff"),
            _ => ("application/octet-stream", "bin"),
        };
        let session = Arc::new(Session {
            src,
            headers: HeaderMap::new(),
            total: layout.size,
            decoder: Decoder::Original(layout),
            mime,
            policy: Mutex::new(None),
        });
        // Keep the lazy Rust AC-4 candidate and all encoded-source metadata.
        source = self.register(source, session, extension)?;
        // Pin both system and lazy decoder candidates until the player replaces
        // this source. Buffered/paused playback must survive proxy TTL sweeps.
        let lease = source["url"]
            .as_str()
            .ok_or("Missing original stream")?
            .to_owned();
        let sessions = self
            .shared
            .sessions
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let mut leases = self
            .shared
            .original_leases
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        if leases.len() >= 64 {
            return Err("Original player leases busy".into());
        }
        let mut retained = Vec::new();
        for candidate in [Some(&source), source.get("compatibilitySource")]
            .into_iter()
            .flatten()
        {
            let url = Url::parse(
                candidate["url"]
                    .as_str()
                    .ok_or("Missing original candidate")?,
            )
            .map_err(|_| "Invalid original candidate")?;
            let token = url
                .path()
                .rsplit('/')
                .next()
                .unwrap_or("")
                .split('.')
                .next()
                .unwrap_or("");
            retained.push(
                sessions
                    .get(token)
                    .ok_or("Original candidate expired")?
                    .session
                    .clone(),
            );
        }
        leases.insert(
            lease.clone(),
            Lease {
                sessions: retained,
                _scope: scope,
            },
        );
        source["_applePlaybackLease"] = Value::String(lease);
        Ok(source)
    }

    /// Idempotent. In-flight HTTP bodies retain their own session until closed.
    pub fn release_apple_local_playback(&self, lease: &str) {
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
}

pub(super) async fn validate(session: Arc<Session>) -> Result<()> {
    let Decoder::Original(layout) = &session.decoder else {
        return Ok(());
    };
    let layout = layout.clone();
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
    let path = session
        .src
        .to_file_path()
        .map_err(|_| "Invalid original file URL")?;
    let scope = layout
        .ticket
        .acquire()
        .map_err(|_| "Original directory unavailable")?;
    let permit = shared
        .flac_workers
        .clone()
        .try_acquire_owned()
        .map_err(|_| "Original audio workers busy")?;
    let (sender, mut receiver) = mpsc::channel(2);
    tokio::task::spawn_blocking(move || {
        let _permit = permit;
        let _scope = scope;
        let _session = session;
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
                [prepared["_applePlaybackLease"].as_str().unwrap()]
            .sessions
            .len(),
            2
        );
        proxy.release_apple_local_playback(prepared["_applePlaybackLease"].as_str().unwrap());
        proxy.release_apple_local_playback(prepared["_applePlaybackLease"].as_str().unwrap());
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
        proxy.release_apple_local_playback(second["_applePlaybackLease"].as_str().unwrap());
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
