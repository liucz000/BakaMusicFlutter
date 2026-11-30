//! Fixed read admission keeps cache controls outside provider request payloads.
use super::{
    RegisteredPlugin,
    read_cache::{self, Policy},
};
use baka_plugin_host::workspace_transport::WorkspaceRequestGuard;
use futures_util::FutureExt;
use serde::Deserialize;
use serde_json::{Value, json};
use std::sync::{Arc, atomic::Ordering};
#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Input {
    entry: String,
    args: Vec<Value>,
    #[serde(default)]
    cache_policy: Option<Value>,
}
pub(super) fn allowed(entry: &str) -> bool {
    matches!(
        entry,
        "search"
            | "entities.get"
            | "collections.members"
            | "discovery.daily"
            | "discovery.playlistTags"
            | "discovery.playlists"
            | "discovery.charts"
            | "discovery.hotSearch"
            | "comments.list"
    )
}
pub(super) async fn execute(
    slot: &Arc<RegisteredPlugin>,
    rt: Arc<tokio::runtime::Runtime>,
    args: &[Value],
    guard: &WorkspaceRequestGuard,
) -> Result<Value, String> {
    if args.len() != 1 {
        return Err("remote read requires one named request".into());
    }
    let input: Input =
        serde_json::from_value(args[0].clone()).map_err(|_| "invalid remote read request")?;
    read(
        slot,
        rt,
        &input.entry,
        &input.args,
        Policy::parse(input.cache_policy.as_ref())?,
        guard,
    )
    .await
}
pub(super) async fn read(
    slot: &Arc<RegisteredPlugin>,
    rt: Arc<tokio::runtime::Runtime>,
    entry: &str,
    args: &[Value],
    policy: Policy,
    guard: &WorkspaceRequestGuard,
) -> Result<Value, String> {
    if !allowed(entry) {
        return Err("unsupported cached read operation".into());
    }
    if args.len() != 1 || !args[0].is_object() {
        return Err("plugin capability requires one named request object".into());
    }
    guard.publish(|| Ok(()))?;
    slot.publish(|| Ok(()))?;
    if entry == "entities.get" && args[0]["entity"]["kind"] == "music" {
        let entity = baka_core::entity_snapshot::canonicalize(
            args[0].get("entity").ok_or("missing entity")?,
        )?;
        return super::metadata_request::get_policy(slot, rt, &entity, policy, guard).await;
    }
    let account = slot.account_revision.load(Ordering::Acquire);
    let key = super::metadata_request::scope(slot, guard, account, entry, args);
    let disk_key = read_cache::key(&json!([slot.descriptor_digest, entry, args]));
    let ttl = match entry {
        "search" => read_cache::SEARCH_TTL,
        "comments.list" => read_cache::COMMENT_TTL,
        "entities.get" | "collections.members" => read_cache::ENTITY_TTL,
        _ => read_cache::DISCOVERY_TTL,
    };
    let accept: fn(&Value) -> bool = if entry == "entities.get" {
        Value::is_object
    } else {
        |_| true
    };
    guard.publish(|| Ok(()))?;
    let store = slot.publish_account(account, || {
        let store = read_cache::store::Store::for_slot(slot);
        slot.read_requests.hydrate(&key, ttl, accept, || {
            store
                .as_ref()
                .and_then(|store| store.read(&disk_key))
                .map(|saved| (saved.value, saved.remaining))
        });
        Ok(store)
    })?;
    // Admit before join takes the cache lock to preserve transport-first ordering.
    let request = guard.admit_followup()?;
    let work = slot
        .read_requests
        .join(key.clone(), policy, ttl, accept, || {
            let slot = slot.clone();
            let args = args.to_vec();
            let entry = entry.to_owned();
            Ok(async move {
                let value = request
                    .run(async {
                        let host = slot.get(rt).await?;
                        if entry == "comments.list" {
                            super::comment_request::resolve(&host, &args).await
                        } else {
                            host.call_entry(&entry, &args)
                                .await
                                .map_err(|e| e.to_string())
                        }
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
            slot.read_requests
                .publish_fetched_value(&key, value, |remaining| {
                    store.write(&disk_key, value, remaining).is_some()
                });
            slot.read_requests
                .publish_retired(&key, || store.remove(&disk_key).is_some());
        }
        result
    })
}
