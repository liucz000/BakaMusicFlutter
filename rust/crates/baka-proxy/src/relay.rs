//! Ordinary remote audio and HLS stay behind the same volatile Stream permit.
//! No audio is copied to application storage. Only bounded manifests are buffered.
use super::*;
use reqwest::header;

const MAX_PLAYLIST: usize = 1024 * 1024;
const MAX_PLAYLIST_LINKS: usize = 512;

impl MediaProxy {
    pub fn protect_playback(
        &self,
        mut source: Value,
        guard: &WorkspaceRequestGuard,
    ) -> Result<Value> {
        let raw = source["url"].as_str().ok_or("Missing media URL")?;
        let src = checked_url(raw)?;
        if src.host_str() == Some("127.0.0.1") && src.port() == Some(self.port) {
            // Only already registered decoder sessions may bypass the relay.
            let path = src
                .path()
                .strip_prefix("/stream/")
                .ok_or("Invalid media loopback URL")?;
            let token = path.split('.').next().unwrap_or_default();
            if !self
                .shared
                .sessions
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .contains_key(token)
            {
                return Err("media_session_expired".into());
            }
        } else {
            let session = Arc::new(Session {
                src,
                headers: source_headers(&source)?,
                decoder: Decoder::Relay,
                total: 0,
                mime: "application/octet-stream",
                policy: Mutex::new(None),
            });
            let extension = if session.src.path().to_ascii_lowercase().ends_with(".m3u8")
                || source["mimeType"]
                    .as_str()
                    .is_some_and(|mime| mime.to_ascii_lowercase().contains("mpegurl"))
            {
                "m3u8"
            } else {
                "audio"
            };
            source = self.register(source, session, extension)?;
        }
        if source["compatibilitySource"].is_object() {
            source["compatibilitySource"] =
                self.protect_playback(source["compatibilitySource"].take(), guard)?;
        }
        self.bind_playback_policy(&source, guard)?;
        Ok(source)
    }
}

fn checked_url(raw: &str) -> Result<Url> {
    let url = Url::parse(raw).map_err(|_| "Invalid media URL")?;
    if !matches!(url.scheme(), "http" | "https")
        || url.host_str().is_none()
        || !url.username().is_empty()
        || url.password().is_some()
    {
        return Err("Media requires HTTP(S) without embedded credentials".into());
    }
    Ok(url)
}

