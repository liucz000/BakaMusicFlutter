use reqwest::{Method, StatusCode, Url};
use serde_json::{Value, json};
use std::{ffi::c_char, time::Duration};

const LIMIT: usize = 128 * 1024 * 1024;
const BACKUP: &str = "BakaMusic/BakaMusicBackup.json";
const LEGACY: &str = "MusicFree/MusicFreeBackup.json";

fn connection(input: &Value) -> Result<(Url, &str, &str), String> {
    let field = |key: &str, limit: usize| {
        input[key]
            .as_str()
            .filter(|s| !s.is_empty() && s.len() <= limit)
            .ok_or_else(|| format!("Invalid WebDAV {key}"))
    };
    let mut url = Url::parse(field("url", 8192)?.trim()).map_err(|_| "Invalid WebDAV URL")?;
    if !matches!(url.scheme(), "http" | "https")
        || url.host_str().is_none()
        || !url.username().is_empty()
        || url.password().is_some()
        || url.query().is_some()
        || url.fragment().is_some()
    {
        return Err(
            "WebDAV URL must be an HTTP(S) directory without credentials, query or fragment".into(),
        );
    }
    if !url.path().ends_with('/') {
        url.path_segments_mut()
            .map_err(|_| "Invalid WebDAV directory")?
            .push("");
    }
    Ok((url, field("username", 1024)?, field("password", 8192)?))
}

fn network_error(error: reqwest::Error) -> String {
    if error.is_timeout() {
        "WebDAV request timed out".into()
    } else {
        "WebDAV connection failed; check server address, network and certificate".into()
    }
}

fn check(status: StatusCode) -> Result<(), String> {
    if status.is_success() {
        return Ok(());
    }
    Err(match status {
        StatusCode::UNAUTHORIZED => "WebDAV authentication failed (401)".into(),
        StatusCode::FORBIDDEN => "WebDAV permission denied (403)".into(),
        _ => format!("WebDAV request failed (HTTP {status})"),
    })
}

async fn transfer(input: &Value) -> Result<Value, String> {
    transfer_scoped(input, None).await
}

async fn send(
    request: reqwest::RequestBuilder,
    guard: Option<&baka_plugin_host::workspace_transport::WorkspaceRequestGuard>,
) -> Result<reqwest::Response, String> {
    let work = async { request.send().await.map_err(network_error) };
    match guard {
        Some(guard) => guard.admit_followup()?.run(work).await,
        None => work.await,
    }
}

async fn transfer_scoped(
    input: &Value,
    guard: Option<&baka_plugin_host::workspace_transport::WorkspaceRequestGuard>,
) -> Result<Value, String> {
    let (base, username, password) = connection(input)?;
    let client = baka_plugin_host::http_client_builder()
        .timeout(Duration::from_secs(60))
        .redirect(reqwest::redirect::Policy::none())
        .build()
        .map_err(network_error)?;
    let request = |method, path: &str| -> Result<reqwest::RequestBuilder, String> {
        Ok(client
            .request(method, base.join(path).map_err(|_| "Invalid WebDAV path")?)
            .basic_auth(username, Some(password)))
    };
    match input["operation"].as_str() {
        Some("backup") => {
            let data = input["payload"].as_str().ok_or("Missing backup payload")?;
            if data.is_empty() || data.len() > LIMIT {
                return Err("Invalid backup size (maximum 128 MiB)".into());
            }
            serde_json::from_str::<Value>(data).map_err(|_| "Backup is not valid JSON")?;
            let status = send(
                request(Method::from_bytes(b"MKCOL").unwrap(), "BakaMusic")?,
                guard,
            )
            .await?
            .status();
            // Existing collections return 405 per RFC 4918.
            if status != StatusCode::METHOD_NOT_ALLOWED {
                check(status)?;
            }
            check(
                send(
                    request(Method::PUT, BACKUP)?
                        .header("Content-Type", "application/json; charset=utf-8")
                        .body(data.to_owned()),
                    guard,
                )
                .await?
                .status(),
            )?;
            Ok(json!({"payload": null}))
        }
        Some("restore") => {
            for path in [BACKUP, LEGACY] {
                let mut response = send(request(Method::GET, path)?, guard).await?;
                if response.status() == StatusCode::NOT_FOUND {
                    continue;
                }
                check(response.status())?;
                if response.content_length().is_some_and(|n| n > LIMIT as u64) {
                    return Err("Backup exceeds 128 MiB".into());
                }
                let mut bytes = Vec::new();
                while let Some(chunk) = response.chunk().await.map_err(network_error)? {
                    if bytes.len() + chunk.len() > LIMIT {
                        return Err("Backup exceeds 128 MiB".into());
                    }
                    bytes.extend_from_slice(&chunk);
                }
                let payload = String::from_utf8(bytes).map_err(|_| "Backup is not UTF-8 text")?;
                return Ok(json!({"payload": payload}));
            }
            Err("WebDAV backup file does not exist".into())
        }
        _ => Err("Invalid WebDAV operation".into()),
    }
}

