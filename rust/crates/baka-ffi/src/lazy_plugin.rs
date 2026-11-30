//! A registry generation owns immutable descriptors and per-plugin single-flight
//! initialization. Old requests retain their generation; completion never writes
//! into the current registry. Catalog reads never initialize a plugin.
use super::{PendingPlugin, PluginHost, host_metadata, load_host};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::sync::{Arc, OnceLock};
use tokio::runtime::Runtime;

pub(super) struct RegisteredPlugin {
    pub metadata: Value,
    pub descriptor_digest: String,
    pub account_revision: Arc<std::sync::atomic::AtomicU64>,
    account_publication: std::sync::Mutex<()>,
    pub read_requests: super::read_cache::Cache,
    pub info_requests: super::metadata_request::Requests,
    pub lyric_requests: super::lyric_request::Requests,
    source: PendingPlugin,
    lease: super::plugin_lifecycle::Lease,
    host: OnceLock<Result<Arc<PluginHost>, String>>,
}

fn fingerprint(source: &PendingPlugin, metadata: &Value) -> String {
    let bytes = serde_json::to_vec(&json!([
        env!("BAKA_PLUGIN_ABI"),
        source.id,
        source.source,
        source.src_url,
        source.variables,
        metadata
    ]))
    .unwrap();
    Sha256::digest(bytes)
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}

pub(super) fn snapshot(source: &PendingPlugin, metadata: &Value) -> String {
    json!({"version":2,"digest":fingerprint(source, metadata),"metadata":metadata}).to_string()
}

pub(super) fn cached_metadata(source: &PendingPlugin) -> Option<Value> {
    let cached: Value = serde_json::from_str(source.snapshot.as_deref()?).ok()?;
    let metadata = &cached["metadata"];
    if cached["version"] != 2
        || !metadata.is_object()
        || metadata["id"] != source.id
        || metadata["srcUrl"] != source.src_url
        || !valid_v2_metadata(metadata)
        || cached["digest"].as_str()? != fingerprint(source, metadata)
    {
        return None;
    }
    Some(metadata.clone())
}

fn valid_v2_metadata(metadata: &Value) -> bool {
    let Ok(manifest) =
        baka_core::plugin_contract::PackageManifest::from_value(metadata["manifest"].clone())
    else {
        return false;
    };
    let value: Value = manifest.clone().into();
    metadata["id"] == manifest.id()
        && metadata["displayName"] == manifest.name()
        && value
            .as_object()
            .unwrap()
            .iter()
            .all(|(key, value)| metadata.get(key) == Some(value))
}

