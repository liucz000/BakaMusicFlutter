//! Finite HLS downloads: TS or fMP4, master variants, byte ranges and AES-128.
//! Segment buffers are bounded; no manifest is ever saved as an MP4.
use super::*;
use aes::cipher::{BlockDecryptMut, KeyIvInit, block_padding::Pkcs7};
use m3u8_rs::{ByteRange, Key, KeyMethod, Playlist};

fn request(client: &Client, url: Url, source: &Value) -> reqwest::RequestBuilder {
    let mut request = client.get(url);
    if let Some(headers) = source["headers"].as_object() {
        for (name, value) in headers {
            if let Some(value) = value.as_str() {
                request = request.header(name, value);
            }
        }
    }
    request.header(header::ACCEPT_ENCODING, "identity")
}
async fn fetch(
    client: &Client,
    url: Url,
    source: &Value,
    job: &Job,
    range: Option<(u64, u64)>,
    limit: usize,
) -> Result<(Url, Vec<u8>), String> {
    let mut request = request(client, url, source);
    if let Some((start, length)) = range {
        let end = start
            .checked_add(length)
            .and_then(|n| n.checked_sub(1))
            .ok_or("invalid HLS range")?;
        request = request.header(header::RANGE, format!("bytes={start}-{end}"));
    }
    let mut response = network_wait(job, request.send())
        .await?
        .map_err(|_| "HLS request failed")?;
    if let Some((start, length)) = range {
        let expected = format!("bytes {start}-{}/", start + length - 1);
        if response.status() != reqwest::StatusCode::PARTIAL_CONTENT
            || !response
                .headers()
                .get(header::CONTENT_RANGE)
                .and_then(|v| v.to_str().ok())
                .unwrap_or("")
                .starts_with(&expected)
        {
            return Err("invalid HLS range response".into());
        }
    } else if response.status() != reqwest::StatusCode::OK {
        return Err(format!("HLS HTTP {}", response.status().as_u16()));
    }
    let final_url = response.url().clone();
    let length = response.content_length();
    let mut bytes = Vec::new();
    while let Some(chunk) = network_wait(job, response.chunk())
        .await?
        .map_err(|_| "HLS transfer failed")?
    {
        if bytes.len().saturating_add(chunk.len()) > limit {
            return Err("HLS segment exceeds memory bound".into());
        }
        bytes.extend_from_slice(&chunk);
    }
    if length.is_some_and(|n| n != bytes.len() as u64)
        || range.is_some_and(|(_, n)| n != bytes.len() as u64)
    {
        return Err("HLS truncated response".into());
    }
    Ok((final_url, bytes))
}
fn resolve(base: &Url, raw: &str) -> Result<Url, String> {
    let url = base.join(raw).map_err(|_| "invalid HLS URI")?;
    if !matches!(url.scheme(), "http" | "https") {
        return Err("invalid HLS URI scheme".into());
    }
    Ok(url)
}
fn range(
    spec: Option<&ByteRange>,
    url: &Url,
    previous: &mut Option<(String, u64)>,
) -> Result<Option<(u64, u64)>, String> {
    let Some(spec) = spec else {
        *previous = None;
        return Ok(None);
    };
    if spec.length == 0 {
        return Err("empty HLS range".into());
    }
    let offset = spec
        .offset
        .or_else(|| {
            previous
                .as_ref()
                .filter(|(u, _)| u == url.as_str())
                .map(|(_, end)| *end)
        })
        .ok_or("missing HLS byte-range offset")?;
    let end = offset
        .checked_add(spec.length)
        .ok_or("HLS range overflow")?;
    *previous = Some((url.to_string(), end));
    Ok(Some((offset, spec.length)))
}
async fn decrypt(
    bytes: Vec<u8>,
    key: Option<&Key>,
    sequence: u64,
    base: &Url,
    client: &Client,
    source: &Value,
    job: &Job,
    keys: &mut HashMap<String, Vec<u8>>,
) -> Result<Vec<u8>, String> {
    let Some(key) = key else {
        return Ok(bytes);
    };
    if key.method == KeyMethod::None {
        return Ok(bytes);
    }
    if key.method != KeyMethod::AES128 || key.keyformat.as_deref().is_some_and(|v| v != "identity")
    {
        return Err("mv_download_encryption_unsupported".into());
    }
    let url = resolve(base, key.uri.as_deref().ok_or("missing HLS key URI")?)?;
    if !keys.contains_key(url.as_str()) {
        let (_, bytes) = fetch(client, url.clone(), source, job, None, 16).await?;
        if bytes.len() != 16 {
            return Err("invalid HLS AES key".into());
        }
        keys.insert(url.to_string(), bytes);
    }
    let mut iv = [0u8; 16];
    if let Some(raw) = &key.iv {
        let raw = raw.trim_start_matches("0x").trim_start_matches("0X");
        if raw.is_empty() || raw.len() > 32 || !raw.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err("invalid HLS IV".into());
        }
        let padded = format!("{raw:0>32}");
        for (i, byte) in iv.iter_mut().enumerate() {
            *byte =
                u8::from_str_radix(&padded[i * 2..i * 2 + 2], 16).map_err(|_| "invalid HLS IV")?;
        }
    } else {
        iv[8..].copy_from_slice(&sequence.to_be_bytes());
    }
    cbc::Decryptor::<aes::Aes128>::new_from_slices(&keys[url.as_str()], &iv)
        .map_err(|_| "invalid HLS key")?
        .decrypt_padded_vec_mut::<Pkcs7>(&bytes)
        .map_err(|_| "HLS decryption failed".into())
}

