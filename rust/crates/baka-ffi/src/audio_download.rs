//! Task-owned resumable audio HTTP. Flutter polls state; media bytes remain native.
mod integrity;
#[cfg(test)]
mod tests;
use baka_plugin_host::workspace_transport::WorkspaceRequestGuard;
use reqwest::{
    Url,
    header::{HeaderMap, HeaderName, HeaderValue},
};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    fs::{File, OpenOptions},
    io::{Read, Write},
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex, OnceLock,
        atomic::{AtomicBool, AtomicU64, Ordering},
    },
    time::Duration,
};

struct Job {
    lease: String,
    guard: WorkspaceRequestGuard,
    cancelled: AtomicBool,
    received: AtomicU64,
    total: AtomicU64,
    result: Mutex<Option<Result<String, String>>>,
}
static JOBS: OnceLock<Mutex<HashMap<String, Arc<Job>>>> = OnceLock::new();
static NEXT: AtomicU64 = AtomicU64::new(1);
fn jobs() -> &'static Mutex<HashMap<String, Arc<Job>>> {
    JOBS.get_or_init(Default::default)
}
fn check(job: &Job) -> Result<(), String> {
    if job.cancelled.load(Ordering::Acquire) {
        Err("audio_download_cancelled".into())
    } else if !job.guard.is_current() {
        Err("workspace_request_expired".into())
    } else {
        Ok(())
    }
}
async fn wait<T>(job: &Job, future: impl std::future::Future<Output = T>) -> Result<T, String> {
    let mut future = std::pin::pin!(future);
    let deadline = std::time::Instant::now() + Duration::from_secs(30);
    loop {
        check(job)?;
        match tokio::time::timeout(Duration::from_millis(100), future.as_mut()).await {
            Ok(value) => return Ok(value),
            Err(_) if std::time::Instant::now() >= deadline => {
                return Err("audio_download_timeout".into());
            }
            Err(_) => {}
        }
    }
}
pub fn command(
    rt: &tokio::runtime::Runtime,
    request: &Value,
    task: Option<&WorkspaceRequestGuard>,
) -> Result<Value, String> {
    let lease = request["taskLease"]
        .as_str()
        .ok_or("workspace_download_invalid_lease")?;
    match request["operation"].as_str().unwrap_or("") {
        "start" | "transcode" => {
            let converting = request["operation"] == "transcode";
            let task = task.ok_or("workspace_download_task_expired")?;
            let owner = if converting {
                None
            } else {
                Some(task.current_download()?)
            };
            let task_id = owner
                .as_ref()
                .map_or("transcode", |owner| owner.identity().0);
            let destination = PathBuf::from(
                request["destination"]
                    .as_str()
                    .ok_or("invalid audio destination")?,
            );
            if !destination.is_absolute() || destination.file_name().is_none() {
                return Err("invalid audio destination".into());
            }
            let source = request["source"].clone();
            if !converting {
                let url = Url::parse(source["url"].as_str().ok_or("missing audio URL")?)
                    .map_err(|_| "invalid audio URL")?;
                if !matches!(url.scheme(), "http" | "https") {
                    return Err("invalid audio URL scheme".into());
                }
            }
            let part = integrity::part_path(&destination, task_id)?;
            let conversion = if converting {
                Some((
                    baka_proxy::transcode::Mode::parse(request["mode"].as_str().unwrap_or("off"))?,
                    baka_proxy::transcode::Mp3Bitrate::parse(
                        request["bitrate"].as_str().unwrap_or("v0"),
                    )?,
                ))
            } else {
                None
            };
            let admission = task.admit_followup()?;
            let id = NEXT.fetch_add(1, Ordering::Relaxed).to_string();
            let job = Arc::new(Job {
                lease: lease.into(),
                guard: admission.guard(),
                cancelled: AtomicBool::new(false),
                received: AtomicU64::new(0),
                total: AtomicU64::new(0),
                result: Mutex::new(None),
            });
            let mut all = jobs()
                .lock()
                .map_err(|_| "audio_download_registry_poisoned")?;
            if all.len() >= 64 {
                all.retain(|_, job| job.result.lock().unwrap().is_none());
            }
            if all.len() >= 64 {
                return Err("too many audio downloads".into());
            }
            all.insert(id.clone(), job.clone());
            drop(all);
            if let Some((format, bitrate)) = conversion {
                rt.spawn_blocking(move || {
                    let result = convert_file(&destination, format, bitrate, &job);
                    let mut state = job.result.lock().unwrap();
                    if state.is_none() {
                        *state = Some(result);
                    }
                });
                return Ok(json!({"id":id}));
            }
            rt.spawn(async move {
                // Stable partials survive cancellation and transport errors.
                if let Err(error) = admission
                    .run(transfer(&source, &destination, &part, &job))
                    .await
                {
                    if error.starts_with("audio_download_integrity:") {
                        let _ = job.guard.publish(|| {
                            let _ = std::fs::remove_file(&part);
                            Ok(())
                        });
                    }
                    let mut result = job.result.lock().unwrap();
                    if result.is_none() {
                        *result = Some(Err(error));
                    }
                }
            });
            Ok(json!({"id":id}))
        }
        "poll" | "cancel" => {
            let id = request["id"].as_str().ok_or("missing audio job id")?;
            let mut all = jobs()
                .lock()
                .map_err(|_| "audio_download_registry_poisoned")?;
            let job = all.get(id).ok_or("unknown audio download")?.clone();
            if job.lease != lease {
                return Err("workspace_download_task_expired".into());
            }
            let result = job.result.lock().unwrap();
            if request["operation"] == "cancel" && result.is_none() {
                job.cancelled.store(true, Ordering::Release);
            }
            let mut value = json!({"state":"downloading","received":job.received.load(Ordering::Relaxed),"total":job.total.load(Ordering::Relaxed)});
            if let Some(result) = result.as_ref() {
                match result {
                    Ok(path) => {
                        value["state"] = json!("completed");
                        value["filePath"] = json!(path);
                    }
                    Err(error) => {
                        value["state"] = json!(if job.cancelled.load(Ordering::Acquire) {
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
        _ => Err("unknown audio download operation".into()),
    }
}

fn convert_file(
    input: &Path,
    mode: baka_proxy::transcode::Mode,
    bitrate: baka_proxy::transcode::Mp3Bitrate,
    job: &Job,
) -> Result<String, String> {
    check(job)?;
    let before = std::fs::metadata(input).map_err(|_| "download_transcode_input_missing")?;
    if !before.is_file() {
        return Err("download_transcode_invalid_input".into());
    }
    let mut temporary = tempfile::Builder::new()
        .prefix(".baka-convert-")
        .suffix(".tmp")
        .tempfile_in(input.parent().ok_or("download_transcode_invalid_input")?)
        .map_err(|_| "download_transcode_staging_failed")?;
    let converted = baka_proxy::transcode::convert(
        input,
        temporary.as_file_mut(),
        mode,
        bitrate,
        || check(job),
        |received, total| {
            job.received.store(received, Ordering::Relaxed);
            job.total.store(total, Ordering::Relaxed);
        },
    )?;
    check(job)?;
    job.guard.publish(|| {
        let mut state = job.result.lock().unwrap();
        if job.cancelled.load(Ordering::Acquire) {
            return Err("audio_download_cancelled".into());
        }
        let Some(target) = converted else {
            let path = input.to_string_lossy().into_owned();
            *state = Some(Ok(path.clone()));
            return Ok(path);
        };
        let after = std::fs::metadata(input).map_err(|_| "download_transcode_input_changed")?;
        if after.len() != before.len() || after.modified().ok() != before.modified().ok() {
            return Err("download_transcode_input_changed".into());
        }
        let base = input.with_extension(target.extension());
        let stem = base
            .file_stem()
            .and_then(|s| s.to_str())
            .ok_or("download_transcode_invalid_input")?;
        for n in 0..10000 {
            let path = if n == 0 {
                base.clone()
            } else {
                base.with_file_name(format!("{stem} ({n}).{}", target.extension()))
            };
            match persist_audio(temporary.path(), &path) {
                Ok(()) => {
                    // Keep the transferred source until Dart has persisted the
                    // converted checkpoint. Conversion never deletes user input.
                    let path = path.to_string_lossy().into_owned();
                    *state = Some(Ok(path.clone()));
                    return Ok(path);
                }
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {}
                Err(_) => return Err("download_transcode_publish_failed".into()),
            }
        }
        Err("download_transcode_collision_limit".into())
    })
}
async fn transfer(
    source: &Value,
    destination: &Path,
    part: &Path,
    job: &Job,
) -> Result<(), String> {
    check(job)?;
    std::fs::create_dir_all(part.parent().ok_or("invalid audio directory")?)
        .map_err(|_| "audio directory failed")?;
    let existing = match std::fs::metadata(part) {
        Ok(meta) => meta.len(),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => 0,
        Err(_) => return Err("audio partial stat failed".into()),
    };
    let mut headers = HeaderMap::new();
    headers.insert("accept", HeaderValue::from_static("*/*"));
    headers.insert("accept-encoding", HeaderValue::from_static("identity"));
    if existing > 0 {
        headers.insert(
            "range",
            HeaderValue::from_str(&format!("bytes={existing}-")).unwrap(),
        );
    }
    if let Some(values) = source["headers"].as_object() {
        for (key, value) in values {
            headers.insert(
                HeaderName::from_bytes(key.as_bytes()).map_err(|_| "invalid audio header")?,
                HeaderValue::from_str(value.as_str().ok_or("invalid audio header value")?)
                    .map_err(|_| "invalid audio header value")?,
            );
        }
    }
    // Manual redirects retain the task guard and strip credentials on origin changes.
    let client = baka_plugin_host::http_client_builder()
        .redirect(reqwest::redirect::Policy::none())
        .connect_timeout(Duration::from_secs(20))
        .build()
        .map_err(|_| "audio client failed")?;
    let mut url = Url::parse(source["url"].as_str().unwrap()).map_err(|_| "invalid audio URL")?;
    let mut response = None;
    for redirect in 0..=10 {
        check(job)?;
        let current = wait(job, client.get(url.clone()).headers(headers.clone()).send())
            .await?
            .map_err(|_| "audio request failed")?;
        if matches!(current.status().as_u16(), 301 | 302 | 303 | 307 | 308)
            && let Some(location) = current.headers().get("location")
        {
            if redirect == 10 {
                return Err("audio redirect limit".into());
            }
            let next = url
                .join(location.to_str().map_err(|_| "invalid audio redirect")?)
                .map_err(|_| "invalid audio redirect")?;
            if !matches!(next.scheme(), "http" | "https") {
                return Err("invalid audio redirect scheme".into());
            }
            if url.origin() != next.origin() {
                for key in ["authorization", "proxy-authorization", "cookie", "cookie2"] {
                    headers.remove(key);
                }
            }
            url = next;
            continue;
        }
        response = Some(current);
        break;
    }
    let mut response = response.ok_or("audio redirect limit")?;
    check(job)?;
    let plan = integrity::plan(response.status().as_u16(), response.headers(), existing)?;
    job.received.store(plan.start, Ordering::Relaxed);
    job.total.store(plan.total.unwrap_or(0), Ordering::Relaxed);
    let mut file = job.guard.publish(|| {
        OpenOptions::new()
            .create(true)
            .write(true)
            .append(plan.start > 0)
            .truncate(plan.start == 0)
            .open(part)
            .map_err(|_| "audio partial open failed".into())
    })?;
    let mut received = 0u64;
    while response.status().as_u16() != 416 {
        let Some(chunk) = wait(job, response.chunk())
            .await?
            .map_err(|_| "audio body failed")?
        else {
            break;
        };
        check(job)?;
        job.guard.publish(|| {
            file.write_all(&chunk)
                .map_err(|_| "audio write failed".into())
        })?;
        received = received
            .checked_add(chunk.len() as u64)
            .ok_or("audio length overflow")?;
        job.received.store(
            plan.start
                .checked_add(received)
                .ok_or("audio length overflow")?,
            Ordering::Relaxed,
        );
    }
    check(job)?;
    file.sync_all().map_err(|_| "audio sync failed")?;
    let size = file.metadata().map_err(|_| "audio stat failed")?.len();
    integrity::complete(&plan, received, size)?;
    drop(file);
    let mut signature = Vec::new();
    File::open(part)
        .map_err(|_| "audio read failed")?
        .take(128 * 1024)
        .read_to_end(&mut signature)
        .map_err(|_| "audio read failed")?;
    let corrected = integrity::corrected_path(destination, &signature)?;
    job.guard.publish(|| {
        let mut result = job.result.lock().unwrap();
        if job.cancelled.load(Ordering::Acquire) {
            return Err("audio_download_cancelled".into());
        }
        let stem = corrected
            .file_stem()
            .and_then(|n| n.to_str())
            .ok_or("invalid audio filename")?;
        let ext = corrected
            .extension()
            .and_then(|n| n.to_str())
            .ok_or("invalid audio extension")?;
        for index in 0..10000 {
            let path = if index == 0 {
                corrected.clone()
            } else {
                corrected.with_file_name(format!("{stem} ({index}).{ext}"))
            };
            match persist_audio(part, &path) {
                Ok(()) => {
                    *result = Some(Ok(path.to_string_lossy().into_owned()));
                    return Ok(());
                }
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {}
                Err(e) => return Err(format!("audio finalize failed: {e}")),
            }
        }
        Err("audio filename collision limit".into())
    })
}

fn persist_audio(part: &Path, path: &Path) -> std::io::Result<()> {
    let mut temporary = tempfile::TempPath::try_from_path(part)?;
    temporary.disable_cleanup(true); // Keep resumable bytes on collision or I/O failure.
    persist_audio_with(part, path, || {
        temporary.persist_noclobber(path).map_err(|e| e.error)
    })
}

fn persist_audio_with(
    part: &Path,
    path: &Path,
    persist: impl FnOnce() -> std::io::Result<()>,
) -> std::io::Result<()> {
    match persist() {
        Ok(()) => return Ok(()),
        // Android shared-storage FUSE can reject no-replace rename and links.
        // Exclusive creation preserves collision safety without either operation.
        Err(e)
            if matches!(
                e.kind(),
                std::io::ErrorKind::PermissionDenied | std::io::ErrorKind::Unsupported
            ) => {}
        Err(e) => return Err(e),
    }
    let mut input = File::open(part)?;
    let mut output = OpenOptions::new().write(true).create_new(true).open(path)?;
    let copied = std::io::copy(&mut input, &mut output).and_then(|_| output.sync_all());
    drop(output);
    if let Err(e) = copied {
        let _ = std::fs::remove_file(path);
        return Err(e);
    }
    // Publication succeeded; a cleanup failure must not trigger a duplicate retry.
    let _ = std::fs::remove_file(part);
    Ok(())
}
