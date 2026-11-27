//! In-flight metadata belongs to its consumers, not to the first caller.
use super::RegisteredPlugin;
pub(super) use super::shared_request::Requests;
use baka_plugin_host::workspace_transport::WorkspaceRequestGuard;
use futures_util::FutureExt;
#[cfg(test)]
use futures_util::future::WeakShared;
use serde_json::{Value, json};
use std::sync::Arc;

/// Presentation enrichment follows the same merge contract as source retries.
/// Keep raw getMusicInfo calls compatible for existing plugin API consumers.
pub(super) async fn enriched(
    slot: &Arc<RegisteredPlugin>,
    rt: Arc<tokio::runtime::Runtime>,
    args: &[Value],
    guard: &WorkspaceRequestGuard,
) -> Result<Value, String> {
    let mut track = args
        .first()
        .filter(|v| v.is_object())
        .cloned()
        .ok_or("missing track")?;
    let info = get(slot, rt, args, guard).await?;
    super::quality_request::merge_metadata(&mut track, info);
    Ok(track)
}

pub(super) async fn get(
    slot: &Arc<RegisteredPlugin>,
    rt: Arc<tokio::runtime::Runtime>,
    args: &[Value],
    guard: &WorkspaceRequestGuard,
) -> Result<Value, String> {
    guard.publish(|| Ok(()))?;
    let mut scope = guard.cache_scope();
    // This fixed operation may have a Stream (resolver) or Plugin (UI)
    // admission. Each consumer is independently admitted and publication is
    // checked again below. Never cross a workspace session/epoch or plugin
    // registry generation; the latter owns this entire map.
    if let Some(scope) = scope.as_object_mut() {
        scope.remove("capability");
    }
    let key = json!([scope, args]).to_string();
    let work = slot.info_requests.join(key, || {
        let request = guard.admit_followup()?;
        let slot = slot.clone();
        let args = args.to_vec();
        Ok(async move {
            request
                .run(async {
                    let host = slot.get(rt).await?;
                    host.call_entry("entities.get", &[json!({"entity":args[0]})])
                        .await
                        .map_err(|e| e.to_string())
                })
                .await
        }
        .boxed())
    })?;
    // The map holds only WeakShared. Last-waiter drop synchronously drops the
    // entry future, triggering per-entry HTTP/timer cancellation. No detached
    // task or success/error cache can keep an obsolete request alive.
    let result = work.await;
    guard.publish(|| Ok(()))?;
    slot.publish(|| result)
}

#[cfg(test)]
#[path = "metadata_request_tests.rs"]
mod tests;