pub(super) async fn download(
    client: &Client,
    initial: Url,
    source: &Value,
    job: &Job,
    file: &mut File,
) -> Result<(), String> {
    let mut url = initial;
    let mut playlist = None;
    for _ in 0..5 {
        let (base, bytes) = fetch(client, url.clone(), source, job, None, 2 * 1024 * 1024).await?;
        match m3u8_rs::parse_playlist_res(&bytes).map_err(|_| "invalid HLS playlist")? {
            Playlist::MediaPlaylist(media) => {
                playlist = Some((base, media));
                break;
            }
            Playlist::MasterPlaylist(master) => {
                let wanted = source["height"].as_u64().unwrap_or_else(|| {
                    let key = source["videoQuality"].as_str().unwrap_or("");
                    if key.contains("4k") {
                        2160
                    } else {
                        key.trim_end_matches('p').parse().unwrap_or(1080)
                    }
                });
                let mut variants: Vec<_> =
                    master.variants.iter().filter(|v| !v.is_i_frame).collect();
                variants.sort_by_key(|v| {
                    (
                        v.resolution.as_ref().map(|r| r.height).unwrap_or(0),
                        v.bandwidth,
                    )
                });
                let selected = variants
                    .iter()
                    .rev()
                    .find(|v| v.resolution.as_ref().is_none_or(|r| r.height <= wanted))
                    .or_else(|| variants.first())
                    .ok_or("empty HLS master")?;
                // Concatenation is lossless only when audio is multiplexed into
                // these segments. Never produce a silent download by discarding it.
                if selected.audio.as_ref().is_some_and(|group| {
                    master
                        .alternatives
                        .iter()
                        .any(|a| &a.group_id == group && a.uri.is_some())
                }) {
                    return Err("mv_download_requires_mux".into());
                }
                url = resolve(&base, &selected.uri)?;
            }
        }
    }
    let (base, media) = playlist.ok_or("HLS nesting limit")?;
    if !media.end_list || media.segments.is_empty() || media.segments.len() > 10000 {
        return Err("HLS requires a finite VOD playlist".into());
    }
    let mut keys = HashMap::new();
    let mut previous = None;
    let mut written_map = None;
    for (index, segment) in media.segments.iter().enumerate() {
        check(job)?;
        if segment.discontinuity {
            return Err("mv_download_requires_mux".into());
        }
        if let Some(map) = &segment.map {
            let map_url = resolve(&base, &map.uri)?;
            let map_range = range(map.byte_range.as_ref(), &map_url, &mut None)?;
            let identity = (map_url.to_string(), map_range);
            if written_map.as_ref().is_some_and(|v| v != &identity) {
                return Err("mv_download_requires_mux".into());
            }
            if written_map.is_none() {
                let (_, bytes) =
                    fetch(client, map_url, source, job, map_range, 16 * 1024 * 1024).await?;
                if segment
                    .key
                    .as_ref()
                    .is_some_and(|k| k.method == KeyMethod::AES128 && k.iv.is_none())
                {
                    return Err("encrypted HLS map requires IV".into());
                }
                let bytes = decrypt(
                    bytes,
                    segment.key.as_ref(),
                    media.media_sequence + index as u64,
                    &base,
                    client,
                    source,
                    job,
                    &mut keys,
                )
                .await?;
                file.write_all(&bytes).map_err(|_| "HLS write failed")?;
                job.received
                    .fetch_add(bytes.len() as u64, Ordering::Relaxed);
                written_map = Some(identity);
            }
        }
        let segment_url = resolve(&base, &segment.uri)?;
        let byte_range = range(segment.byte_range.as_ref(), &segment_url, &mut previous)?;
        let (_, bytes) = fetch(
            client,
            segment_url,
            source,
            job,
            byte_range,
            64 * 1024 * 1024,
        )
        .await?;
        let bytes = decrypt(
            bytes,
            segment.key.as_ref(),
            media.media_sequence + index as u64,
            &base,
            client,
            source,
            job,
            &mut keys,
        )
        .await?;
        if written_map.is_none()
            && (bytes.len() < 188
                || bytes.len() % 188 != 0
                || !bytes.chunks(188).all(|packet| packet[0] == 0x47))
        {
            return Err("invalid HLS TS segment".into());
        }
        file.write_all(&bytes).map_err(|_| "HLS write failed")?;
        job.received
            .fetch_add(bytes.len() as u64, Ordering::Relaxed);
    }
    job.total
        .store(job.received.load(Ordering::Relaxed), Ordering::Relaxed);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use aes::cipher::BlockEncryptMut;
    use std::net::TcpListener;
    #[test]
    fn master_relative_ranges_aes_and_ts_output() {
        let server = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = server.local_addr().unwrap();
        let mut ts = vec![0u8; 376];
        ts[0] = 0x47;
        ts[188] = 0x47;
        let expected = ts.clone();
        let key = [7u8; 16];
        let mut iv = [0u8; 16];
        iv[15] = 5;
        let encrypted = cbc::Encryptor::<aes::Aes128>::new(&key.into(), &iv.into())
            .encrypt_padded_vec_mut::<Pkcs7>(&ts);
        server.set_nonblocking(true).unwrap();
        let calls = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let seen = calls.clone();
        let (stop_tx, stop_rx) = tokio::sync::oneshot::channel();
        let worker = std::thread::spawn(move || {
            tokio::runtime::Runtime::new().unwrap().block_on(async move {
                let handler = move |uri: axum::http::Uri, headers: axum::http::HeaderMap| {
                    let encrypted = encrypted.clone(); let seen = seen.clone();
                    async move {
                        seen.fetch_add(1, Ordering::SeqCst);
                        assert_eq!(headers["referer"], "https://mv.test/");
                        let (status, range, body) = match uri.path() {
                            "/master" => (200, None, b"#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000,RESOLUTION=1920x1080\nmedia/list.m3u8\n".to_vec()),
                            "/media/list.m3u8" => (200, None, format!("#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXT-X-MEDIA-SEQUENCE:5\n#EXT-X-KEY:METHOD=AES-128,URI=\"../key\"\n#EXTINF:4,\n#EXT-X-BYTERANGE:{}@8\n../segment\n#EXT-X-ENDLIST\n", encrypted.len()).into_bytes()),
                            "/key" => (200, None, key.to_vec()),
                            "/segment" => {
                                assert_eq!(headers["range"], format!("bytes=8-{}", encrypted.len() + 7));
                                (206, Some(format!("bytes 8-{}/{}", encrypted.len()+7, encrypted.len()+8)), encrypted)
                            }
                            _ => panic!("unexpected HLS fixture path"),
                        };
                        let mut response = axum::response::Response::builder().status(status);
                        if let Some(range) = range { response = response.header("content-range", range); }
                        response.body(axum::body::Body::from(body)).unwrap()
                    }
                };
                let app = axum::Router::new()
                    .route("/master", axum::routing::get(handler.clone()))
                    .route("/media/list.m3u8", axum::routing::get(handler.clone()))
                    .route("/key", axum::routing::get(handler.clone()))
                    .route("/segment", axum::routing::get(handler));
                axum::serve(tokio::net::TcpListener::from_std(server).unwrap(), app)
                    .with_graceful_shutdown(async { let _ = stop_rx.await; }).await.unwrap();
            });
        });
        let dir = tempfile::tempdir().unwrap();
        let job = Job::default();
        let result = tokio::runtime::Runtime::new().unwrap().block_on(super::super::transfer(&json!({"url":format!("http://{addr}/master"),"mimeType":"application/vnd.apple.mpegurl","height":1080,"headers":{"Referer":"https://mv.test/"}}), &dir.path().join("MV.mp4"), &job));
        let _ = stop_tx.send(());
        worker.join().unwrap();
        result.unwrap();
        assert_eq!(calls.load(Ordering::SeqCst), 4);
        assert_eq!(std::fs::read(dir.path().join("MV.ts")).unwrap(), expected);
        assert_eq!(dir.path().read_dir().unwrap().count(), 1);
    }
    #[test]
    fn byte_ranges_require_same_resource_and_checked_offsets() {
        let a = Url::parse("https://test/a").unwrap();
        let b = Url::parse("https://test/b").unwrap();
        let mut previous = None;
        assert_eq!(
            range(
                Some(&ByteRange {
                    length: 10,
                    offset: Some(5)
                }),
                &a,
                &mut previous
            )
            .unwrap(),
            Some((5, 10))
        );
        assert_eq!(
            range(
                Some(&ByteRange {
                    length: 20,
                    offset: None
                }),
                &a,
                &mut previous
            )
            .unwrap(),
            Some((15, 20))
        );
        assert!(
            range(
                Some(&ByteRange {
                    length: 20,
                    offset: None
                }),
                &b,
                &mut previous
            )
            .is_err()
        );
        assert!(
            range(
                Some(&ByteRange {
                    length: 20,
                    offset: Some(u64::MAX)
                }),
                &b,
                &mut previous
            )
            .is_err()
        );
    }
}
