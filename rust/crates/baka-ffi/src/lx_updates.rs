//! LX update preparation is native. Flutter only commits the validated source
//! through its existing durable registry transaction (including rollback).
use super::{BakaEngine, PluginHost, plugin_lifecycle::Lease};
use baka_plugin_host::workspace_transport::WorkspaceRequestGuard;
use serde_json::{Value, json};
use std::{sync::Arc, time::Duration};

const LIMIT: usize = 5 * 1024 * 1024;

async fn download(
    url: &str,
    network: &baka_plugin_host::lx_network::LxNetwork,
    guard: &WorkspaceRequestGuard,
) -> Result<String, String> {
    guard
        .admit_followup()?
        .run(download_inner(url, network))
        .await
}

async fn download_inner(
    url: &str,
    network: &baka_plugin_host::lx_network::LxNetwork,
) -> Result<String, String> {
    let url = reqwest::Url::parse(url).map_err(|_| "Invalid LX update URL")?;
    if !matches!(url.scheme(), "http" | "https") || url.host_str().is_none() {
        return Err("Invalid LX update URL".into());
    }
    let client = network.client()?;
    let mut response = client
        .get(url)
        .timeout(Duration::from_secs(15))
        .send()
        .await
        .map_err(|e| e.to_string())?
        .error_for_status()
        .map_err(|e| e.to_string())?;
    if response.content_length().is_some_and(|n| n > LIMIT as u64) {
        return Err("LX update exceeds 5 MB".into());
    }
    let mut bytes = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(|e| e.to_string())? {
        if bytes.len() + chunk.len() > LIMIT {
            return Err("LX update exceeds 5 MB".into());
        }
        bytes.extend_from_slice(&chunk);
    }
    let source = String::from_utf8(bytes).map_err(|_| "LX update is not UTF-8")?;
    if source.trim().is_empty() {
        return Err("LX update is empty".into());
    }
    Ok(source)
}

async fn validate(
    source: &str,
    expected: &str,
    network: baka_plugin_host::lx_network::LxNetwork,
    lease: &Lease,
) -> Result<(), String> {
    let candidate = Arc::new(
        PluginHost::new_with_network("lx-update-validation", network)
            .await
            .map_err(|e| e.to_string())?,
    );
    lease.observe(&candidate)?;
    candidate
        .load_lx_script(source, expected)
        .await
        .map_err(|e| e.to_string())?;
    let name = candidate
        .eval_json("module.exports.platform")
        .await
        .map_err(|e| e.to_string())?;
    if name != expected {
        return Err("LX update name does not match installed plugin".into());
    }
    Ok(())
}

pub(super) async fn collect(engine: &BakaEngine, args: &[Value]) -> Result<Value, String> {
    let permit = args
        .first()
        .and_then(|value| value.get("permit"))
        .map(|value| serde_json::from_value::<baka_core::workspace::Permit>(value.clone()))
        .transpose()
        .map_err(|_| "workspace_update_permit_invalid")?;
    let request = engine.lx_network.workspace.admit_platform(
        baka_core::workspace::NetworkCapability::Update,
        permit.as_ref(),
    )?;
    let guard = request.guard();
    let lease = guard.publish(|| engine.plugin_lifecycle.capture())?;
    request
        .run(async { Ok(collect_inner(engine, &guard, &lease).await) })
        .await
}

async fn collect_inner(engine: &BakaEngine, guard: &WorkspaceRequestGuard, lease: &Lease) -> Value {
    let slots: Vec<_> = engine
        .hosts
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .iter()
        .map(|(id, slot)| (id.clone(), slot.clone()))
        .collect();
    let mut results = Vec::new();
    for (id, slot) in slots {
        if slot.metadata["kind"] != "lx" {
            continue;
        }
        let Some(host) = slot.ready_host() else {
            continue;
        };
        let Some(alert) = host.take_lx_update() else {
            continue;
        };
        let url = alert["updateUrl"]
            .as_str()
            .filter(|s| !s.is_empty())
            .or_else(|| slot.metadata["srcUrl"].as_str())
            .unwrap_or("");
        if url.is_empty() {
            continue;
        }
        let prepared = async {
            let source = download(url, &engine.lx_network, guard).await?;
            let old = host
                .eval_json("lx.currentScriptInfo.rawScript")
                .await
                .map_err(|e| e.to_string())?;
            if old == source {
                return Ok::<_, String>(None);
            }
            validate(
                &source,
                slot.metadata["platform"]
                    .as_str()
                    .ok_or("Missing LX name")?,
                engine.lx_network.clone(),
                lease,
            )
            .await?;
            Ok(Some(source))
        }
        .await;
        // Slot identity and lease validity are checked under the publication
        // lock. A removed/replaced slot or revoked epoch cannot emit an event.
        let _ = slot.publish(|| {
            if !engine
                .hosts
                .lock()
                .unwrap_or_else(|p| p.into_inner())
                .get(&id)
                .is_some_and(|current| Arc::ptr_eq(current, &slot))
            {
                return Ok(());
            }
            let mut result = json!({"id":id,"snapshot":slot.metadata["_lazySnapshot"],
                "expectedName":slot.metadata["platform"],"srcUrl":url});
            match prepared {
                Ok(Some(source)) => result["source"] = json!(source),
                Ok(None) => result["unchanged"] = json!(true),
                Err(error) => result["error"] = json!(error),
            }
            results.push(result);
            Ok(())
        });
    }
    json!(results)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn managed_local_blocks_update_download() {
        let network = baka_plugin_host::lx_network::LxNetwork::default();
        let request = network
            .workspace
            .admit(baka_core::workspace::NetworkCapability::Update)
            .unwrap();
        network
            .workspace
            .command(json!({
                "version":1,"command":{"op":"restore","preferences":null}
            }))
            .unwrap();
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        assert_eq!(
            rt.block_on(download(
                "http://127.0.0.1:9/update.js",
                &network,
                &request.guard()
            ))
            .unwrap_err(),
            "workspace_request_expired"
        );
    }

    #[test]
    fn lx_update_requires_valid_script_and_matching_name() {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        let code = "/**\n * @name Fixture\n */\nlx.on('request',()=> 'https://example.test/a');lx.send('inited',{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});";
        let owner = Arc::new(super::super::plugin_lifecycle::Owner::default());
        let lease = owner.capture().unwrap();
        let network = baka_plugin_host::lx_network::LxNetwork::default();
        let request = network
            .workspace
            .admit(baka_core::workspace::NetworkCapability::Update)
            .unwrap();
        rt.block_on(async {
            validate(code, "Fixture", Default::default(), &lease)
                .await
                .unwrap();
            assert!(
                validate(code, "Different", Default::default(), &lease)
                    .await
                    .unwrap_err()
                    .contains("name")
            );
            assert!(
                validate(
                    "throw Error('broken')",
                    "Fixture",
                    Default::default(),
                    &lease
                )
                .await
                .is_err()
            );
            assert!(
                download("file:///tmp/plugin.js", &network, &request.guard())
                    .await
                    .is_err()
            );
        });
    }
}
