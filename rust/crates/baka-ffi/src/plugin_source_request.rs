//! Bounded plugin/subscription source transfer with the original task permit.
//! Registration and script execution stay in the existing plugin owner.
use baka_core::workspace::{NetworkCapability, Permit};
use baka_plugin_host::{limits::PLUGIN_SOURCE_BYTES, workspace_transport::WorkspaceTransport};
use reqwest::{Url, header};
use serde::Deserialize;
use serde_json::{Value, json};
use std::time::Duration;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Request {
    version: u8,
    url: String,
    permit: Option<Permit>,
}

fn valid_url(url: &Url) -> bool {
    matches!(url.scheme(), "http" | "https")
        && url.host_str().is_some()
        && url.username().is_empty()
        && url.password().is_none()
}

pub fn command(
    rt: &tokio::runtime::Runtime,
    workspace: &WorkspaceTransport,
    args: &[Value],
) -> Result<Value, String> {
    rt.block_on(fetch(workspace, args))
}

async fn fetch(workspace: &WorkspaceTransport, args: &[Value]) -> Result<Value, String> {
    let input: Request = serde_json::from_value(
        args.first()
            .cloned()
            .ok_or("plugin_source_missing_request")?,
    )
    .map_err(|_| "plugin_source_invalid_request")?;
    if input.version != 1 {
        return Err("plugin_source_invalid_request".into());
    }
    let url = Url::parse(&input.url).map_err(|_| "plugin_source_invalid_url")?;
    if !valid_url(&url) {
        return Err("plugin_source_invalid_url".into());
    }
    let admission = workspace.admit_platform(NetworkCapability::Plugin, input.permit.as_ref())?;
    let guard = admission.guard();
    admission
        .run(async move {
            let redirects = reqwest::redirect::Policy::custom(move |attempt| {
                if !guard.is_current() {
                    return attempt.error("workspace_request_expired");
                }
                if attempt.previous().len() > 10 {
                    return attempt.error("plugin_source_redirect_limit");
                }
                if !valid_url(attempt.url()) {
                    return attempt.error("plugin_source_invalid_redirect");
                }
                attempt.follow()
            });
            let client = baka_plugin_host::http_client_builder()
                .connect_timeout(Duration::from_secs(15))
                .timeout(Duration::from_secs(20))
                // Script hosts may reject anonymous HTTP clients with 403.
                .user_agent("BakaMusic/Flutter")
                .redirect(redirects)
                .build()
                .map_err(|_| "plugin_source_client_failed")?;
            let mut response = client
                .get(url)
                .header(
                    header::ACCEPT,
                    "application/javascript, text/javascript, */*",
                )
                .header(header::ACCEPT_ENCODING, "identity")
                .send()
                .await
                .map_err(|_| "plugin_source_request_failed")?;
            if !response.status().is_success() {
                return Err(format!("plugin_source_http_{}", response.status().as_u16()));
            }
            if response
                .content_length()
                .is_some_and(|size| size > PLUGIN_SOURCE_BYTES as u64)
            {
                return Err("plugin_source_exceeds_byte_limit".into());
            }
            let mut bytes = Vec::new();
            while let Some(chunk) = response
                .chunk()
                .await
                .map_err(|_| "plugin_source_body_failed")?
            {
                if chunk.len() > PLUGIN_SOURCE_BYTES.saturating_sub(bytes.len()) {
                    return Err("plugin_source_exceeds_byte_limit".into());
                }
                bytes.extend_from_slice(&chunk);
            }
            let source = String::from_utf8(bytes).map_err(|_| "plugin_source_invalid_utf8")?;
            if source.trim().is_empty() {
                return Err("plugin_source_empty_response".into());
            }
            Ok(json!({"version":1,"source":source}))
        })
        .await
}