impl RegisteredPlugin {
    pub fn task_source(&self) -> PendingPlugin {
        self.source.clone()
    }
    pub fn read_storage_context(&self) -> Option<(String, String, String)> {
        Some((
            self.source.storage_root.clone()?,
            self.source.id.clone(),
            self.source.variables.clone(),
        ))
    }
    pub fn ready(
        host: Arc<PluginHost>,
        metadata: Value,
        source: PendingPlugin,
        lease: super::plugin_lifecycle::Lease,
    ) -> Arc<Self> {
        Arc::new(Self {
            descriptor_digest: fingerprint(&source, &metadata),
            metadata,
            account_revision: Default::default(),
            account_publication: Default::default(),
            read_requests: Default::default(),
            info_requests: Default::default(),
            lyric_requests: super::read_cache::Cache::bounded(32),
            source,
            lease,
            host: OnceLock::from(Ok(host)),
        })
    }
    pub fn deferred(
        source: PendingPlugin,
        metadata: Value,
        lease: super::plugin_lifecycle::Lease,
    ) -> Arc<Self> {
        Arc::new(Self {
            descriptor_digest: fingerprint(&source, &metadata),
            metadata,
            account_revision: Default::default(),
            account_publication: Default::default(),
            read_requests: Default::default(),
            info_requests: Default::default(),
            lyric_requests: super::read_cache::Cache::bounded(32),
            source,
            lease,
            host: OnceLock::new(),
        })
    }
    pub fn deferred_for(&self, lease: super::plugin_lifecycle::Lease) -> Arc<Self> {
        let mut source = self.source.clone();
        source.lease = Some(lease.clone());
        source.snapshot = self.metadata["_lazySnapshot"].as_str().map(str::to_owned);
        let mut slot = Self::deferred(source, self.metadata.clone(), lease);
        Arc::get_mut(&mut slot).unwrap().account_revision = self.account_revision.clone();
        slot
    }
    pub fn state(&self) -> Value {
        if !self.lease.is_active() {
            return json!({"state":"stopped"});
        }
        match self.host.get() {
            None => json!({"state":"pending"}),
            Some(Ok(_)) => json!({"state":"ready"}),
            Some(Err(error)) => json!({"state":"failed","error":error}),
        }
    }
    pub fn publish<T>(&self, action: impl FnOnce() -> Result<T, String>) -> Result<T, String> {
        self.lease.publish(action)
    }
    pub fn publish_account<T>(
        &self,
        revision: u64,
        action: impl FnOnce() -> Result<T, String>,
    ) -> Result<T, String> {
        self.publish(|| {
            // Match lease publication's transport-before-registry order.
            let _publication = self
                .account_publication
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            if self
                .account_revision
                .load(std::sync::atomic::Ordering::Acquire)
                != revision
            {
                return Err("plugin_account_changed".into());
            }
            action()
        })
    }
    pub fn account_changed(&self) {
        let _publication = self
            .account_publication
            .lock()
            .unwrap_or_else(|p| p.into_inner());
        super::lyric_request::clear_persisted(self);
        if super::read_cache::store::clear(self).is_none() {
            baka_logging::record(
                "WARN",
                "cache",
                "ReadStore",
                "Saved read invalidation failed",
                "",
            );
        }
        self.account_revision
            .fetch_add(1, std::sync::atomic::Ordering::AcqRel);
    }
    #[cfg(test)]
    pub fn ready_host(&self) -> Option<Arc<PluginHost>> {
        if !self.lease.is_active() {
            return None;
        }
        self.host
            .get()
            .and_then(|result| result.as_ref().ok())
            .cloned()
    }
    pub async fn get(self: &Arc<Self>, rt: Arc<Runtime>) -> Result<Arc<PluginHost>, String> {
        self.lease.publish(|| Ok(()))?;
        if let Some(result) = self.host.get() {
            return self.lease.publish(|| result.clone());
        }
        let slot = self.clone();
        // Blocking loader uses Runtime::block_on. Keep it off Tokio workers;
        // cancellation of one waiter does not cancel shared initialization.
        let result = tokio::task::spawn_blocking(move || {
            slot.host
                .get_or_init(|| {
                    std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                        let source = &slot.source;
                        slot.lease.publish(|| Ok(()))?;
                        let host = load_host(
                            &rt,
                            &source.id,
                            &source.source,
                            &source.src_url,
                            &source.variables,
                            source.network.clone(),
                            &slot.lease,
                        )?;
                        if let Some(root) = &source.storage_root {
                            rt.block_on(host.configure_storage(std::path::Path::new(root)))
                                .map_err(|e| e.to_string())?;
                        }
                        let actual = host_metadata(&rt, &host, &source.id, &source.src_url)?;
                        let mut expected = slot.metadata.clone();
                        expected.as_object_mut().unwrap().remove("_lazySnapshot");
                        if actual != expected {
                            return Err(format!(
                                "Plugin {} metadata changed; reload the plugin",
                                source.id
                            ));
                        }
                        slot.lease.publish(|| Ok(host))
                    }))
                    .unwrap_or_else(|_| {
                        Err("Plugin initialization panicked; reload the plugin".into())
                    })
                })
                .clone()
        })
        .await
        .map_err(|e| format!("Plugin initialization task: {e}"))?;
        self.lease.publish(|| result)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::load_pending;

    fn runtime() -> Arc<Runtime> {
        Arc::new(
            tokio::runtime::Builder::new_multi_thread()
                .worker_threads(2)
                .enable_all()
                .build()
                .unwrap(),
        )
    }
    fn source() -> PendingPlugin {
        PendingPlugin {
            registry: Arc::new(super::super::plugin_lifecycle::Owner::default()),
            lease: None,
            network: Default::default(),
            id: "org.example.fixture".into(),
            source: "// @baka-provider 2\nlet n=0;module.exports={manifest:{apiVersion:2,kind:'provider',author:'Fixture',sourceId:'fixture.v1',id:'org.example.fixture',name:'Fixture',version:'1.0.0',capabilities:['media.resolve']},handlers:{media:{resolve:async()=>++n}}}".into(),
            src_url: "".into(),
            variables: "{}".into(),
            storage_root: None,
            snapshot: None,
        }
    }
    fn prepared(rt: &Runtime, mut p: PendingPlugin) -> PendingPlugin {
        let loaded = load_pending(rt, &p, false).unwrap();
        p.snapshot = Some(loaded.metadata["_lazySnapshot"].as_str().unwrap().into());
        p
    }
    #[test]
    fn snapshots_invalidate_for_source_variables_identity_kind_url_and_corruption() {
        let rt = runtime();
        let p = prepared(&rt, source());
        assert!(cached_metadata(&p).is_some());
        for field in 0..7 {
            let mut changed = p.clone();
            match field {
                0 => changed.source.push(' '),
                1 => changed.variables = r#"{"key":"new"}"#.into(),
                2 => changed.id.push('2'),
                3 => changed.id = "test.changed".into(),
                4 => changed.src_url.push('x'),
                5 => changed.snapshot = Some("broken".into()),
                _ => {
                    let mut snapshot: Value =
                        serde_json::from_str(changed.snapshot.as_ref().unwrap()).unwrap();
                    snapshot["metadata"]["platform"] = json!("tampered");
                    changed.snapshot = Some(snapshot.to_string());
                }
            }
            assert!(cached_metadata(&changed).is_none(), "field {field}");
        }
    }
    #[test]
    fn restore_is_deferred_and_concurrent_calls_share_one_runtime() {
        let rt = runtime();
        let p = prepared(&rt, source());
        let loaded = load_pending(&rt, &p, true).unwrap();
        assert_eq!(loaded.host.state()["state"], "pending");
        let hosts = rt.block_on(async {
            let mut tasks = Vec::new();
            for _ in 0..24 {
                let slot = loaded.host.clone();
                let rt = rt.clone();
                tasks.push(tokio::spawn(async move { slot.get(rt).await.unwrap() }));
            }
            let mut hosts = Vec::new();
            for task in tasks {
                hosts.push(task.await.unwrap());
            }
            hosts
        });
        for host in &hosts {
            assert!(Arc::ptr_eq(host, &hosts[0]));
        }
        assert_eq!(loaded.host.state()["state"], "ready");
        assert_eq!(
            rt.block_on(hosts[0].call_entry("media.resolve", &[json!({})]))
                .unwrap(),
            1
        );
        assert_eq!(
            rt.block_on(hosts[1].call_entry("media.resolve", &[json!({})]))
                .unwrap(),
            2
        );
        // A replacement owns a separate generation; old in-flight work stays valid.
        let replacement = load_pending(&rt, &p, true).unwrap();
        assert_eq!(replacement.host.state()["state"], "pending");
        assert_eq!(
            rt.block_on(hosts[0].call_entry("media.resolve", &[json!({})]))
                .unwrap(),
            3
        );
    }
    #[test]
    fn initialization_error_is_shared_until_reload() {
        let rt = runtime();
        let mut p = source();
        p.source = "// @baka-provider 2\nthrow new Error('init failure')".into();
        let good = load_pending(&rt, &source(), false).unwrap();
        let mut metadata = good.metadata.clone();
        metadata.as_object_mut().unwrap().remove("_lazySnapshot");
        p.snapshot = Some(snapshot(&p, &metadata));
        let slot = load_pending(&rt, &p, true).unwrap().host;
        let a = rt.block_on(slot.get(rt.clone())).err().unwrap();
        let b = rt.block_on(slot.get(rt.clone())).err().unwrap();
        assert_eq!(a, b);
        assert!(a.contains("init failure"));
        assert_eq!(slot.state()["state"], "failed");
        let repaired = load_pending(&rt, &source(), false).unwrap();
        assert_eq!(repaired.host.state()["state"], "ready");
    }
    #[test]
    fn provider_snapshot_restore_and_first_canonical_call() {
        let rt = runtime();
        let p = prepared(&rt, source());
        let loaded = load_pending(&rt, &p, true).unwrap();
        assert_eq!(loaded.host.state()["state"], "pending");
        let host = rt.block_on(loaded.host.get(rt.clone())).unwrap();
        assert_eq!(
            rt.block_on(host.call_entry("media.resolve", &[json!({})]))
                .unwrap(),
            1
        );
    }

    #[test]
    fn dropped_generation_keeps_inflight_slot_but_does_not_resurrect_it() {
        let rt = runtime();
        let p = prepared(&rt, source());
        let old = load_pending(&rt, &p, true).unwrap();
        let inflight = old.host.clone();
        drop(old);
        let replacement = load_pending(&rt, &p, true).unwrap();
        let host = rt.block_on(inflight.get(rt.clone())).unwrap();
        assert_eq!(
            rt.block_on(host.call_entry("media.resolve", &[json!({})]))
                .unwrap(),
            1
        );
        assert_eq!(replacement.host.state()["state"], "pending");
        let new_host = rt.block_on(replacement.host.get(rt.clone())).unwrap();
        assert!(!Arc::ptr_eq(&host, &new_host));
        assert_eq!(
            rt.block_on(new_host.call_entry("media.resolve", &[json!({})]))
                .unwrap(),
            1
        );
    }

    #[test]
    fn stale_abi_and_missing_snapshot_fall_back_to_validation() {
        let rt = runtime();
        let missing = source();
        assert!(cached_metadata(&missing).is_none());
        assert_eq!(
            load_pending(&rt, &missing, true).unwrap().host.state()["state"],
            "ready"
        );
        let mut stale = prepared(&rt, source());
        let mut cached: Value = serde_json::from_str(stale.snapshot.as_ref().unwrap()).unwrap();
        cached["digest"] = json!("previous-host-build");
        stale.snapshot = Some(cached.to_string());
        assert!(cached_metadata(&stale).is_none());
        assert_eq!(
            load_pending(&rt, &stale, true).unwrap().host.state()["state"],
            "ready"
        );
    }

    #[test]
    fn v2_snapshot_rejects_inconsistent_manifest_even_with_matching_digest() {
        let mut p = source();
        let rt = runtime();
        let loaded = load_pending(&rt, &p, false).unwrap();
        let mut metadata = loaded.metadata.clone();
        metadata.as_object_mut().unwrap().remove("_lazySnapshot");
        p.snapshot = Some(snapshot(&p, &metadata));
        assert!(cached_metadata(&p).is_some());
        for field in [
            "apiVersion",
            "displayName",
            "version",
            "capabilities",
            "kind",
        ] {
            let mut invalid = metadata.clone();
            invalid[field] = Value::Null;
            p.snapshot = Some(snapshot(&p, &invalid));
            assert!(cached_metadata(&p).is_none(), "{field}");
        }
        let mut invalid = metadata;
        invalid["manifest"]["id"] = json!("other.provider");
        p.snapshot = Some(snapshot(&p, &invalid));
        assert!(cached_metadata(&p).is_none());
    }
}
