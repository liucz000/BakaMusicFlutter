//! MV transfers live on the engine runtime, never on the page/UI isolate.
//! MP4/FLV/WebM/TS and finite HLS; manifests never masquerade as media.
mod hls;
mod mux;
use baka_core::workspace::NetworkCapability;
use baka_plugin_host::workspace_transport::{WorkspaceRequestGuard, WorkspaceTransport};
use reqwest::{Client, Url, header};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    fs::File,
    io::{Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex, OnceLock,
        atomic::{AtomicBool, AtomicU64, Ordering},
    },
    time::Duration,
};

#[derive(Default)]
struct Job {
    admission: Option<WorkspaceRequestGuard>,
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
    } else if job
        .admission
        .as_ref()
        .is_some_and(|guard| !guard.is_current())
    {
        Err("workspace_request_expired".into())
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

#[cfg(test)]
pub fn command(
    rt: &tokio::runtime::Runtime,
    workspace: &WorkspaceTransport,
    args: &[Value],
) -> Result<Value, String> {
    command_with_task(rt, workspace, args, None)
}

pub fn command_with_task(
    rt: &tokio::runtime::Runtime,
    workspace: &WorkspaceTransport,
    args: &[Value],
    task: Option<&WorkspaceRequestGuard>,
) -> Result<Value, String> {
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
            let admission = match task {
                Some(task) => {
                    task.current_download()?;
                    task.admit_followup()?
                }
                None => workspace.admit(NetworkCapability::Download)?,
            };
            let job = Arc::new(Job {
                admission: Some(admission.guard()),
                ..Job::default()
            });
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
                if let Err(error) = admission.run(transfer(&source, &destination, &job)).await {
                    let mut result = job.result.lock().unwrap();
                    // A completed no-clobber artifact was published before the
                    // mode changed. Do not turn that completed task into failure.
                    if result.is_none() {
                        *result = Some(Err(error));
                    }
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
    check(job)?;
    let guard = job.admission.clone();
    let client = baka_plugin_host::http_client_builder()
        .redirect(reqwest::redirect::Policy::custom(move |attempt| {
            if guard.as_ref().is_some_and(|guard| !guard.is_current()) {
                attempt.error("workspace_request_expired")
            } else if attempt.previous().len() > 10 {
                attempt.error("MV redirect limit")
            } else {
                attempt.follow()
            }
        }))
        .connect_timeout(Duration::from_secs(20));
    // Loopback fixtures must not inherit the host's system HTTP proxy.
    #[cfg(test)]
    let client = client.no_proxy();
    let client = client.build().map_err(|_| "MV HTTP client failed")?;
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
        let publish = || -> Result<(), String> {
            let mut result = job.result.lock().unwrap();
            if job.cancelled.load(Ordering::Relaxed) {
                return Err("mv_download_cancelled".into());
            }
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
            Err("MV filename collision limit".into())
        };
        return match &job.admission {
            Some(guard) => guard.publish(publish),
            None => publish(),
        };
    }
    Err(error)
}

#[cfg(test)]
mod tests {
    use super::*;

    pub(super) fn read_request(stream: &mut std::net::TcpStream) -> String {
        stream
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        let mut request = Vec::new();
        while !request.ends_with(b"\r\n\r\n") {
            let mut byte = [0];
            stream.read_exact(&mut byte).unwrap();
            request.push(byte[0]);
            assert!(request.len() < 64 * 1024);
        }
        String::from_utf8(request).unwrap()
    }

    pub(super) fn finish_response(stream: &mut std::net::TcpStream) {
        stream.flush().unwrap();
        stream.shutdown(std::net::Shutdown::Write).unwrap();
        // Avoid a Windows reset when dropping a socket with a pending FIN.
        let _ = stream.read_to_end(&mut Vec::new());
    }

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
        server.set_nonblocking(true).unwrap();
        let calls = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
        let seen = calls.clone();
        let (stop_tx, stop_rx) = tokio::sync::oneshot::channel();
        let worker = std::thread::spawn(move || {
            tokio::runtime::Runtime::new()
                .unwrap()
                .block_on(async move {
                    let handler = move |uri: axum::http::Uri, headers: axum::http::HeaderMap| {
                        let seen = seen.clone();
                        async move {
                            assert_eq!(headers["referer"], "https://mv.test/");
                            seen.lock().unwrap().push(uri.path().to_owned());
                            match uri.path() {
                                "/bad" => axum::response::Response::builder()
                                    .status(403)
                                    .body(axum::body::Body::empty())
                                    .unwrap(),
                                "/good" => axum::response::Response::builder()
                                    .header("content-type", "video/mp4")
                                    .body(axum::body::Body::from(mp4()))
                                    .unwrap(),
                                _ => panic!("unexpected MV fallback fixture path"),
                            }
                        }
                    };
                    let app = axum::Router::new()
                        .route("/bad", axum::routing::get(handler.clone()))
                        .route("/good", axum::routing::get(handler));
                    axum::serve(tokio::net::TcpListener::from_std(server).unwrap(), app)
                        .with_graceful_shutdown(async {
                            let _ = stop_rx.await;
                        })
                        .await
                        .unwrap();
                });
        });
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("test.mp4");
        std::fs::write(&path, b"original").unwrap();
        let job = Job::default();
        let result = tokio::runtime::Runtime::new().unwrap().block_on(transfer(&json!({"url":format!("http://{address}/bad"), "backupUrls":[format!("http://{address}/good")], "headers":{"Referer":"https://mv.test/"}}), &path, &job));
        let _ = stop_tx.send(());
        worker.join().unwrap();
        result.unwrap();
        assert_eq!(*calls.lock().unwrap(), vec!["/bad", "/good"]);
        assert_eq!(std::fs::read(path).unwrap(), b"original");
        assert_eq!(
            std::fs::read(directory.path().join("test (1).mp4")).unwrap(),
            mp4()
        );
        assert_eq!(directory.path().read_dir().unwrap().count(), 2);
    }
    #[test]
    fn cancelled_jobs_never_create_final_files() {
        let directory = tempfile::tempdir().unwrap();
        let job = Job::default();
        job.cancelled.store(true, Ordering::Relaxed);
        assert!(
            tokio::runtime::Runtime::new()
                .unwrap()
                .block_on(transfer(
                    &json!({"url":"https://video.test/a"}),
                    &directory.path().join("a.mp4"),
                    &job
                ))
                .is_err()
        );
        assert_eq!(directory.path().read_dir().unwrap().count(), 0);
    }

    fn policy_command(gate: &WorkspaceTransport, command: Value) -> Value {
        gate.command(json!({"version":1,"command":command}))
            .unwrap()
    }

    fn policy_transition(gate: &WorkspaceTransport, transition: Value) {
        let revision = policy_command(gate, json!({"op":"snapshot"}))["revision"].clone();
        policy_command(
            gate,
            json!({"op":"commit","revision":revision,"transition":transition}),
        );
    }

    fn online(gate: &WorkspaceTransport) {
        policy_command(gate, json!({"op":"restore","preferences":null}));
        policy_transition(gate, json!({"type":"unlock","confirmed":true}));
        policy_transition(gate, json!({"type":"switch","mode":"online"}));
    }

    #[test]
    fn managed_local_and_fault_reject_start_before_creating_jobs_or_files() {
        let rt = tokio::runtime::Runtime::new().unwrap();
        let gate = WorkspaceTransport::default();
        policy_command(&gate, json!({"op":"restore","preferences":null}));
        let directory = tempfile::tempdir().unwrap();
        let server = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        server.set_nonblocking(true).unwrap();
        let request = json!({"operation":"start", "source":{"url":format!("http://{}/file.mp4", server.local_addr().unwrap())}, "destination":directory.path().join("new/video.mp4")});
        assert!(command(&rt, &gate, &[request.clone()]).is_err());
        policy_command(&gate, json!({"op":"fault"}));
        assert!(command(&rt, &gate, &[request]).is_err());
        assert_eq!(directory.path().read_dir().unwrap().count(), 0);
        assert_eq!(
            server.accept().unwrap_err().kind(),
            std::io::ErrorKind::WouldBlock
        );
    }

    #[test]
    fn switching_cancels_direct_redirect_and_hls_chains_without_publishing_files() {
        use tokio::io::AsyncWriteExt;
        let rt = tokio::runtime::Runtime::new().unwrap();
        rt.block_on(async {
            for kind in ["direct", "redirect", "hls"] {
                let gate = WorkspaceTransport::default();
                online(&gate);
                let directory = tempfile::tempdir().unwrap();
                let destination = directory.path().join("video.mp4");
                std::fs::write(&destination, b"existing user file").unwrap();
                let listener = Arc::new(tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap());
                let address = listener.local_addr().unwrap();
                let server = listener.clone();
                let (started_tx, started_rx) = tokio::sync::oneshot::channel();
                let (release_tx, release_rx) = tokio::sync::oneshot::channel();
                let worker = tokio::spawn(async move {
                    let (mut stream, _) = server.accept().await.unwrap();
                    let request = read_request_async(&mut stream).await;
                    if kind == "hls" { assert!(request.contains("/index.m3u8"), "{request}"); }
                    if kind != "redirect" {
                        stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Type: video/mp4\r\nContent-Length: 100000\r\nConnection: close\r\n\r\npartial").await.unwrap();
                    }
                    started_tx.send(()).unwrap();
                    tokio::time::timeout(Duration::from_secs(5), release_rx).await.unwrap().unwrap();
                    if kind == "redirect" {
                        let _ = stream.write_all(b"HTTP/1.1 302 Found\r\nLocation: /redirect-target.mp4\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").await;
                    }
                    let _ = stream.shutdown().await;
                });
                let url = format!("http://{address}/{}", if kind == "hls" { "index.m3u8" } else { "video.mp4" });
                let started = command(&rt, &gate, &[json!({"operation":"start", "source":{"url":url,"backupUrls":[format!("http://{address}/backup.mp4")]},"destination":destination})]).unwrap();
                let id = started["id"].as_str().unwrap();
                tokio::time::timeout(Duration::from_secs(5), started_rx).await.unwrap().unwrap();
                policy_transition(&gate, json!({"type":"switch","mode":"local"}));
                policy_transition(&gate, json!({"type":"switch","mode":"online"}));
                let state = tokio::time::timeout(Duration::from_secs(5), async {
                    loop {
                        let state = command(&rt, &gate, &[json!({"operation":"poll","id":id,"forget":true})]).unwrap();
                        if state["state"] != "downloading" { break state; }
                        tokio::time::sleep(Duration::from_millis(10)).await;
                    }
                }).await.unwrap();
                assert_eq!(state["state"], "failed", "{kind}");
                assert!(state["error"].as_str().unwrap().starts_with("workspace_request_"));
                assert_eq!(std::fs::read(&destination).unwrap(), b"existing user file");
                assert_eq!(directory.path().read_dir().unwrap().count(), 1, "{kind} temp cleanup");
                release_tx.send(()).unwrap();
                worker.await.unwrap();
                assert!(tokio::time::timeout(Duration::from_millis(50), listener.accept()).await.is_err(), "{kind} dispatched backup/redirect/next segment");
            }
        });
    }

    pub(super) async fn read_request_async(stream: &mut tokio::net::TcpStream) -> String {
        use tokio::io::AsyncReadExt;
        tokio::time::timeout(Duration::from_secs(5), async {
            let mut request = Vec::new();
            while !request.windows(4).any(|bytes| bytes == b"\r\n\r\n") {
                let mut bytes = [0; 1024];
                let count = stream.read(&mut bytes).await.unwrap();
                assert!(count > 0);
                request.extend_from_slice(&bytes[..count]);
                assert!(request.len() < 64 * 1024);
            }
            String::from_utf8(request).unwrap()
        })
        .await
        .unwrap()
    }
}

#[cfg(test)]
mod task_tests;
