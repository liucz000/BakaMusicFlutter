//! Loopback URLs expose plaintext without downloading the complete encrypted file.
//! Decoders and upstream credentials stay in Rust; consumers use ordinary HTTP Range.

mod flac;
mod vorbis;

use axum::{
    Router,
    body::{Body, Bytes},
    extract::{Path, State},
    http::{HeaderMap, HeaderValue, Method, StatusCode},
    response::{IntoResponse, Response},
    routing::any,
};
use baka_crypto::{CencDecoder, Qmc2Decoder, decrypt_ekey};
use reqwest::{Client, Url};
use serde_json::Value;
use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};
use tokio::{net::TcpListener, sync::oneshot, task::JoinHandle};

const MAX_LAYOUT: u64 = 32 * 1024 * 1024;
const MAX_MEDIA: u64 = 2 * 1024 * 1024 * 1024;
const TTL: Duration = Duration::from_secs(30 * 60);
const MAX_SESSIONS: usize = 256;

type Result<T> = std::result::Result<T, String>;

enum Decoder {
    Qmc(Qmc2Decoder),
    Flac(flac::Layout),
    Vorbis(vorbis::Layout),
    Cenc {
        decoder: CencDecoder,
        mdat_offset: u64,
    },
}

struct Session {
    src: Url,
    headers: HeaderMap,
    decoder: Decoder,
    total: u64,
    mime: &'static str,
}

struct Entry {
    session: Arc<Session>,
    touched: Instant,
}

struct Shared {
    client: Client,
    sessions: Mutex<HashMap<String, Entry>>,
    flac_workers: Arc<tokio::sync::Semaphore>,
}

/// Own for the lifetime of the playback engine. Dropping closes the listener.
pub struct MediaProxy {
    shared: Arc<Shared>,
    port: u16,
    shutdown: Option<oneshot::Sender<()>>,
    sweep: JoinHandle<()>,
}

impl Drop for MediaProxy {
    fn drop(&mut self) {
        if let Some(shutdown) = self.shutdown.take() {
            let _ = shutdown.send(());
        }
        self.sweep.abort();
    }
}

impl MediaProxy {
    pub async fn start() -> Result<Self> {
        let client = Client::builder()
            .no_proxy()
            .no_gzip()
            .no_brotli()
            .no_deflate()
            .no_zstd()
            .connect_timeout(Duration::from_secs(15))
            .read_timeout(Duration::from_secs(30))
            .redirect(reqwest::redirect::Policy::limited(5))
            .build()
            .map_err(|_| "Cannot create media client")?;
        let shared = Arc::new(Shared {
            client,
            sessions: Mutex::new(HashMap::new()),
            flac_workers: Arc::new(tokio::sync::Semaphore::new(4)),
        });
        let listener = TcpListener::bind("127.0.0.1:0")
            .await
            .map_err(|_| "Cannot bind media proxy")?;
        let port = listener
            .local_addr()
            .map_err(|_| "Cannot inspect media listener")?
            .port();
        let router = Router::new()
            .route("/stream/{token}", any(serve))
            .with_state(shared.clone());
        let (shutdown, closed) = oneshot::channel();
        tokio::spawn(async move {
            let _ = axum::serve(listener, router)
                .with_graceful_shutdown(async {
                    let _ = closed.await;
                })
                .await;
        });
        let weak = Arc::downgrade(&shared);
        let sweep = tokio::spawn(async move {
            let mut timer = tokio::time::interval(Duration::from_secs(60));
            loop {
                timer.tick().await;
                let Some(shared) = weak.upgrade() else {
                    break;
                };
                shared
                    .sessions
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .retain(|_, entry| {
                        entry.touched.elapsed() < TTL || Arc::strong_count(&entry.session) > 1
                    });
            }
        });
        Ok(Self {
            shared,
            port,
            shutdown: Some(shutdown),
            sweep,
        })
    }

    pub fn needs_proxy(source: &Value) -> bool {
        ["ekey", "cek"]
            .iter()
            .any(|name| source.get(name).is_some_and(|v| !v.is_null() && v != ""))
    }

