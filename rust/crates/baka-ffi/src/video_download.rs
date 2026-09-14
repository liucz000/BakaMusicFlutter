//! MV transfers live on the engine runtime, never on the page/UI isolate.
//! MP4/FLV/WebM/TS and finite HLS; manifests never masquerade as media.
mod hls;
mod mux;
use reqwest::{header, Client, Url};
use serde_json::{json, Value};
use std::{
    collections::HashMap,
    fs::File,
    io::{Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        Arc, Mutex, OnceLock,
    },
    time::Duration,
};

#[derive(Default)]
struct Job {
    cancelled: AtomicBool,
    received: AtomicU64,
    total: AtomicU64,
    // Finalization and cancellation share a lock so cancel never deletes a completed file.
    result: Mutex<Option<Result<String, String>>>,
}
static JOBS: OnceLock<Mutex<HashMap<String, Arc<Job>>>> = OnceLock::new();
static NEXT: AtomicU64 = AtomicU64::new(1);
fn jobs() -> &'static Mutex<HashMap<String, Arc<Job>>> {
    JOBS.get_or_init(Default::default)
}
fn check(job: &Job) -> Result<(), String> {
    if job.cancelled.load(Ordering::Relaxed) {
        Err("mv_download_cancelled".into())
    } else {
        Ok(())
    }
}

// Keep the same pinned network future across short waits: cancellation wakes
// within 200 ms even when the server stops sending, without discarding chunks.
async fn network_wait<T>(
    job: &Job,
    future: impl std::future::Future<Output = T>,
) -> Result<T, String> {
    let mut future = std::pin::pin!(future);
    let deadline = std::time::Instant::now() + Duration::from_secs(30);
    loop {
        check(job)?;
        match tokio::time::timeout(Duration::from_millis(200), future.as_mut()).await {
            Ok(value) => return Ok(value),
            Err(_) if std::time::Instant::now() >= deadline => {
                return Err("MV network timeout".into());
            }
            Err(_) => {}
        }
    }
}

pub fn command(rt: &tokio::runtime::Runtime, args: &[Value]) -> Result<Value, String> {
    let request = args.first().ok_or("missing MV download request")?;
    match request["operation"].as_str().unwrap_or("") {
        "start" => {
            let destination = request["destination"]
                .as_str()
                .ok_or("missing destination")?;
            if !Path::new(destination).is_absolute() || Path::new(destination).file_name().is_none()
            {
                return Err("invalid MV destination".into());
            }
            let source = request["source"].clone();
            let destination = PathBuf::from(destination);
            let id = NEXT.fetch_add(1, Ordering::Relaxed).to_string();
            let job = Arc::new(Job::default());
            let mut all = jobs().lock().unwrap();
            // Poll normally consumes completed jobs; cap abandoned result retention.
            if all.len() >= 64 {
                all.retain(|_, job| job.result.lock().unwrap().is_none());
            }
            if all.len() >= 64 {
                return Err("too many MV downloads".into());
            }
            all.insert(id.clone(), job.clone());
            drop(all);
            rt.spawn(async move {
                if let Err(error) = transfer(&source, &destination, &job).await {
                    *job.result.lock().unwrap() = Some(Err(error));
                }
            });
            Ok(json!({"id":id}))
        }
        "poll" | "cancel" => {
            let id = request["id"].as_str().ok_or("missing MV job id")?;
            let mut all = jobs().lock().unwrap();
            let job = all.get(id).ok_or("unknown MV download")?.clone();
            let result = job.result.lock().unwrap();
            if request["operation"] == "cancel" && result.is_none() {
                job.cancelled.store(true, Ordering::Relaxed);
            }
            let mut value = json!({"received":job.received.load(Ordering::Relaxed),
                "total":job.total.load(Ordering::Relaxed), "state":"downloading"});
            if let Some(result) = result.as_ref() {
                match result {
                    Ok(path) => {
                        value["state"] = json!("completed");
                        value["filePath"] = json!(path);
                    }
                    Err(error) => {
                        value["state"] = json!(if job.cancelled.load(Ordering::Relaxed) {
                            "cancelled"
                        } else {
                            "failed"
                        });
                        value["error"] = json!(error);
                    }
                }
                if request["forget"] == true {
                    all.remove(id);
                }
            }
            Ok(value)
        }
        _ => Err("unknown MV download operation".into()),
    }
}