pub(super) async fn serve(
    shared: Arc<Shared>,
    session: Arc<Session>,
    method: Method,
    headers: HeaderMap,
) -> Response {
    let admission = match session.admission() {
        Ok(Some(value)) => value,
        _ => return StatusCode::FORBIDDEN.into_response(),
    };
    let body_admission = match session.admission() {
        Ok(Some(value)) => value,
        _ => return StatusCode::FORBIDDEN.into_response(),
    };
    let client = session.client(&shared.client);
    let result = admission.run(async {
        let mut request = client.request(method.clone(), session.src.clone())
            .headers(session.headers.clone()).header(header::ACCEPT_ENCODING, "identity");
        if let Some(range) = headers.get(header::RANGE) {
            request = request.header(header::RANGE, range);
        }
        let mut upstream = request.send().await.map_err(|error| {
            use std::error::Error;
            let mut source: Option<&(dyn Error + 'static)> = Some(&error);
            let mut os_code = None;
            while let Some(current) = source {
                if let Some(io) = current.downcast_ref::<std::io::Error>() { os_code = io.raw_os_error(); }
                source = current.source();
            }
            format!("Media relay request failed (connect={}, timeout={}, os={os_code:?})", error.is_connect(), error.is_timeout())
        })?;
        let status = upstream.status();
        if upstream.headers().get(header::CONTENT_ENCODING).is_some_and(|value| value != "identity") {
            return Err("Encoded media ignored the identity transport contract".into());
        }
        if upstream.content_length().is_some_and(|length| length > MAX_MEDIA) {
            return Err("Media relay exceeds limit".into());
        }
        let mime = upstream.headers().get(header::CONTENT_TYPE)
            .and_then(|value| value.to_str().ok()).unwrap_or_default().to_ascii_lowercase();
        let path = upstream.url().path().to_ascii_lowercase();
        if mime.contains("dash+xml") || path.ends_with(".mpd") {
            return Err("Managed DASH manifest routing is not implemented".into());
        }
        let mut playlist = path.ends_with(".m3u8") || mime.contains("mpegurl");
        let mut prefix = Vec::new();
        if method != Method::HEAD && status.is_success() {
            if let Some(chunk) = upstream.chunk().await.map_err(|_| "Media read failed")? {
                prefix.extend_from_slice(&chunk);
                // Do not trust a CDN MIME label. A fragmented magic prefix must
                // not hide a playlist whose later segment URLs escape the relay.
                loop {
                    let trimmed = prefix.strip_prefix(&[0xef, 0xbb, 0xbf]).unwrap_or(&prefix).trim_ascii_start();
                    let incomplete = (trimmed.len() < 7 && b"#EXTM3U".starts_with(trimmed))
                        || (prefix.len() < 3 && [0xef, 0xbb, 0xbf].starts_with(&prefix))
                        || (trimmed.len() < 5 && b"<?xml".starts_with(trimmed))
                        || (trimmed.len() < 4 && b"<MPD".starts_with(trimmed));
                    if !incomplete || prefix.len() >= 64 { break; }
                    let Some(chunk) = upstream.chunk().await.map_err(|_| "Media read failed")? else { break };
                    prefix.extend_from_slice(&chunk);
                }
                let trimmed = prefix.strip_prefix(&[0xef, 0xbb, 0xbf]).unwrap_or(&prefix).trim_ascii_start();
                playlist |= trimmed.starts_with(b"#EXTM3U");
                if trimmed.starts_with(b"<?xml") || trimmed.starts_with(b"<MPD") {
                    return Err("Managed XML/DASH routing is not implemented".into());
                }
            }
        }
        let mut output_headers = HeaderMap::new();
        for name in [header::CONTENT_TYPE, header::CONTENT_LENGTH, header::CONTENT_RANGE,
            header::ACCEPT_RANGES, header::CONTENT_ENCODING] {
            if let Some(value) = upstream.headers().get(&name) {
                output_headers.insert(name, value.clone());
            }
        }
        let body = if method == Method::HEAD {
            Body::empty()
        } else if status.is_success() && playlist {
            if status == StatusCode::PARTIAL_CONTENT {
                return Err("Partial HLS playlists are not supported".into());
            }
            if upstream.content_length().is_some_and(|length| length > MAX_PLAYLIST as u64) {
                return Err("HLS playlist exceeds limit".into());
            }
            let base = upstream.url().clone();
            let mut bytes = prefix;
            if bytes.len() > MAX_PLAYLIST { return Err("HLS playlist exceeds limit".into()); }
            while let Some(chunk) = upstream.chunk().await.map_err(|_| "HLS read failed")? {
                if bytes.len() + chunk.len() > MAX_PLAYLIST { return Err("HLS playlist exceeds limit".into()); }
                bytes.extend_from_slice(&chunk);
            }
            let text = std::str::from_utf8(&bytes).map_err(|_| "Invalid HLS UTF-8")?;
            let rewritten = rewrite_playlist(&shared, &session, &base, text)?;
            output_headers.remove(header::CONTENT_ENCODING);
            output_headers.insert(header::CONTENT_TYPE, HeaderValue::from_static("application/vnd.apple.mpegurl"));
            output_headers.insert(header::CONTENT_LENGTH, HeaderValue::from_str(&rewritten.len().to_string()).unwrap());
            Body::from(rewritten)
        } else {
            let active_session = session.clone();
            let stream = async_stream::try_stream! {
                let _active_session = active_session;
                let mut count = prefix.len() as u64;
                if count > MAX_MEDIA { Err(std::io::Error::other("Media relay exceeds limit"))?; }
                if !prefix.is_empty() { yield Bytes::from(prefix); }
                while let Some(chunk) = upstream.chunk().await.map_err(std::io::Error::other)? {
                    count += chunk.len() as u64;
                    if count > MAX_MEDIA { Err(std::io::Error::other("Media relay exceeds limit"))?; }
                    yield chunk;
                }
            };
            Body::from_stream(Box::pin(stream) as std::pin::Pin<Box<dyn futures_core::Stream<Item = std::result::Result<Bytes, std::io::Error>> + Send>>)
        };
        let mut response = Response::new(guarded_body(body_admission, body));
        *response.status_mut() = status;
        *response.headers_mut() = output_headers;
        response.headers_mut().insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
        response.headers_mut().insert("access-control-allow-origin", HeaderValue::from_static("*"));
        Ok(response)
    }).await;
    result.unwrap_or_else(|_error| {
        #[cfg(debug_assertions)]
        eprintln!("Media relay failed: {_error}");
        (StatusCode::BAD_GATEWAY, "Media upstream failed").into_response()
    })
}

fn rewrite_playlist(
    shared: &Shared,
    session: &Arc<Session>,
    base: &Url,
    text: &str,
) -> Result<String> {
    if !text.trim_start_matches('\u{feff}').starts_with("#EXTM3U") {
        return Err("Invalid HLS playlist".into());
    }
    let policy = session
        .policy
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .as_ref()
        .cloned()
        .ok_or("Missing HLS policy")?;
    let mut count = 0;
    let mut output = String::new();
    let mut links: HashMap<String, String> = HashMap::new();
    let mut link = |raw: &str| -> Result<String> {
        if raw.contains("{$") {
            return Err("HLS variable routing is not implemented".into());
        }
        if let Some(value) = links.get(raw) {
            return Ok(value.clone());
        }
        count += 1;
        if count > MAX_PLAYLIST_LINKS {
            return Err("Too many HLS links".into());
        }
        let url = base.join(raw).map_err(|_| "Invalid HLS URL")?;
        checked_url(url.as_str())?;
        let mut headers = session.headers.clone();
        if url.origin() != session.src.origin() {
            headers.remove(header::AUTHORIZATION);
            headers.remove(header::COOKIE);
        }
        let extension = if url.path().to_ascii_lowercase().ends_with(".m3u8") {
            "m3u8"
        } else {
            "audio"
        };
        let child = Arc::new(Session {
            src: url,
            headers,
            decoder: Decoder::Relay,
            total: 0,
            mime: "application/octet-stream",
            policy: Mutex::new(Some(policy.clone())),
        });
        let source = policy.guard.publish(|| {
            register(
                shared,
                serde_json::json!({}),
                child,
                extension,
                Some(session.clone()),
            )
        })?;
        let value = source["url"].as_str().unwrap().to_owned();
        links.insert(raw.to_owned(), value.clone());
        Ok(value)
    };
    for line in text.trim_start_matches('\u{feff}').lines() {
        if line.starts_with('#') {
            let mut rest = line;
            while let Some(offset) = rest.find("URI=") {
                if !rest[offset + 4..].starts_with('"') {
                    return Err("HLS URI must be quoted".into());
                }
                output.push_str(&rest[..offset + 5]);
                rest = &rest[offset + 5..];
                let end = rest.find('"').ok_or("Invalid HLS URI attribute")?;
                output.push_str(&link(&rest[..end])?);
                output.push('"');
                rest = &rest[end + 1..];
            }
            output.push_str(rest);
        } else if !line.trim().is_empty() {
            output.push_str(&link(line.trim())?);
        }
        output.push('\n');
    }
    if output.len() > MAX_PLAYLIST * 2 {
        return Err("Rewritten HLS exceeds limit".into());
    }
    Ok(output)
}

#[cfg(test)]
mod tests {
    use super::*;
    use baka_core::workspace::NetworkCapability;
    use baka_plugin_host::workspace_transport::WorkspaceTransport;
    use serde_json::json;

    #[tokio::test]
    async fn live_playlist_ancestors_survive_ttl_but_orphans_are_reclaimed() {
        let gate = WorkspaceTransport::default();
        let command = |value| gate.command(json!({"version":1,"command":value})).unwrap();
        command(json!({"op":"restore","preferences":null}));
        let revision = command(json!({"op":"snapshot"}))["revision"].clone();
        command(json!({"op":"commit","revision":revision,
            "transition":{"type":"unlock","confirmed":true}}));
        let revision = command(json!({"op":"snapshot"}))["revision"].clone();
        command(json!({"op":"commit","revision":revision,
            "transition":{"type":"switch","mode":"online"}}));
        let guard = gate.admit(NetworkCapability::Stream).unwrap().guard();
        let proxy = MediaProxy::start().await.unwrap();
        let source = proxy
            .protect_playback(json!({"url":"https://example.test/master.m3u8"}), &guard)
            .unwrap();
        let token = |url: &str| {
            Url::parse(url)
                .unwrap()
                .path()
                .trim_start_matches("/stream/")
                .split('.')
                .next()
                .unwrap()
                .to_owned()
        };
        let root_token = token(source["url"].as_str().unwrap());
        let root = proxy.shared.sessions.lock().unwrap()[&root_token]
            .session
            .clone();
        let child = rewrite_playlist(
            &proxy.shared,
            &root,
            &root.src,
            "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=64000\nlive.m3u8\n",
        )
        .unwrap();
        let child_token = token(child.lines().find(|line| !line.starts_with('#')).unwrap());
        drop(root);
        {
            let mut sessions = proxy.shared.sessions.lock().unwrap();
            // Simulate a master loaded more than 30 minutes ago; its live
            // variant remains in use. No wall-clock sleep is necessary.
            sessions.get_mut(&root_token).unwrap().touched =
                Instant::now() - TTL - Duration::from_secs(1);
        }
        proxy
            .protect_playback(json!({"url":"https://example.test/other.mp3"}), &guard)
            .unwrap();
        assert!(
            proxy
                .shared
                .sessions
                .lock()
                .unwrap()
                .contains_key(&root_token)
        );
        {
            let mut sessions = proxy.shared.sessions.lock().unwrap();
            sessions.remove(&child_token);
        }
        proxy
            .protect_playback(json!({"url":"https://example.test/next.mp3"}), &guard)
            .unwrap();
        assert!(
            !proxy
                .shared
                .sessions
                .lock()
                .unwrap()
                .contains_key(&root_token)
        );
        assert!(proxy.shared.sessions.lock().unwrap().len() <= MAX_SESSIONS);
    }
}