    /// Apply the MusicFree/BakaMusic ekey/cek result contract before returning to Dart.
    pub async fn resolve(&self, source: Value) -> Result<Value> {
        if !Self::needs_proxy(&source) {
            return Ok(source);
        }
        let raw_url = source
            .get("url")
            .and_then(Value::as_str)
            .ok_or("Missing encrypted media URL")?;
        let src = Url::parse(raw_url).map_err(|_| "Invalid encrypted media URL")?;
        if !["http", "https"].contains(&src.scheme())
            || src.host_str().is_none()
            || !src.username().is_empty()
            || src.password().is_some()
        {
            return Err(
                "Encrypted media requires an HTTP(S) URL without embedded credentials".into(),
            );
        }
        let headers = source_headers(&source)?;
        let (decoder, total, mime, extension) = if let Some(ekey) = source
            .get("ekey")
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
        {
            let ekey = ekey.trim();
            if !ekey.is_ascii() || ekey.len() > 16384 {
                return Err("Invalid QMC ekey".into());
            }
            // Keep valid long V2 keys intact; provider-wrapped V1 keys use the reference tail rule.
            let key = decrypt_ekey(ekey)
                .or_else(|| {
                    (ekey.len() > 704)
                        .then(|| decrypt_ekey(&ekey[ekey.len() - 704..]))
                        .flatten()
                })
                .filter(|k| !k.is_empty())
                .ok_or("Failed to decrypt QMC ekey")?;
            let (_, total) = fetch(&self.shared.client, &src, &headers, 0, 1, MAX_LAYOUT).await?;
            let path = src.path().to_ascii_lowercase();
            let (mime, ext) = if path.ends_with(".mgg") || path.ends_with(".ogg") {
                ("audio/ogg", "ogg")
            } else if path.ends_with(".mmp4") || path.ends_with(".m4a") {
                ("audio/mp4", "m4a")
            } else {
                ("audio/flac", "flac")
            };
            (Decoder::Qmc(Qmc2Decoder::new(&key)), total, mime, ext)
        } else {
            let cek = source
                .get("cek")
                .and_then(Value::as_str)
                .ok_or("Invalid CENC key")?
                .trim();
            let key: [u8; 16] = hex::decode(cek)
                .map_err(|_| "Invalid CENC key")?
                .try_into()
                .map_err(|_| "Invalid CENC key length")?;
            let (ftyp, moov, offset, size) = discover(&self.shared.client, &src, &headers).await?;
            let decoder = CencDecoder::new(&ftyp, &moov, &key, offset, size);
            if !decoder.ok() {
                return Err(format!("CENC: {}", decoder.error()));
            }
            let total = decoder.output_total_size();
            (
                Decoder::Cenc {
                    decoder,
                    mdat_offset: offset,
                },
                total,
                "audio/mp4",
                "m4a",
            )
        };
        if total == 0 || total > MAX_MEDIA {
            return Err("Unsupported media length".into());
        }
        let session = Arc::new(Session {
            src,
            headers,
            decoder,
            total,
            mime,
        });
        self.register(source, session, extension)
    }

    fn register(&self, mut source: Value, session: Arc<Session>, extension: &str) -> Result<Value> {
        let mut random = [0u8; 16];
        getrandom::getrandom(&mut random).map_err(|_| "Cannot create stream token")?;
        let token = hex::encode(random);
        {
            let mut sessions = self
                .shared
                .sessions
                .lock()
                .unwrap_or_else(|e| e.into_inner());
            sessions.retain(|_, e| e.touched.elapsed() < TTL || Arc::strong_count(&e.session) > 1);
            if sessions.len() >= MAX_SESSIONS {
                let oldest = sessions
                    .iter()
                    .filter(|(_, e)| Arc::strong_count(&e.session) == 1)
                    .min_by_key(|(_, e)| e.touched)
                    .map(|(k, _)| k.clone())
                    .ok_or("All media sessions are busy")?;
                sessions.remove(&oldest);
            }
            sessions.insert(
                token.clone(),
                Entry {
                    session,
                    touched: Instant::now(),
                },
            );
        }
        let object = source.as_object_mut().ok_or("Invalid media source")?;
        object.insert(
            "url".into(),
            Value::String(format!(
                "http://127.0.0.1:{}/stream/{token}.{extension}",
                self.port
            )),
        );
        object.remove("ekey");
        object.remove("cek");
        object.remove("userAgent");
        object.insert("headers".into(), serde_json::json!({}));
        Ok(source)
    }
}

