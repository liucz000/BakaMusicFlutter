//! Raw provider deltas are shared; each consumer merges its own snapshot.
use super::{
    RegisteredPlugin,
    read_cache::{Cache, ENTITY_TTL, Policy},
};
use baka_plugin_host::workspace_transport::WorkspaceRequestGuard;
use futures_util::FutureExt;
use serde_json::{Value, json};
use std::sync::Arc;
pub(super) type Requests = Cache;

pub(super) fn scope(
    slot: &RegisteredPlugin,
    guard: &WorkspaceRequestGuard,
    account: u64,
    entry: &str,
    args: &[Value],
) -> String {
    let mut scope = guard.cache_scope();
    if let Some(scope) = scope.as_object_mut() {
        scope.remove("capability");
    }
    super::read_cache::key(&json!([
        scope,
        slot.descriptor_digest,
        account,
        entry,
        args
    ]))
}
pub(super) async fn enriched(
    slot: &Arc<RegisteredPlugin>,
    rt: Arc<tokio::runtime::Runtime>,
    args: &[Value],
    guard: &WorkspaceRequestGuard,
) -> Result<Value, String> {
    let mut track = baka_core::entity_snapshot::canonicalize(args.first().ok_or("missing track")?)?;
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
    let policy = Policy::options(args.get(1))?;
    let track = baka_core::entity_snapshot::canonicalize(args.first().ok_or("missing track")?)?;
    get_policy(slot, rt, &track, policy, guard).await
}
pub(super) async fn get_policy(
    slot: &Arc<RegisteredPlugin>,
    rt: Arc<tokio::runtime::Runtime>,
    track: &Value,
    policy: Policy,
    guard: &WorkspaceRequestGuard,
) -> Result<Value, String> {
    guard.publish(|| Ok(()))?;
    slot.publish(|| Ok(()))?;
    let account = slot
        .account_revision
        .load(std::sync::atomic::Ordering::Acquire);
    let args = vec![json!({"entity":track})];
    let key = scope(slot, guard, account, "entities.get", &args);
    let disk_key = super::read_cache::key(&json!([slot.descriptor_digest, "entities.get", args]));
    guard.publish(|| Ok(()))?;
    let store = slot.publish_account(account, || {
        let store = super::read_cache::store::Store::for_slot(slot);
        slot.info_requests
            .hydrate(&key, ENTITY_TTL, Value::is_object, || {
                store
                    .as_ref()
                    .and_then(|store| store.read(&disk_key))
                    .map(|saved| (saved.value, saved.remaining))
            });
        Ok(store)
    })?;
    // Admit before join takes the cache lock to preserve transport-first ordering.
    let request = guard.admit_followup()?;
    let work =
        slot.info_requests
            .join(key.clone(), policy, ENTITY_TTL, Value::is_object, || {
                let slot = slot.clone();
                Ok(async move {
                    let value = request
                        .run(async {
                            let host = slot.get(rt).await?;
                            host.call_entry("entities.get", &args)
                                .await
                                .map_err(|e| e.to_string())
                        })
                        .await?;
                    slot.publish_account(account, || Ok(value))
                }
                .boxed())
            })?;
    let result = work.await;
    guard.publish(|| Ok(()))?;
    slot.publish_account(account, || {
        if let (Ok(value), Some(store)) = (&result, store) {
            slot.info_requests
                .publish_fetched_value(&key, value, |remaining| {
                    store.write(&disk_key, value, remaining).is_some()
                });
            slot.info_requests
                .publish_retired(&key, || store.remove(&disk_key).is_some());
        }
        result
    })
}
#[cfg(test)]
#[path = "metadata_request_tests.rs"]
mod tests;