fn direct_url(value: &Value) -> Result<Url, String> {
    let url = Url::parse(value.as_str().ok_or("missing MV URL")?).map_err(|_| "invalid MV URL")?;
    let path = url.path().to_ascii_lowercase();
    if !matches!(url.scheme(), "http" | "https") {
        return Err("invalid MV URL scheme".into());
    }
    if path.ends_with(".mpd") {
        return Err("mv_download_stream_unsupported".into());
    }
    Ok(url)
}

/// Validate top-level MP4 boxes, including lengthless and 64-bit boxes. A
/// truncated response or an HTML/JSON error must never become a completed MV.
fn validate_mp4(file: &mut File) -> Result<(), String> {
    let len = file.metadata().map_err(|_| "MV stat failed")?.len();
    let mut offset = 0u64;
    let (mut ftyp, mut moov, mut mdat) = (false, false, false);
    while offset < len {
        file.seek(SeekFrom::Start(offset))
            .map_err(|_| "MV seek failed")?;
        let mut head = [0u8; 8];
        file.read_exact(&mut head)
            .map_err(|_| "mv_download_invalid_file")?;
        let raw = u32::from_be_bytes(head[..4].try_into().unwrap());
        let (size, header) = match raw {
            0 => (len - offset, 8),
            1 => {
                let mut extended = [0u8; 8];
                file.read_exact(&mut extended)
                    .map_err(|_| "mv_download_invalid_file")?;
                (u64::from_be_bytes(extended), 16)
            }
            _ => (raw as u64, 8),
        };
        if size < header || size > len - offset {
            return Err("mv_download_invalid_file".into());
        }
        match &head[4..8] {
            b"ftyp" => ftyp = size >= 16,
            b"moov" => moov = size > header,
            b"mdat" => mdat = size > header,
            _ => {}
        }
        offset += size;
    }
    if ftyp && moov && mdat {
        Ok(())
    } else {
        Err("mv_download_invalid_file".into())
    }
}

fn validate_video(file: &mut File) -> Result<&'static str, String> {
    file.seek(SeekFrom::Start(0))
        .map_err(|_| "MV seek failed")?;
    let mut head = [0u8; 564];
    let count = file.read(&mut head).map_err(|_| "MV read failed")?;
    if count >= 9 && &head[..3] == b"FLV" && head[3] == 1 && head[4] & 1 == 1 {
        return Ok("flv");
    }
    if count >= 4 && head[..4] == [0x1a, 0x45, 0xdf, 0xa3] {
        return Ok("webm");
    }
    if count >= 376 && head[0] == 0x47 && head[188] == 0x47 {
        let len = file.metadata().map_err(|_| "MV stat failed")?.len();
        if len % 188 == 0 {
            return Ok("ts");
        }
    }
    validate_mp4(file)?;
    Ok("mp4")
}

