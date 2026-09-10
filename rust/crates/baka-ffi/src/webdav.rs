use reqwest::{Client, Method, StatusCode, Url};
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
    let (base, username, password) = connection(input)?;
    let client = Client::builder()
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
            let status = request(Method::from_bytes(b"MKCOL").unwrap(), "BakaMusic")?
                .send()
                .await
                .map_err(network_error)?
                .status();
            // Existing collections return 405 per RFC 4918.
            if status != StatusCode::METHOD_NOT_ALLOWED {
                check(status)?;
            }
            check(
                request(Method::PUT, BACKUP)?
                    .header("Content-Type", "application/json; charset=utf-8")
                    .body(data.to_owned())
                    .send()
                    .await
                    .map_err(network_error)?
                    .status(),
            )?;
            Ok(json!({"payload": null}))
        }
        Some("restore") => {
            for path in [BACKUP, LEGACY] {
                let mut response = request(Method::GET, path)?
                    .send()
                    .await
                    .map_err(network_error)?;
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
    use std::{
        io::{Read, Write},
        net::TcpListener,
        thread,
    };

    fn run(
        steps: Vec<(&'static str, u16, &'static str)>,
        operation: &str,
    ) -> Result<Value, String> {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap();
        let server = thread::spawn(move || {
            for (expected, status, body) in steps {
                let (mut stream, _) = listener.accept().unwrap();
                stream
                    .set_read_timeout(Some(Duration::from_secs(5)))
                    .unwrap();
                let mut bytes = Vec::new();
                loop {
                    let mut buffer = [0; 4096];
                    let count = stream.read(&mut buffer).unwrap();
                    assert!(count > 0);
                    bytes.extend_from_slice(&buffer[..count]);
                    if let Some(end) = bytes.windows(4).position(|w| w == b"\r\n\r\n") {
                        let header = String::from_utf8_lossy(&bytes[..end]).to_lowercase();
                        let length = header
                            .lines()
                            .find_map(|line| line.strip_prefix("content-length: "))
                            .map(|s| s.parse::<usize>().unwrap())
                            .unwrap_or(0);
                        if bytes.len() >= end + 4 + length {
                            break;
                        }
                    }
                }
                let request = String::from_utf8(bytes).unwrap();
                assert!(request.starts_with(expected), "{request}");
                assert!(
                    request
                        .to_lowercase()
                        .contains("authorization: basic dxnlcjpwyxnz")
                );
                if expected.starts_with("PUT") {
                    assert!(request.ends_with("{\"test\":true}"));
                }
                write!(stream, "HTTP/1.1 {status} Test\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}", body.len()).unwrap();
            }
        });
        let input = json!({"url": format!("http://{address}/dav"), "username":"user", "password":"pass", "operation":operation, "payload":"{\"test\":true}"});
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        let result = rt.block_on(transfer(&input));
        server.join().unwrap();
        result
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