fn source_headers(source: &Value) -> Result<HeaderMap> {
    let mut headers = HeaderMap::new();
    if let Some(value) = source.get("headers").filter(|v| !v.is_null()) {
        let object = value.as_object().ok_or("Invalid media headers")?;
        if object.len() > 64 {
            return Err("Too many media headers".into());
        }
        for (name, value) in object {
            let name = reqwest::header::HeaderName::from_bytes(name.as_bytes())
                .map_err(|_| "Invalid media header name")?;
            if [
                "host",
                "range",
                "accept-encoding",
                "connection",
                "content-length",
                "transfer-encoding",
            ]
            .contains(&name.as_str())
            {
                continue;
            }
            let value = value.as_str().ok_or("Invalid media header value")?;
            headers.insert(
                name,
                HeaderValue::from_str(value).map_err(|_| "Invalid media header value")?,
            );
        }
    }
    if !headers.contains_key("user-agent") {
        if let Some(agent) = source.get("userAgent").and_then(Value::as_str) {
            headers.insert(
                "user-agent",
                HeaderValue::from_str(agent).map_err(|_| "Invalid user agent")?,
            );
        }
    }
    headers.insert("accept-encoding", HeaderValue::from_static("identity"));
    Ok(headers)
}

fn content_range(value: &str) -> Option<(u64, u64, u64)> {
    let (unit, value) = value.split_once(' ')?;
    if !unit.eq_ignore_ascii_case("bytes") {
        return None;
    }
    let (range, total) = value.split_once('/')?;
    let (start, end) = range.split_once('-')?;
    let (start, end, total) = (start.parse().ok()?, end.parse().ok()?, total.parse().ok()?);
    (start <= end && end < total).then_some((start, end, total))
}

async fn upstream(
    client: &Client,
    src: &Url,
    headers: &HeaderMap,
    start: u64,
    end: u64,
) -> Result<(reqwest::Response, u64, u64)> {
    let response = client
        .get(src.clone())
        .headers(headers.clone())
        .header("range", format!("bytes={start}-{end}"))
        .send()
        .await
        .map_err(|_| "Upstream media request failed")?;
    if response
        .headers()
        .get("content-encoding")
        .is_some_and(|h| h != "identity")
    {
        return Err("Encoded upstream media is unsupported".into());
    }
    let (total, skip) = match response.status() {
        StatusCode::PARTIAL_CONTENT => {
            let (a, b, total) = response
                .headers()
                .get("content-range")
                .and_then(|v| v.to_str().ok())
                .and_then(content_range)
                .ok_or("Invalid upstream Content-Range")?;
            if a != start || b != end.min(total - 1) {
                return Err("Upstream Content-Range does not match request".into());
            }
            if response.content_length().is_some_and(|n| n != b - a + 1) {
                return Err("Invalid upstream Content-Length".into());
            }
            (total, 0)
        }
        StatusCode::OK => (
            response
                .content_length()
                .ok_or("Upstream media length is unavailable")?,
            start,
        ),
        _ => {
            return Err(format!(
                "Upstream media status {}",
                response.status().as_u16()
            ));
        }
    };
    if total == 0 || total > MAX_MEDIA || start >= total {
        return Err("Unsupported upstream media length".into());
    }
    Ok((response, total, skip))
}

async fn fetch(
    client: &Client,
    src: &Url,
    headers: &HeaderMap,
    start: u64,
    size: u64,
    limit: u64,
) -> Result<(Vec<u8>, u64)> {
    if size == 0 || size > limit {
        return Err("Invalid layout range".into());
    }
    let end = start.checked_add(size - 1).ok_or("Layout range overflow")?;
    let (mut response, total, mut skip) = upstream(client, src, headers, start, end).await?;
    let mut remaining = size.min(total - start);
    let mut out = Vec::with_capacity(remaining as usize);
    let mut received = 0u64;
    while remaining > 0 {
        let chunk = response
            .chunk()
            .await
            .map_err(|_| "Layout read failed")?
            .ok_or("Truncated layout response")?;
        received += chunk.len() as u64;
        if received > limit {
            return Err("Layout response exceeds limit".into());
        }
        let discard = skip.min(chunk.len() as u64) as usize;
        skip -= discard as u64;
        let data = &chunk[discard..];
        let n = remaining.min(data.len() as u64) as usize;
        out.extend_from_slice(&data[..n]);
        remaining -= n as u64;
    }
    Ok((out, total))
}

