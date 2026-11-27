//! Volatile original-policy and registry session for imported playlist refresh.
use super::{BakaEngine, RegisteredPlugin, playlist_sync_store};
use baka_core::workspace::{NetworkCapability, Permit};
use baka_plugin_host::workspace_transport::WorkspaceRequestGuard;
use serde::Deserialize;
use serde_json::{Value, json};
use std::{collections::HashMap, sync::Arc};

#[derive(Default)]
pub(super) struct Sessions {
    next: u64,
    entries: HashMap<String, Session>,
    next_context: u64,
    context: Option<Context>,
}
struct Context {
    key: String,
    scope: Value,
    hosts: HashMap<String, Arc<RegisteredPlugin>>,
    order: Vec<String>,
}
struct Session {
    guard: WorkspaceRequestGuard,
    hosts: HashMap<String, Arc<RegisteredPlugin>>,
    order: Vec<String>,
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Begin {
    version: u32,
    permit: Option<Permit>,
    plugin_permit: Option<Permit>,
}

pub(super) fn begin(engine: &BakaEngine, value: Value) -> Result<Value, String> {
    let input: Begin = serde_json::from_value(value).map_err(|_| "playlist_sync_invalid_begin")?;
    if input.version != 1 {
        return Err("playlist_sync_invalid_begin".into());
    }
    let plugin = engine
        .plugin_network
        .workspace
        .admit_platform(NetworkCapability::Plugin, input.plugin_permit.as_ref())?;
    let request = engine
        .plugin_network
        .workspace
        .admit_platform(NetworkCapability::CloudLibrary, input.permit.as_ref())?;
    let guard = request.guard();
    let plugin_scope = plugin.guard().cache_scope();
    let scope = guard.cache_scope();
    if plugin_scope["session"] != scope["session"] || plugin_scope["epoch"] != scope["epoch"] {
        return Err("playlist_sync_permit_mismatch".into());
    }
    let _operation = engine.operation.lock().unwrap_or_else(|p| p.into_inner());
    guard.clone().publish(|| {
        let hosts = engine
            .hosts
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .clone();
        let order = engine
            .order
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .clone();
        let mut sessions = engine
            .playlist_sync
            .lock()
            .unwrap_or_else(|p| p.into_inner());
        if sessions.entries.len() >= 200 {
            return Err("playlist_sync_queue_full".into());
        }
        sessions.next = sessions
            .next
            .checked_add(1)
            .ok_or("playlist_sync_session_exhausted")?;
        let id = sessions.next.to_string();
        let matching = sessions.context.as_ref().is_some_and(|context| {
            context.scope == scope
                && registry_matches(&context.hosts, &context.order, &hosts, &order)
        });
        if !matching {
            sessions.next_context = sessions
                .next_context
                .checked_add(1)
                .ok_or("playlist_sync_context_exhausted")?;
            let key = json!([sessions.next_context.to_string(), scope]).to_string();
            sessions.context = Some(Context {
                key,
                scope: scope.clone(),
                hosts: hosts.clone(),
                order: order.clone(),
            });
        }
        let context = sessions.context.as_ref().unwrap().key.clone();
        sessions.entries.insert(
            id.clone(),
            Session {
                guard,
                hosts,
                order,
            },
        );
        Ok(json!({"session":id,"context":context}))
    })
}

pub(super) fn commit(engine: &BakaEngine, value: Value) -> Result<Value, String> {
    let input: playlist_sync_store::Input =
        serde_json::from_value(value).map_err(|_| "playlist_sync_invalid_commit")?;
    let session = engine
        .playlist_sync
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .entries
        .remove(&input.session)
        .ok_or("playlist_sync_session_expired")?;
    if !session.guard.is_current() {
        return Err("workspace_request_expired".into());
    }
    let sources = baka_core::playlist_sync::sources(input.sources.clone())?;
    if sources
        .iter()
        .any(|source| !session.hosts.contains_key(&source.provider_id))
    {
        return Err("playlist_sync_source_plugin_missing".into());
    }
    let plan = playlist_sync_store::commit(&input, |transaction| {
        // Registry mutation takes this lock too. Neither SQLite writer waiting
        // nor planning holds the policy lock; only final COMMIT does.
        let _operation = engine.operation.lock().unwrap_or_else(|p| p.into_inner());
        session.guard.publish(|| {
            let hosts = engine.hosts.lock().unwrap_or_else(|p| p.into_inner());
            let order = engine.order.lock().unwrap_or_else(|p| p.into_inner());
            if *order != session.order
                || hosts.len() != session.hosts.len()
                || session.hosts.iter().any(|(id, original)| {
                    !hosts
                        .get(id)
                        .is_some_and(|slot| Arc::ptr_eq(slot, original))
                })
            {
                return Err("playlist_sync_plugin_context_changed".into());
            }
            transaction.commit().map_err(|e| e.to_string())
        })
    })?;
    session.guard.publish(|| Ok(plan))
}

pub(super) fn cancel(engine: &BakaEngine, id: &str) -> Value {
    json!(
        engine
            .playlist_sync
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .entries
            .remove(id)
            .is_some()
    )
}
impl Sessions {
    /// Called only for an actual policy epoch/admission change, under policy.
    pub fn clear(&mut self) {
        self.entries.clear();
        self.context = None;
    }
}

fn registry_matches(
    original: &HashMap<String, Arc<RegisteredPlugin>>,
    order: &[String],
    current: &HashMap<String, Arc<RegisteredPlugin>>,
    current_order: &[String],
) -> bool {
    order == current_order
        && original.len() == current.len()
        && original.iter().all(|(id, slot)| {
            current
                .get(id)
                .is_some_and(|current| Arc::ptr_eq(slot, current))
        })
}

#[cfg(test)]
#[path = "playlist_sync_tests.rs"]
mod tests;
