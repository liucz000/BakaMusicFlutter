//! Shared, live LX transport policy. In-flight requests retain their client;
//! later requests (including background work) observe the newest proxy.
use reqwest::{Client, Url};
use std::sync::{Arc, Mutex};
use std::time::Duration;

#[derive(Default)]
struct State {
    proxy: Option<String>,
    probe: bool,
    client: Option<Client>,
}

#[derive(Clone, Default)]
pub struct LxNetwork {
    state: Arc<Mutex<State>>,
    pub workspace: crate::workspace_transport::WorkspaceTransport,
}

impl LxNetwork {
    pub fn configure(&self, proxy: Option<&str>, probe: bool) -> Result<(), String> {
        let proxy = proxy.filter(|s| !s.trim().is_empty()).map(str::trim);
        if let Some(proxy) = proxy {
            let url = Url::parse(proxy).map_err(|_| "Invalid LX proxy URL")?;
            if !matches!(url.scheme(), "http" | "https") || url.host_str().is_none() {
                return Err("Invalid LX proxy URL".into());
            }
        }
        let mut state = self.state.lock().unwrap_or_else(|p| p.into_inner());
        if state.proxy.as_deref() != proxy {
            state.proxy = proxy.map(str::to_owned);
            state.client = None;
        }
        state.probe = probe;
        Ok(())
    }

    pub fn client(&self) -> Result<Client, String> {
        if !self.workspace.allowed() {
            return Err("workspace_network_disabled".into());
        }
        let policy = self.workspace.clone();
        let mut state = self.state.lock().unwrap_or_else(|p| p.into_inner());
        if let Some(client) = &state.client {
            return Ok(client.clone());
        }
        let mut builder =
            Client::builder().redirect(reqwest::redirect::Policy::custom(move |attempt| {
                if !policy.allowed() {
                    attempt.error("workspace_network_disabled")
                } else if !matches!(attempt.url().scheme(), "http" | "https") {
                    attempt.error("LX redirect protocol is not accepted")
                } else if attempt.previous().len() > 5 {
                    attempt.error("too many redirects")
                } else {
                    attempt.follow()
                }
            }));
        if let Some(proxy) = &state.proxy {
            builder = builder.proxy(reqwest::Proxy::all(proxy).map_err(|e| e.to_string())?);
        }
        let client = builder.build().map_err(|e| e.to_string())?;
        state.client = Some(client.clone());
        Ok(client)
    }

    pub fn probes_enabled(&self) -> bool {
        self.state.lock().unwrap_or_else(|p| p.into_inner()).probe
    }

    /// Drop the stream immediately after headers, even if Range is ignored.
    /// Only HTTP status failures are retryable, matching the desktop manager.
    pub async fn probe(&self, url: &str) -> Result<(), (String, bool)> {
        self.workspace
            .run(baka_core::workspace::NetworkCapability::Stream, async {
                Ok(self.probe_transport(url).await)
            })
            .await
            .map_err(|e| (e, false))?
    }

    async fn probe_transport(&self, url: &str) -> Result<(), (String, bool)> {
        let parsed = Url::parse(url).map_err(|_| ("Invalid LX media URL".into(), false))?;
        if !matches!(parsed.scheme(), "http" | "https") || parsed.host_str().is_none() {
            return Err(("Invalid LX media URL".into(), false));
        }
        let response = self
            .client()
            .map_err(|e| (e, false))?
            .get(parsed)
            .header("Range", "bytes=0-1")
            .header("User-Agent", "Mozilla/5.0 BakaMusic LX Compatibility/2.0")
            .timeout(Duration::from_secs(8))
            .send()
            .await
            .map_err(|e| (e.to_string(), false))?;
        if !matches!(response.status().as_u16(), 200 | 206) {
            return Err((
                format!(
                    "LX media URL probe failed with HTTP {}",
                    response.status().as_u16()
                ),
                true,
            ));
        }
        Ok(())
    }
}

#[cfg(test)]
mod workspace_tests {
    use super::*;

    #[tokio::test]
    async fn blocked_probe_is_not_retryable_and_never_builds_client() {
        let network = LxNetwork::default();
        network
            .workspace
            .command(serde_json::json!({
                "version":1,"command":{"op":"restore","preferences":null}
            }))
            .unwrap();
        let error = network.probe("http://127.0.0.1:9/").await.unwrap_err();
        assert_eq!(error, ("workspace_network_disabled".into(), false));
        assert!(network.state.lock().unwrap().client.is_none());
    }
}