/// Phone previews keep the original workspace admission and also abort when
/// their foreground receiver is dismissed, expires or is replaced.
pub(super) fn phone_command(engine: &super::BakaEngine, args: &[Value]) -> Result<Value, String> {
    let input = args.first().ok_or("phone_import_missing_request")?;
    let session_id = input["sessionId"]
        .as_str()
        .ok_or("phone_import_missing_session")?;
    let cancellation = super::plugin_phone_import::cancellation(engine, session_id)?;
    let mut request = input.clone();
    request
        .as_object_mut()
        .ok_or("phone_import_invalid_request")?
        .remove("sessionId");
    let args = [request];
    engine.rt.block_on(async {
        tokio::select! {
            biased;
            _ = cancellation.cancelled() => Err("phone_import_session_closed".into()),
            value = fetch(&engine.plugin_network.workspace, &args) => {
                cancellation.publish(|| value)
            }
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    fn apply(gate: &WorkspaceTransport, command: Value) -> Value {
        gate.command(json!({"version":1,"command":command}))
            .unwrap()
    }
    fn transition(gate: &WorkspaceTransport, transition: Value) {
        let revision = apply(gate, json!({"op":"snapshot"}))["revision"].clone();
        apply(
            gate,
            json!({"op":"commit","revision":revision,"transition":transition}),
        );
    }
    fn setup() -> (tokio::runtime::Runtime, WorkspaceTransport, Value) {
        let rt = tokio::runtime::Runtime::new().unwrap();
        let gate = WorkspaceTransport::default();
        apply(&gate, json!({"op":"restore","preferences":null}));
        transition(&gate, json!({"type":"unlock","confirmed":true}));
        transition(&gate, json!({"type":"switch","mode":"online"}));
        let permit = apply(&gate, json!({"op":"permit","capability":"plugin"}));
        (
            rt,
            gate,
            json!({"version":1,"url":"http://127.0.0.1:1/script","permit":permit}),
        )
    }
    #[test]
    fn source_http_accepts_six_and_ten_mib_and_bounds_declared_and_chunked_bodies() {
        use std::io::{Read, Write};
        use std::net::TcpListener;

        let (rt, gate, request) = setup();
        for (size, chunked) in [
            (6 * 1024 * 1024, false),
            (PLUGIN_SOURCE_BYTES, true),
            (PLUGIN_SOURCE_BYTES + 1, false),
            (PLUGIN_SOURCE_BYTES + 1, true),
        ] {
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let address = listener.local_addr().unwrap();
            let source = format!("// @baka-provider 2\n/*{}*/", " ".repeat(size - 24));
            assert_eq!(source.len(), size);
            let expected = source.clone();
            let (finish, finished) = std::sync::mpsc::channel();
            let server = std::thread::spawn(move || {
                let (mut stream, _) = listener.accept().unwrap();
                stream
                    .set_read_timeout(Some(Duration::from_secs(5)))
                    .unwrap();
                stream
                    .set_write_timeout(Some(Duration::from_secs(5)))
                    .unwrap();
                let mut head = Vec::new();
                while !head.ends_with(b"\r\n\r\n") {
                    let mut byte = [0];
                    stream.read_exact(&mut byte).unwrap();
                    head.push(byte[0]);
                }
                // Model script hosts that reject anonymous download clients.
                let head = String::from_utf8(head).unwrap().to_ascii_lowercase();
                if !head.contains("\r\nuser-agent: bakamusic/flutter\r\n") {
                    stream.write_all(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").unwrap();
                    let _ = finished.recv_timeout(Duration::from_secs(25));
                    return;
                }
                if chunked {
                    stream.write_all(b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n").unwrap();
                    for bytes in source.as_bytes().chunks(64 * 1024) {
                        // Rejection may close the socket before the final frame.
                        if write!(stream, "{:x}\r\n", bytes.len())
                            .and_then(|_| stream.write_all(bytes))
                            .and_then(|_| stream.write_all(b"\r\n"))
                            .is_err()
                        {
                            return;
                        }
                    }
                    let _ = stream.write_all(b"0\r\n\r\n");
                } else {
                    write!(
                        stream,
                        "HTTP/1.1 200 OK\r\nContent-Length: {size}\r\nConnection: close\r\n\r\n"
                    )
                    .unwrap();
                    if size <= PLUGIN_SOURCE_BYTES {
                        stream.write_all(source.as_bytes()).unwrap();
                    }
                }
                // Keep the fixture socket alive through native body consumption.
                let _ = finished.recv_timeout(Duration::from_secs(25));
            });
            let mut input = request.clone();
            input["url"] = json!(format!("http://{address}/source.js"));
            let result = command(&rt, &gate, &[input]);
            let _ = finish.send(());
            server.join().unwrap();
            if size <= PLUGIN_SOURCE_BYTES {
                assert_eq!(
                    result
                        .unwrap_or_else(|error| panic!("size={size}, chunked={chunked}: {error}"))
                        ["source"],
                    expected
                );
            } else {
                assert_eq!(result.unwrap_err(), "plugin_source_exceeds_byte_limit");
            }
        }
        // Increasing source admission cannot authorize a task from an old epoch.
        transition(&gate, json!({"type":"switch","mode":"local"}));
        transition(&gate, json!({"type":"switch","mode":"online"}));
        assert_eq!(
            command(&rt, &gate, &[request]).unwrap_err(),
            "workspace_request_expired"
        );
    }
    #[test]
    fn rejects_protocol_credentials_and_invalid_envelopes() {
        let (rt, gate, request) = setup();
        for url in [
            "file:///plugin.js",
            "ftp://example.test/script",
            "http://user:pass@example.test/script",
        ] {
            let mut input = request.clone();
            input["url"] = json!(url);
            assert_eq!(
                command(&rt, &gate, &[input]).unwrap_err(),
                "plugin_source_invalid_url"
            );
        }
        for input in [
            json!({"version":2,"url":"https://example.test"}),
            json!({"version":1,"url":"https://example.test","maxBytes":9999999}),
        ] {
            assert_eq!(
                command(&rt, &gate, &[input]).unwrap_err(),
                "plugin_source_invalid_request"
            );
        }
    }
    #[test]
    fn missing_permit_cannot_bypass_a_managed_owner() {
        let (rt, gate, mut request) = setup();
        request.as_object_mut().unwrap().remove("permit");
        assert_eq!(
            command(&rt, &gate, &[request]).unwrap_err(),
            "workspace_permit_required"
        );
    }
    #[test]
    fn wrong_and_old_permits_cannot_enter_a_new_epoch() {
        let (rt, gate, request) = setup();
        let mut wrong = request.clone();
        wrong["permit"] = apply(&gate, json!({"op":"permit","capability":"artwork"}));
        assert_eq!(
            command(&rt, &gate, &[wrong]).unwrap_err(),
            "workspace_request_expired"
        );
        transition(&gate, json!({"type":"switch","mode":"local"}));
        transition(&gate, json!({"type":"switch","mode":"online"}));
        assert_eq!(
            command(&rt, &gate, &[request]).unwrap_err(),
            "workspace_request_expired"
        );
    }
}