async fn discover(
    client: &Client,
    src: &Url,
    headers: &HeaderMap,
) -> Result<(Vec<u8>, Vec<u8>, u64, u64)> {
    let (probe, total) = fetch(client, src, headers, 0, 256 * 1024, MAX_LAYOUT).await?;
    let mut offset = 0u64;
    let mut ftyp = None;
    let mut moov = None;
    let mut mdat = None;
    for _ in 0..4096 {
        if offset + 8 > total {
            break;
        }
        let head = if offset + 16 <= probe.len() as u64 {
            probe[offset as usize..offset as usize + 16].to_vec()
        } else {
            fetch(client, src, headers, offset, 16, MAX_LAYOUT).await?.0
        };
        if head.len() < 8 {
            return Err("Truncated MP4 box".into());
        }
        let size32 = u32::from_be_bytes(head[..4].try_into().unwrap());
        let (size, header) = match size32 {
            0 => (total - offset, 8),
            1 if head.len() >= 16 => (u64::from_be_bytes(head[8..16].try_into().unwrap()), 16),
            1 => return Err("Truncated extended MP4 box".into()),
            n => (n as u64, 8),
        };
        if size < header || size > total - offset {
            return Err("Invalid MP4 box size".into());
        }
        match &head[4..8] {
            b"ftyp" | b"moov" => {
                if size > MAX_LAYOUT {
                    return Err("MP4 layout exceeds limit".into());
                }
                let bytes = if offset + size <= probe.len() as u64 {
                    probe[offset as usize..(offset + size) as usize].to_vec()
                } else {
                    fetch(client, src, headers, offset, size, MAX_LAYOUT)
                        .await?
                        .0
                };
                if bytes.len() as u64 != size {
                    return Err("Truncated MP4 layout".into());
                }
                if &head[4..8] == b"ftyp" {
                    ftyp = Some(bytes);
                } else {
                    moov = Some(bytes);
                }
            }
            b"mdat" => {
                mdat = Some((offset + header, size - header));
            }
            _ => {}
        }
        if ftyp.is_some() && moov.is_some() && mdat.is_some() {
            break;
        }
        offset += size;
    }
    let (offset, size) = mdat.ok_or("MP4 mdat not found")?;
    Ok((
        ftyp.unwrap_or_default(),
        moov.ok_or("MP4 moov not found")?,
        offset,
        size,
    ))
}

fn parse_range(value: Option<&str>, total: u64) -> Option<(u64, u64)> {
    let Some(value) = value else {
        return Some((0, total.checked_sub(1)?));
    };
    let (unit, value) = value.split_once('=')?;
    if !unit.eq_ignore_ascii_case("bytes") {
        return None;
    }
    let (start, end) = value.split_once('-')?;
    let (start, end) = if start.is_empty() {
        let suffix: u64 = end.parse().ok()?;
        if suffix == 0 {
            return None;
        }
        (total.saturating_sub(suffix), total.checked_sub(1)?)
    } else {
        (
            start.parse().ok()?,
            if end.is_empty() {
                total.checked_sub(1)?
            } else {
                end.parse::<u64>().ok()?.min(total.checked_sub(1)?)
            },
        )
    };
    (start <= end && end < total).then_some((start, end))
}