async fn download_one(
    client: &Client,
    url: Url,
    source: &Value,
    job: &Job,
    file: &mut File,
) -> Result<(), String> {
    let mime = source["mimeType"]
        .as_str()
        .unwrap_or("")
        .to_ascii_lowercase();
    let is_hls = mime.contains("mpegurl") || url.path().to_ascii_lowercase().ends_with(".m3u8");
    if is_hls {
        return hls::download(client, url, source, job, file).await;
    }
    let mut request = client.get(url);
    if let Some(headers) = source["headers"].as_object() {
        for (name, value) in headers {
            if let Some(value) = value.as_str() {
                request = request.header(name, value);
            }
        }
    }
    // Every attempt starts a fresh temporary file, including backup URLs.
    let mut response = network_wait(
        job,
        request.header(header::ACCEPT_ENCODING, "identity").send(),
    )
    .await?
    .map_err(|_| "MV request failed")?;
    if response.status() != reqwest::StatusCode::OK {
        return Err(format!("MV HTTP {}", response.status().as_u16()));
    }
    let content_type = response
        .headers()
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_ascii_lowercase();
    if content_type.contains("mpegurl") {
        return hls::download(client, response.url().clone(), source, job, file).await;
    }
    if content_type.contains("dash+xml") {
        return Err("mv_download_stream_unsupported".into());
    }
    if content_type.contains("text/") || content_type.contains("json") {
        return Err("mv_download_invalid_file".into());
    }
    let total = response.content_length();
    let initial = job.received.load(Ordering::Relaxed);
    job.total
        .store(total.map(|n| initial + n).unwrap_or(0), Ordering::Relaxed);
    loop {
        check(job)?;
        let chunk = network_wait(job, response.chunk())
            .await?
            .map_err(|_| "MV transfer failed")?;
        let Some(chunk) = chunk else {
            break;
        };
        file.write_all(&chunk).map_err(|_| "MV write failed")?;
        job.received
            .fetch_add(chunk.len() as u64, Ordering::Relaxed);
    }
    check(job)?;
    if total.is_some_and(|n| n != job.received.load(Ordering::Relaxed) - initial) {
        return Err("mv_download_invalid_file".into());
    }
    file.flush().map_err(|_| "MV flush failed")?;
    validate_video(file)?;
    Ok(())
}

async fn transfer(source: &Value, destination: &Path, job: &Job) -> Result<(), String> {
    let mime = source["mimeType"]
        .as_str()
        .unwrap_or("")
        .to_ascii_lowercase();
    if mime.contains("dash+xml") {
        return Err("mv_download_stream_unsupported".into());
    }
    let parent = destination.parent().ok_or("invalid MV destination")?;
    std::fs::create_dir_all(parent).map_err(|_| "MV directory failed")?;
    let client = Client::builder()
        .connect_timeout(Duration::from_secs(20))
        .build()
        .map_err(|_| "MV HTTP client failed")?;
    let mut urls = vec![source["url"].clone()];
    if let Some(backups) = source["backupUrls"].as_array() {
        urls.extend(backups.iter().cloned());
    }
    let mut error = "mv_download_failed".to_owned();
    for candidate in urls {
        check(job)?;
        let url = match direct_url(&candidate) {
            Ok(url) => url,
            Err(e) => {
                error = e;
                continue;
            }
        };
        let mut temp =
            tempfile::NamedTempFile::new_in(parent).map_err(|_| "MV temporary file failed")?;
        job.received.store(0, Ordering::Relaxed);
        job.total.store(0, Ordering::Relaxed);
        if let Err(e) = download_one(&client, url, source, job, temp.as_file_mut()).await {
            error = e;
            continue;
        }
        if source["audioSource"].is_object() {
            let audio_source = &source["audioSource"];
            let mut audio =
                tempfile::NamedTempFile::new_in(parent).map_err(|_| "MV audio temp failed")?;
            let mut audio_urls = vec![audio_source["url"].clone()];
            if let Some(backups) = audio_source["backupUrls"].as_array() {
                audio_urls.extend(backups.iter().cloned());
            }
            let mut loaded = false;
            for url in audio_urls {
                check(job)?;
                audio
                    .as_file_mut()
                    .set_len(0)
                    .map_err(|_| "MV audio reset failed")?;
                audio
                    .as_file_mut()
                    .seek(SeekFrom::Start(0))
                    .map_err(|_| "MV audio reset failed")?;
                if let Ok(url) = direct_url(&url) {
                    if download_one(&client, url, audio_source, job, audio.as_file_mut())
                        .await
                        .is_ok()
                    {
                        loaded = true;
                        break;
                    }
                }
            }
            if !loaded {
                return Err("MV audio download failed".into());
            }
            let mut combined =
                tempfile::NamedTempFile::new_in(parent).map_err(|_| "MV mux temp failed")?;
            mux::combine(
                temp.as_file_mut(),
                audio.as_file_mut(),
                combined.as_file_mut(),
                job,
            )?;
            temp = combined;
        }
        let extension = match validate_video(temp.as_file_mut()) {
            Ok(ext) => ext,
            Err(e) => {
                error = e;
                continue;
            }
        };
        let mut result = job.result.lock().unwrap();
        check(job)?;
        temp.as_file().sync_all().map_err(|_| "MV sync failed")?;
        let stem = destination
            .file_stem()
            .and_then(|s| s.to_str())
            .ok_or("invalid MV filename")?;
        for n in 0..10000 {
            let path = parent.join(if n == 0 {
                format!("{stem}.{extension}")
            } else {
                format!("{stem} ({n}).{extension}")
            });
            match temp.persist_noclobber(&path) {
                Ok(_) => {
                    *result = Some(Ok(path.to_string_lossy().into_owned()));
                    return Ok(());
                }
                Err(e) if e.error.kind() == std::io::ErrorKind::AlreadyExists => temp = e.file,
                Err(_) => return Err("MV finalize failed".into()),
            }
        }
        return Err("MV filename collision limit".into());
    }
    Err(error)
}

