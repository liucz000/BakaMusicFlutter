//! Task-owned cover transfer and atomic sidecar/tag publication.
use super::*;
use baka_plugin_host::workspace_transport::WorkspaceRequestGuard;
use base64::{Engine as _, engine::general_purpose::STANDARD};
use reqwest::{
    Url,
    header::{HeaderMap, HeaderName, HeaderValue},
};
use serde::Deserialize;
use serde_json::{Value, json};
#[cfg(unix)]
use std::fs::File;
use std::{collections::HashMap, io::Write, path::PathBuf, time::Duration};
const MAX_COVER: usize = 10 * 1024 * 1024;
const MAX_LYRIC: usize = 16 * 1024 * 1024;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Request {
    version: u8,
    task_lease: String,
    operation: String,
    payload: Value,
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Cover {
    url: String,
    #[serde(default)]
    headers: HashMap<String, String>,
    max_bytes: usize,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Sidecar {
    path: String,
    lyrics: String,
}

pub(super) fn command(engine: &BakaEngine, value: &Value) -> Result<*mut c_char, String> {
    let request: Request = serde_json::from_value(value.clone())
        .map_err(|_| "download_postprocess_invalid_request")?;
    if request.version != 1 {
        return Err("download_postprocess_invalid_request".into());
    }
    let root = engine
        .download_tasks
        .lock()
        .map_err(|_| "workspace_download_owner_poisoned")?
        .guard(&request.task_lease)?;
    root.current_download()?;
    let result = match request.operation.as_str() {
        "cover" => {
            let input: Cover = serde_json::from_value(request.payload)
                .map_err(|_| "download_cover_invalid_request")?;
            if input.max_bytes == 0 || input.max_bytes > MAX_COVER {
                return Err("download_cover_invalid_limit".into());
            }
            let admission = root.admit_followup()?;
            engine
                .rt
                .block_on(admission.run(fetch_cover(input, &root)))?
        }
        "sidecar" => {
            let input: Sidecar = serde_json::from_value(request.payload)
                .map_err(|_| "download_sidecar_invalid_request")?;
            write_sidecar(&input, &root, || Ok(()))?
        }
        "tags" => {
            let input: download_tags::Request = serde_json::from_value(request.payload)
                .map_err(|_| "download_tags_invalid_request")?;
            download_tags::write_task_tags(input, &root)?
        }
        _ => return Err("download_postprocess_invalid_operation".into()),
    };
    root.publish(|| to_c_string(result.to_string()))
}
fn url(value: &str) -> Result<Url, String> {
    let url = Url::parse(value).map_err(|_| "download_cover_invalid_url")?;
    if !matches!(url.scheme(), "http" | "https")
        || !url.username().is_empty()
        || url.password().is_some()
    {
        return Err("download_cover_invalid_url".into());
    }
    Ok(url)
}
fn mime(bytes: &[u8]) -> Option<&'static str> {
    if bytes.starts_with(&[0xff, 0xd8, 0xff]) {
        Some("image/jpeg")
    } else if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        Some("image/png")
    } else if bytes.starts_with(b"GIF87a") || bytes.starts_with(b"GIF89a") {
        Some("image/gif")
    } else if bytes.len() >= 12 && &bytes[..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        Some("image/webp")
    } else {
        None
    }
}
async fn fetch_cover(input: Cover, root: &WorkspaceRequestGuard) -> Result<Value, String> {
    let mut target = url(&input.url)?;
    let mut headers = HeaderMap::new();
    headers.insert("accept", HeaderValue::from_static("image/*"));
    headers.insert("user-agent",HeaderValue::from_static("Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0 Mobile Safari/537.36"));
    for (key, value) in input.headers {
        headers.insert(
            HeaderName::from_bytes(key.as_bytes()).map_err(|_| "download_cover_invalid_header")?,
            HeaderValue::from_str(&value).map_err(|_| "download_cover_invalid_header")?,
        );
    }
    // Do not accept compressed lengths as a bound on decoded bytes.
    headers.insert("accept-encoding", HeaderValue::from_static("identity"));
    let client = baka_plugin_host::http_client_builder()
        .redirect(reqwest::redirect::Policy::none())
        .connect_timeout(Duration::from_secs(15))
        .timeout(Duration::from_secs(20))
        .build()
        .map_err(|_| "download_cover_client_failed")?;
    for redirect in 0..=10 {
        root.publish(|| Ok(()))?;
        let mut response = client
            .get(target.clone())
            .headers(headers.clone())
            .send()
            .await
            .map_err(|_| "download_cover_request_failed")?;
        if response.status().is_redirection() {
            if let Some(location) = response.headers().get("location") {
                if redirect == 10 {
                    return Err("download_cover_redirect_limit".into());
                }
                let next = target
                    .join(
                        location
                            .to_str()
                            .map_err(|_| "download_cover_invalid_redirect")?,
                    )
                    .map_err(|_| "download_cover_invalid_redirect")?;
                let next = url(next.as_str())?;
                if next.origin() != target.origin() {
                    for key in ["authorization", "proxy-authorization", "cookie", "cookie2"] {
                        headers.remove(key);
                    }
                }
                target = next;
                continue;
            }
        }
        if !response.status().is_success() {
            return Err(format!(
                "download_cover_http_{}",
                response.status().as_u16()
            ));
        }
        if response
            .content_length()
            .is_some_and(|n| n > input.max_bytes as u64)
        {
            return Err("download_cover_exceeds_byte_limit".into());
        }
        if response.headers().get("content-type").is_some_and(|value| {
            value
                .to_str()
                .map_or(true, |s| !s.to_ascii_lowercase().starts_with("image/"))
        }) {
            return Err("download_cover_invalid_mime".into());
        }
        let mut bytes = Vec::new();
        while let Some(chunk) = response
            .chunk()
            .await
            .map_err(|_| "download_cover_body_failed")?
        {
            root.publish(|| Ok(()))?;
            if chunk.len() > input.max_bytes.saturating_sub(bytes.len()) {
                return Err("download_cover_exceeds_byte_limit".into());
            }
            bytes.extend_from_slice(&chunk);
        }
        let mime = mime(&bytes).ok_or("download_cover_invalid_image")?;
        return root
            .publish(|| Ok(json!({"version":1,"bytes":STANDARD.encode(bytes),"mimeType":mime})));
    }
    Err("download_cover_redirect_limit".into())
}
fn write_sidecar(
    input: &Sidecar,
    root: &WorkspaceRequestGuard,
    before_commit: impl FnOnce() -> Result<(), String>,
) -> Result<Value, String> {
    if input.lyrics.is_empty()
        || input.lyrics.len() > MAX_LYRIC
        || !PathBuf::from(&input.path).is_absolute()
    {
        return Err("download_sidecar_invalid_request".into());
    }
    let source = std::fs::canonicalize(&input.path).map_err(|e| e.to_string())?;
    if !source.is_file() {
        return Err("download_sidecar_invalid_source".into());
    }
    let destination = source.with_extension("lrc");
    if destination == source {
        return Err("download_sidecar_invalid_source".into());
    }
    let parent = source.parent().ok_or("download_sidecar_invalid_source")?;
    let mut temporary = tempfile::Builder::new()
        .prefix(".baka-lyric-")
        .suffix(".tmp")
        .tempfile_in(parent)
        .map_err(|e| e.to_string())?;
    temporary
        .write_all(input.lyrics.as_bytes())
        .map_err(|e| e.to_string())?;
    temporary
        .flush()
        .and_then(|_| temporary.as_file().sync_all())
        .map_err(|e| e.to_string())?;
    before_commit()?;
    root.publish(|| {
        temporary
            .persist(&destination)
            .map_err(|e| e.error.to_string())?;
        Ok(())
    })?;
    #[cfg(unix)]
    let _ = File::open(parent).and_then(|f| f.sync_all());
    Ok(json!({"path":destination.to_string_lossy()}))
}

#[cfg(test)]
mod tests;