async fn serve(
    State(shared): State<Arc<Shared>>,
    Path(path): Path<String>,
    method: Method,
    headers: HeaderMap,
) -> Response {
    if method == Method::OPTIONS {
        return (
            StatusCode::NO_CONTENT,
            [
                ("access-control-allow-origin", "*"),
                ("access-control-allow-methods", "GET, HEAD, OPTIONS"),
                ("access-control-allow-headers", "Range"),
            ],
        )
            .into_response();
    }
    if method != Method::GET && method != Method::HEAD {
        return StatusCode::METHOD_NOT_ALLOWED.into_response();
    }
    let token = path.split('.').next().unwrap_or("");
    let session = {
        let mut sessions = shared.sessions.lock().unwrap_or_else(|e| e.into_inner());
        match sessions.get_mut(token) {
            Some(entry)
                if entry.touched.elapsed() < TTL || Arc::strong_count(&entry.session) > 1 =>
            {
                entry.touched = Instant::now();
                Some(entry.session.clone())
            }
            _ => None,
        }
    };
    let Some(session) = session else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let range = headers.get("range");
    let parsed = if range.is_some_and(|v| v.to_str().is_err()) {
        None
    } else {
        parse_range(range.and_then(|v| v.to_str().ok()), session.total)
    };
    let Some((start, end)) = parsed else {
        return (
            StatusCode::RANGE_NOT_SATISFIABLE,
            [("content-range", format!("bytes */{}", session.total))],
        )
            .into_response();
    };
    let body = if method == Method::HEAD {
        Body::empty()
    } else {
        let result = if let Decoder::Flac(layout) = &session.decoder {
            flac::stream(shared.clone(), session.clone(), layout.clone(), start, end).await
        } else if let Decoder::Vorbis(layout) = &session.decoder {
            vorbis::stream(shared.clone(), session.clone(), layout.clone(), start, end).await
        } else {
            stream_body(&shared.client, session.clone(), start, end).await
        };
        match result {
            Ok(body) => body,
            Err(_) => return (StatusCode::BAD_GATEWAY, "Media upstream failed").into_response(),
        }
    };
    let mut response = Response::new(body);
    *response.status_mut() = if range.is_some() {
        StatusCode::PARTIAL_CONTENT
    } else {
        StatusCode::OK
    };
    let h = response.headers_mut();
    h.insert("content-type", HeaderValue::from_static(session.mime));
    h.insert("accept-ranges", HeaderValue::from_static("bytes"));
    h.insert("access-control-allow-origin", HeaderValue::from_static("*"));
    h.insert("cache-control", HeaderValue::from_static("no-store"));
    h.insert(
        "content-length",
        HeaderValue::from_str(&(end - start + 1).to_string()).unwrap(),
    );
    if range.is_some() {
        h.insert(
            "content-range",
            HeaderValue::from_str(&format!("bytes {start}-{end}/{}", session.total)).unwrap(),
        );
    }
    response
}

async fn stream_body(client: &Client, session: Arc<Session>, start: u64, end: u64) -> Result<Body> {
    let (prefix, remote_start, remote_end, decrypt_offset) = match &session.decoder {
        Decoder::Flac(_) | Decoder::Vorbis(_) => return Err("Decoded audio uses the PCM worker".into()),
        Decoder::Qmc(_) => (Vec::new(), start, end, start),
        Decoder::Cenc {
            decoder,
            mdat_offset,
        } => {
            let header = decoder.header();
            let header_size = header.len() as u64;
            let prefix = if start < header_size {
                header[start as usize..(end + 1).min(header_size) as usize].to_vec()
            } else {
                Vec::new()
            };
            if end < header_size {
                return Ok(Body::from(prefix));
            }
            let relative = start.max(header_size) - header_size;
            (
                prefix,
                mdat_offset + relative,
                mdat_offset + end - header_size,
                relative,
            )
        }
    };
    let (mut response, _, mut skip) = upstream(
        client,
        &session.src,
        &session.headers,
        remote_start,
        remote_end,
    )
    .await?;
    let stream = async_stream::try_stream! {
        if !prefix.is_empty() { yield Bytes::from(prefix); }
        let mut remaining = remote_end - remote_start + 1;
        let mut offset = decrypt_offset;
        while remaining > 0 {
            let chunk = response.chunk().await.map_err(|_| std::io::Error::other("Media read failed"))?
                .ok_or_else(|| std::io::Error::other("Truncated media response"))?;
            let discard = skip.min(chunk.len() as u64) as usize; skip -= discard as u64;
            let n = remaining.min((chunk.len() - discard) as u64) as usize;
            if n == 0 { continue; }
            let mut bytes = chunk[discard..discard + n].to_vec();
            match &session.decoder {
                Decoder::Flac(_) | Decoder::Vorbis(_) => unreachable!("Decoded audio uses the PCM worker"),
                Decoder::Qmc(decoder) => decoder.decrypt(offset as usize, &mut bytes),
                Decoder::Cenc { decoder, .. } => decoder.decrypt(offset, &mut bytes),
            }
            offset += n as u64; remaining -= n as u64;
            yield Bytes::from(bytes);
        }
    };
    Ok(Body::from_stream(Box::pin(stream)
        as std::pin::Pin<
            Box<dyn futures_core::Stream<Item = std::result::Result<Bytes, std::io::Error>> + Send>,
        >))
}
