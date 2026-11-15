//! Bounded, epoch-scoped cover transport. Decoding/painting remain in Flutter.
use baka_core::workspace::{NetworkCapability, Permit};
use baka_plugin_host::workspace_transport::WorkspaceTransport;
use base64::{Engine as _, engine::general_purpose::STANDARD};
use reqwest::{Url, header};
use serde::Deserialize;
use serde_json::{Value, json};
use std::time::Duration;

const MAX_BYTES: usize = 10 * 1024 * 1024;
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Request {
    version: u8,
    url: String,
    max_bytes: usize,
    permit: Permit,
}

pub fn command(
    rt: &tokio::runtime::Runtime,
    workspace: &WorkspaceTransport,
    args: &[Value],
) -> Result<Value, String> {
    let input: Request =
        serde_json::from_value(args.first().cloned().ok_or("artwork_missing_request")?)
            .map_err(|_| "artwork_invalid_request")?;
    if input.version != 1 {
        return Err("artwork_invalid_request".into());
    }
    if input.max_bytes == 0 || input.max_bytes > MAX_BYTES {
        return Err("artwork_invalid_limit".into());
    }
    let url = Url::parse(&input.url).map_err(|_| "artwork_invalid_url")?;
    if !matches!(url.scheme(), "http" | "https")
        || !url.username().is_empty()
        || url.password().is_some()
    {
        return Err("artwork_invalid_url".into());
    }
    let admission = workspace.admit_permit(NetworkCapability::Artwork, &input.permit)?;
    let guard = admission.guard();
    rt.block_on(admission.run(async move {
        let redirects = reqwest::redirect::Policy::custom(move |attempt| {
            if !guard.is_current() {
                return attempt.error("workspace_request_expired");
            }
            if attempt.previous().len() > 10 {
                return attempt.error("artwork_redirect_limit");
            }
            let target = attempt.url();
            if !matches!(target.scheme(), "http" | "https") || !target.username().is_empty() || target.password().is_some() {
                return attempt.error("artwork_invalid_redirect");
            }
            attempt.follow()
        });
        let client = baka_plugin_host::http_client_builder()
            .connect_timeout(Duration::from_secs(15))
            .timeout(Duration::from_secs(20))
            .redirect(redirects)
            .build().map_err(|_| "artwork_client_failed")?;
        let mut response = client.get(url)
            .header(header::ACCEPT, "image/avif,image/webp,image/apng,image/*,*/*;q=0.8")
            .header(header::ACCEPT_ENCODING, "identity")
            .header(header::USER_AGENT, "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0 Mobile Safari/537.36")
            .send().await.map_err(|_| "artwork_request_failed")?;
        if !response.status().is_success() {
            return Err(format!("artwork_http_{}", response.status().as_u16()));
        }
        if response.content_length().is_some_and(|length| length > input.max_bytes as u64) {
            return Err("artwork_exceeds_byte_limit".into());
        }
        let mut bytes = Vec::new();
        while let Some(chunk) = response.chunk().await.map_err(|_| "artwork_body_failed")? {
            if chunk.len() > input.max_bytes.saturating_sub(bytes.len()) {
                return Err("artwork_exceeds_byte_limit".into());
            }
            bytes.extend_from_slice(&chunk);
        }
        if bytes.is_empty() { return Err("artwork_empty_response".into()); }
        Ok(json!({"version": 1, "bytes": STANDARD.encode(bytes)}))
    }))
}

#[cfg(test)]
mod tests {
    use super::*;
    fn command_value(gate: &WorkspaceTransport, command: Value) -> Value {
        gate.command(json!({"version":1,"command":command}))
            .unwrap()
    }
    fn switch(gate: &WorkspaceTransport, transition: Value) {
        let revision = command_value(gate, json!({"op":"snapshot"}))["revision"].clone();
        command_value(
            gate,
            json!({"op":"commit", "revision":revision,"transition":transition}),
        );
    }
    fn setup() -> (tokio::runtime::Runtime, WorkspaceTransport, Value) {
        let rt = tokio::runtime::Runtime::new().unwrap();
        let gate = WorkspaceTransport::default();
        command_value(&gate, json!({"op":"restore","preferences":null}));
        switch(&gate, json!({"type":"unlock","confirmed":true}));
        switch(&gate, json!({"type":"switch","mode":"online"}));
        let permit = command_value(&gate, json!({"op":"permit","capability":"artwork"}));
        (
            rt,
            gate,
            json!({"version":1,"url":"http://127.0.0.1:1/cover","maxBytes":20,"permit":permit}),
        )
    }
    #[test]
    fn rejects_invalid_url_and_limits_without_dispatch() {
        let (rt, gate, original) = setup();
        for url in [
            "file:///cover",
            "ftp://example.com/cover",
            "http://user:pass@example.com/cover",
        ] {
            let mut input = original.clone();
            input["url"] = json!(url);
            assert_eq!(
                command(&rt, &gate, &[input]).unwrap_err(),
                "artwork_invalid_url"
            );
        }
        for size in [0, MAX_BYTES + 1] {
            let mut input = original.clone();
            input["maxBytes"] = json!(size);
            assert_eq!(
                command(&rt, &gate, &[input]).unwrap_err(),
                "artwork_invalid_limit"
            );
        }
    }
    #[test]
    fn original_permit_never_recaptures_a_new_epoch_or_capability() {
        let (rt, gate, input) = setup();
        switch(&gate, json!({"type":"switch","mode":"local"}));
        switch(&gate, json!({"type":"switch","mode":"online"}));
        assert_eq!(
            command(&rt, &gate, std::slice::from_ref(&input)).unwrap_err(),
            "workspace_request_expired"
        );
        let mut wrong = input;
        wrong["permit"] = command_value(&gate, json!({"op":"permit","capability":"stream"}));
        assert_eq!(
            command(&rt, &gate, &[wrong]).unwrap_err(),
            "workspace_request_expired"
        );
    }
}