/// Engine-scoped production entry. Legacy independent ABI remains for old clients.
pub(super) fn command(engine: &super::BakaEngine, args: &[Value]) -> Result<Value, String> {
    use baka_core::workspace::{NetworkCapability, Permit};
    if args.len() != 1 || !args[0].is_object() {
        return Err("webdav_invalid_envelope".into());
    }
    let input = &args[0];
    let permit: Option<Permit> = serde_json::from_value(input["workspacePermit"].clone())
        .map_err(|_| "webdav_invalid_permit")?;
    let request = engine
        .plugin_network
        .workspace
        .admit_platform(NetworkCapability::CloudLibrary, permit.as_ref())?;
    let guard = request.guard();
    let result = engine.rt.block_on(request.run(async {
        tokio::time::timeout(
            Duration::from_secs(60),
            transfer_scoped(input, Some(&guard)),
        )
        .await
        .map_err(|_| "WebDAV request timed out".to_owned())?
    }))?;
    guard.publish(|| Ok(result))
}

/// # Safety
/// `input` must be a NUL-terminated UTF-8 JSON string. Call off the UI thread.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_webdav(input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| -> Result<_, String> {
        let raw = unsafe { super::read_str(input, "input")? };
        let input: Value = serde_json::from_str(&raw).map_err(|_| "Invalid WebDAV request")?;
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .map_err(|_| "Cannot create WebDAV runtime")?;
        let value = rt.block_on(async {
            tokio::time::timeout(Duration::from_secs(60), transfer(&input))
                .await
                .map_err(|_| "WebDAV request timed out".to_string())?
        })?;
        super::to_c_string(value.to_string())
    });
    match result {
        Ok(Ok(ptr)) => ptr,
        other => {
            super::set_last_error(match other {
                Ok(Err(e)) => e,
                _ => "WebDAV operation panicked".into(),
            });
            std::ptr::null_mut()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Arc, Mutex};

    fn run(
        steps: Vec<(&'static str, u16, &'static str)>,
        operation: &str,
    ) -> Result<Value, String> {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        rt.block_on(async {
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            let address = listener.local_addr().unwrap();
            let pending = Arc::new(Mutex::new(std::collections::VecDeque::from(steps)));
            let seen = pending.clone();
            let app = axum::Router::new().fallback(axum::routing::any(move |request: axum::extract::Request| {
                let seen = seen.clone();
                async move {
                    let (expected, status, body) = seen.lock().unwrap().pop_front().expect("unexpected WebDAV request");
                    assert_eq!(format!("{} {} ", request.method(), request.uri().path()), expected);
                    assert_eq!(request.headers()["authorization"], "Basic dXNlcjpwYXNz");
                    let bytes = axum::body::to_bytes(request.into_body(), 1024).await.unwrap();
                    if expected.starts_with("PUT") { assert_eq!(&bytes[..], b"{\"test\":true}"); }
                    axum::response::Response::builder().status(status).body(axum::body::Body::from(body)).unwrap()
                }
            }));
            let (stop, stopped) = tokio::sync::oneshot::channel();
            let server = tokio::spawn(async move {
                axum::serve(listener, app).with_graceful_shutdown(async { let _ = stopped.await; }).await.unwrap();
            });
            let input = json!({"url":format!("http://{address}/dav"),"username":"user","password":"pass","operation":operation,"payload":"{\"test\":true}"});
            let result = tokio::time::timeout(Duration::from_secs(5), transfer(&input)).await.expect("WebDAV fixture exceeded request budget");
            stop.send(()).unwrap();
            tokio::time::timeout(Duration::from_secs(5), server).await.expect("WebDAV fixture did not close").unwrap();
            assert!(pending.lock().unwrap().is_empty(), "WebDAV fixture did not receive all expected requests");
            result
        })
    }

    #[test]
    fn uploads_into_existing_collection_under_server_base() {
        run(
            vec![
                ("MKCOL /dav/BakaMusic ", 405, ""),
                ("PUT /dav/BakaMusic/BakaMusicBackup.json ", 201, ""),
            ],
            "backup",
        )
        .unwrap();
    }

    #[test]
    fn creates_collection_before_upload() {
        run(
            vec![
                ("MKCOL /dav/BakaMusic ", 201, ""),
                ("PUT /dav/BakaMusic/BakaMusicBackup.json ", 204, ""),
            ],
            "backup",
        )
        .unwrap();
    }

    #[test]
    fn falls_back_only_when_primary_is_missing() {
        let value = run(
            vec![
                ("GET /dav/BakaMusic/BakaMusicBackup.json ", 404, ""),
                (
                    "GET /dav/MusicFree/MusicFreeBackup.json ",
                    200,
                    "{\"legacy\":true}",
                ),
            ],
            "restore",
        )
        .unwrap();
        assert_eq!(value["payload"], "{\"legacy\":true}");
        assert!(
            run(
                vec![("GET /dav/BakaMusic/BakaMusicBackup.json ", 401, "")],
                "restore"
            )
            .unwrap_err()
            .contains("401")
        );
    }

    #[test]
    fn missing_backup_and_invalid_connections_are_reported() {
        assert!(
            run(
                vec![
                    ("GET /dav/BakaMusic/BakaMusicBackup.json ", 404, ""),
                    ("GET /dav/MusicFree/MusicFreeBackup.json ", 404, "")
                ],
                "restore"
            )
            .unwrap_err()
            .contains("does not exist")
        );
        for url in [
            "file:///tmp/",
            "https://user:pass@example.com",
            "https://example.com/?secret=x",
        ] {
            assert!(connection(&json!({"url":url,"username":"user","password":"pass"})).is_err());
        }
    }
}