#[cfg(test)]
mod tests {
    use super::*;
    fn mp4() -> Vec<u8> {
        let mut out = Vec::new();
        for (kind, data) in [
            (b"ftyp", b"isom0000".as_slice()),
            (b"moov", b"fixture".as_slice()),
            (b"mdat", b"video".as_slice()),
        ] {
            out.extend_from_slice(&(8u32 + data.len() as u32).to_be_bytes());
            out.extend_from_slice(kind);
            out.extend_from_slice(data);
        }
        out
    }
    #[test]
    fn validates_mp4_boxes_and_rejects_manifests_truncation_and_error_bodies() {
        let mut file = tempfile::tempfile().unwrap();
        file.write_all(&mp4()).unwrap();
        assert!(validate_mp4(&mut file).is_ok());
        file.set_len(12).unwrap();
        assert!(validate_mp4(&mut file).is_err());
        for bytes in [
            b"#EXTM3U".as_slice(),
            b"<html>error</html>".as_slice(),
            b"{\"url\":\"error\"}".as_slice(),
        ] {
            let mut file = tempfile::tempfile().unwrap();
            file.write_all(bytes).unwrap();
            assert!(validate_mp4(&mut file).is_err());
        }
        assert!(direct_url(&json!("https://video.test/a.mpd?key=x")).is_err());
        assert!(direct_url(&json!("file:///tmp/video.mp4")).is_err());
    }
    #[test]
    fn transfers_with_headers_fallback_and_collision_without_overwrite() {
        let server = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let address = server.local_addr().unwrap();
        let worker = std::thread::spawn(move || {
            for i in 0..2 {
                let (mut stream, _) = server.accept().unwrap();
                let mut bytes = [0; 4096];
                let n = stream.read(&mut bytes).unwrap();
                let request = String::from_utf8_lossy(&bytes[..n]);
                assert!(request
                    .to_ascii_lowercase()
                    .contains("referer: https://mv.test/"));
                if i == 0 {
                    stream.write_all(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").unwrap();
                } else {
                    let body = mp4();
                    write!(stream, "HTTP/1.1 200 OK\r\nContent-Type: video/mp4\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len()).unwrap();
                    stream.write_all(&body).unwrap();
                }
            }
        });
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("test.mp4");
        std::fs::write(&path, b"original").unwrap();
        let job = Job::default();
        tokio::runtime::Runtime::new().unwrap().block_on(transfer(&json!({"url":format!("http://{address}/bad"), "backupUrls":[format!("http://{address}/good")], "headers":{"Referer":"https://mv.test/"}}), &path, &job)).unwrap();
        assert_eq!(std::fs::read(path).unwrap(), b"original");
        assert_eq!(
            std::fs::read(directory.path().join("test (1).mp4")).unwrap(),
            mp4()
        );
        assert_eq!(directory.path().read_dir().unwrap().count(), 2);
        worker.join().unwrap();
    }
    #[test]
    fn cancelled_jobs_never_create_final_files() {
        let directory = tempfile::tempdir().unwrap();
        let job = Job::default();
        job.cancelled.store(true, Ordering::Relaxed);
        assert!(tokio::runtime::Runtime::new()
            .unwrap()
            .block_on(transfer(
                &json!({"url":"https://video.test/a"}),
                &directory.path().join("a.mp4"),
                &job
            ))
            .is_err());
        assert_eq!(directory.path().read_dir().unwrap().count(), 0);
    }
}
