//! Source and lyric requests run in disposable, task-bound plugin contexts.
use super::*;
use baka_plugin_host::workspace_transport::WorkspaceRequestGuard;
use futures_util::{FutureExt, future::BoxFuture};
use serde_json::Value;
#[derive(Clone)]
pub(super) struct Snapshot {
    provider_id: String,
    kind: String,
    provider: Arc<RegisteredPlugin>,
    resolver: Option<Arc<RegisteredPlugin>>,
    bindings: Vec<baka_core::plugin_contract::ResolverBinding>,
    revision: String,
    revoked: Arc<std::sync::atomic::AtomicBool>,
}
impl Snapshot {
    pub(super) fn check(&self) -> Result<(), String> {
        // Generic workspace plugin suspension is distinct from descriptor
        // revocation. The retained download root supplies workspace authority;
        // registry reconciliation permanently fences changed descriptors.
        if self.revoked.load(std::sync::atomic::Ordering::Acquire) {
            return Err("download_dependency_changed".into());
        }
        Ok(())
    }
    fn check_audio_quality(&self, quality: &str) -> Result<(), String> {
        let target = self.resolver.as_ref().unwrap_or(&self.provider);
        super::quality_request::ensure_available(
            &Value::Null,
            quality,
            &target.metadata["supportedQualities"],
        )
    }
    fn presentation(&self) -> Value {
        serde_json::json!({"ok":true,"dependencyKey":dependency_key(&self.provider_id),
            "dependencyRevision":self.revision,"providerId":self.provider_id,
            "resolverId":self.resolver.as_ref().map(|r| r.metadata["id"].clone())})
    }
}
fn hash(value: &Value) -> String {
    use sha2::{Digest, Sha256};
    Sha256::digest(value.to_string().as_bytes())
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}
fn dependency_key(provider: &str) -> String {
    format!(
        "dep2_{}",
        hash(&serde_json::json!(["download-source", provider]))
    )
}
fn descriptor(slot: &RegisteredPlugin) -> Value {
    // Immutable package/configuration digest is computed once at installation,
    // not by copying and hashing an entire plugin on every download poll.
    serde_json::json!([
        slot.descriptor_digest,
        slot.account_revision
            .load(std::sync::atomic::Ordering::Acquire)
    ])
}

fn revision(
    provider: &RegisteredPlugin,
    resolver: Option<&RegisteredPlugin>,
    bindings: &[baka_core::plugin_contract::ResolverBinding],
) -> String {
    hash(&serde_json::json!([
        descriptor(provider),
        resolver.map(descriptor),
        bindings
    ]))
}
fn capability(slot: &RegisteredPlugin, name: &str) -> bool {
    slot.metadata["capabilities"]
        .as_array()
        .is_some_and(|caps| caps.iter().any(|v| v == name))
}
fn failure(provider: &str, code: &str, scope: &str, revision: String) -> Value {
    serde_json::json!({"ok":false,"dependencyKey":dependency_key(provider),"dependencyRevision":revision,
        "error":{"code":code,"scope":scope,"stage":"admission"}})
}
fn capture(
    engine: &BakaEngine,
    provider_id: &str,
    kind: &str,
) -> Result<Result<Snapshot, Value>, String> {
    let hosts = engine
        .hosts
        .lock()
        .map_err(|_| "download_registry_poisoned")?;
    let bindings: Vec<_> = engine
        .bindings
        .lock()
        .map_err(|_| "download_bindings_poisoned")?
        .iter()
        .filter(|b| b.provider_id() == provider_id)
        .cloned()
        .collect();
    let Some(provider) = hosts.get(provider_id).cloned() else {
        return Ok(Err(failure(
            provider_id,
            "provider_missing",
            "provider",
            hash(&serde_json::json!([provider_id, bindings])),
        )));
    };
    let resolver = if let Some(binding) = bindings.first() {
        let Some(resolver) = hosts.get(binding.resolver_id()).cloned() else {
            return Ok(Err(failure(
                provider_id,
                "resolver_missing",
                "resolver",
                hash(&serde_json::json!([descriptor(&provider), bindings])),
            )));
        };
        Some(resolver)
    } else {
        None
    };
    let revision = revision(&provider, resolver.as_deref(), &bindings);
    if provider.metadata["kind"] != "provider"
        || resolver
            .as_ref()
            .is_some_and(|r| r.metadata["kind"] != "resolver")
        || bindings.len() > 1
    {
        return Ok(Err(failure(
            provider_id,
            "binding_invalid",
            "binding",
            revision,
        )));
    }
    if let Some(resolver) = &resolver {
        if !capability(&provider, "media.prepare")
            || !resolver.metadata["sources"]
                .as_array()
                .is_some_and(|sources| {
                    sources
                        .iter()
                        .any(|source| source == &provider.metadata["sourceId"])
                })
        {
            return Ok(Err(failure(
                provider_id,
                "binding_invalid",
                "binding",
                revision,
            )));
        }
    }
    let entry = match kind {
        "video" => "media.video",
        "lyric" => "lyrics.get",
        _ => "media.resolve",
    };
    let target = if kind == "lyric" {
        &provider
    } else {
        resolver.as_ref().unwrap_or(&provider)
    };
    if kind != "lyric" && !capability(target, entry) {
        return Ok(Err(failure(
            provider_id,
            "capability_missing",
            "capability",
            revision,
        )));
    }
    let snapshot = Snapshot {
        provider_id: provider_id.into(),
        kind: kind.into(),
        provider,
        resolver,
        bindings,
        revision,
        revoked: Arc::new(std::sync::atomic::AtomicBool::new(false)),
    };
    snapshot.check()?;
    Ok(Ok(snapshot))
}
pub(super) fn dependencies(engine: &BakaEngine, request: &Value) -> Result<Value, String> {
    if request.get("platform").is_some() {
        return Err("download_legacy_provider_alias".into());
    }
    let provider = request["providerId"].as_str().ok_or("invalid_providerId")?;
    let _operation = engine
        .operation
        .lock()
        .map_err(|_| "download_registry_poisoned")?;
    match capture(
        engine,
        provider,
        request["kind"].as_str().unwrap_or("audio"),
    )? {
        Ok(snapshot) => Ok(snapshot.presentation()),
        Err(error) => Ok(error),
    }
}
pub(super) fn admission(engine: &BakaEngine, request: &Value) -> Result<Value, String> {
    if request.get("platform").is_some() {
        return Err("download_legacy_provider_alias".into());
    }
    let lease = request["taskLease"]
        .as_str()
        .ok_or("workspace_download_invalid_lease")?;
    let provider = request["providerId"]
        .as_str()
        .ok_or("workspace_download_invalid_source")?;
    let _operation = engine
        .operation
        .lock()
        .map_err(|_| "download_registry_poisoned")?;
    {
        let owner = engine
            .download_tasks
            .lock()
            .map_err(|_| "workspace_download_owner_poisoned")?;
        owner.guard(lease)?.current_download()?;
        if let Some(snapshot) = owner.snapshot(lease) {
            if snapshot.provider_id != provider {
                return Err("workspace_download_source_owner_mismatch".into());
            }
            snapshot.check()?;
            let current = capture(engine, &snapshot.provider_id, &snapshot.kind)?;
            if !current.is_ok_and(|current| current.revision == snapshot.revision) {
                snapshot
                    .revoked
                    .store(true, std::sync::atomic::Ordering::Release);
                return Err("download_dependency_changed".into());
            }
            return Ok(snapshot.presentation());
        }
    }
    let snapshot = match capture(
        engine,
        provider,
        request["kind"].as_str().unwrap_or("audio"),
    )? {
        Ok(snapshot) => Arc::new(snapshot),
        Err(error) => return Ok(error),
    };
    let result = snapshot.presentation();
    engine
        .download_tasks
        .lock()
        .map_err(|_| "workspace_download_owner_poisoned")?
        .freeze(lease, snapshot)?;
    Ok(result)
}
pub(super) fn check_dependencies(engine: &BakaEngine, lease: &str) -> Result<bool, String> {
    let _operation = engine
        .operation
        .lock()
        .map_err(|_| "download_registry_poisoned")?;
    let snapshot = {
        let owner = engine
            .download_tasks
            .lock()
            .map_err(|_| "workspace_download_owner_poisoned")?;
        if owner.guard(lease).is_err() {
            return Ok(false);
        }
        owner.snapshot(lease)
    };
    let Some(snapshot) = snapshot else {
        return Ok(true);
    };
    let current = capture(engine, &snapshot.provider_id, &snapshot.kind)?;
    let valid = current.is_ok_and(|current| current.revision == snapshot.revision);
    if !valid {
        snapshot
            .revoked
            .store(true, std::sync::atomic::Ordering::Release);
    }
    Ok(valid)
}
/// Call after publishing hosts/bindings while the engine operation lock is held.
/// Generic workspace policy rehosting must not call this as a revocation event;
/// descriptor equality nevertheless permits identical policy-only replacements.
pub(super) fn registry_changed(engine: &BakaEngine) -> Result<(), String> {
    let snapshots = engine
        .download_tasks
        .lock()
        .map_err(|_| "workspace_download_owner_poisoned")?
        .snapshots();
    for snapshot in snapshots {
        let current = capture(engine, &snapshot.provider_id, &snapshot.kind)?;
        if !current.is_ok_and(|current| current.revision == snapshot.revision) {
            snapshot
                .revoked
                .store(true, std::sync::atomic::Ordering::Release);
        }
    }
    Ok(())
}
struct Scope(Arc<plugin_lifecycle::Owner>);
impl Drop for Scope {
    fn drop(&mut self) {
        self.0.stop();
    }
}
struct AppleDownloadProvider {
    host: Arc<PluginHost>,
    scope: Arc<Scope>,
    root: WorkspaceRequestGuard,
    args: Vec<Value>,
    snapshot: Arc<Snapshot>,
}
impl AppleDownloadProvider {
    async fn call(&self, entry: &str, args: &[Value]) -> Result<Value, String> {
        self.snapshot.check()?;
        self.scope.0.capture()?.publish(|| Ok(()))?;
        self.root
            .admit_followup()?
            .run(async {
                let result = tokio::time::timeout(
                    std::time::Duration::from_secs(15),
                    self.host.call_entry(entry, args),
                )
                .await
                .map_err(|_| "apple_download_callback_timeout")?
                .map_err(|_| "apple_download_callback_failed".to_owned())?;
                self.snapshot.check()?;
                self.scope.0.capture()?.publish(|| Ok(result))
            })
            .await
    }
}
impl baka_proxy::apple::KeyProvider for AppleDownloadProvider {
    fn key(&self, request: Value) -> BoxFuture<'_, Result<Value, String>> {
        async move {
            self.call("media.license", &[serde_json::json!({"payload": request})])
                .await
        }
        .boxed()
    }
    fn refresh(&self) -> BoxFuture<'_, Result<Value, String>> {
        async move { self.call("media.resolve", &self.args).await }.boxed()
    }
    fn check(&self) -> Result<(), String> {
        self.snapshot.check()?;
        self.root.publish(|| Ok(()))?;
        self.scope.0.capture()?.publish(|| Ok(()))
    }
}
pub(super) fn command(engine: &BakaEngine, request: &Value) -> Result<*mut c_char, String> {
    command_with_budget(engine, request, std::time::Duration::from_secs(30))
}
pub(super) fn command_with_budget(
    engine: &BakaEngine,
    request: &Value,
    budget: std::time::Duration,
) -> Result<*mut c_char, String> {
    let lease = request["taskLease"]
        .as_str()
        .ok_or("workspace_download_invalid_lease")?;
    let root = engine
        .download_tasks
        .lock()
        .map_err(|_| "workspace_download_owner_poisoned")?
        .guard(lease)?;
    root.current_download()?;
    let provider_id = request["providerId"]
        .as_str()
        .ok_or("workspace_download_invalid_source")?;
    let kind = request["kind"]
        .as_str()
        .ok_or("workspace_download_invalid_source")?;
    let args = request["args"]
        .as_array()
        .ok_or("workspace_download_invalid_source")?;
    let valid = match kind {
        "lyric" => args.len() == 1 && args[0].is_object(),
        "audio" | "video" => {
            (2..=3).contains(&args.len())
                && args[0].is_object()
                && args[1].is_string()
                && (kind != "video" || args.len() == 2)
        }
        _ => false,
    };
    if !valid {
        return Err("workspace_download_invalid_source".into());
    }
    if request.get("platform").is_some() {
        return Err("download_legacy_provider_alias".into());
    }
    let mut args = args.clone();
    args[0] = baka_core::entity_snapshot::canonicalize(&args[0])?;
    if args[0]["providerId"] != provider_id {
        return Err("download_provider_identity_mismatch".into());
    }
    let preflight = admission(
        engine,
        &serde_json::json!({"taskLease":lease,"providerId":provider_id,"kind":kind}),
    )?;
    if preflight["ok"] != true {
        return Err(preflight["error"]["code"]
            .as_str()
            .unwrap_or("download_admission_failed")
            .to_owned());
    }
    if !check_dependencies(engine, lease)? {
        return Err("download_dependency_changed".into());
    }
    let snapshot = engine
        .download_tasks
        .lock()
        .map_err(|_| "workspace_download_owner_poisoned")?
        .snapshot(lease)
        .ok_or("download_snapshot_missing")?;
    snapshot.check()?;
    if kind == "audio" {
        snapshot.check_audio_quality(args[1].as_str().unwrap())?;
    }
    let source = snapshot.provider.task_source();
    let resolver = snapshot.resolver.as_ref().map(|r| r.task_source());
    let bindings = snapshot.bindings.clone();
    let request = root.admit_followup()?;
    let result = engine.rt.block_on(request.run(async {
        tokio::time::timeout(
            budget,
            execute(
                engine,
                source,
                resolver,
                bindings,
                kind,
                &args,
                &root,
                snapshot.clone(),
            ),
        )
        .await
        .map_err(|_| "download source resolution timed out".to_owned())?
    }))?;
    snapshot.check()?;
    if !check_dependencies(engine, lease)? {
        return Err("download_dependency_changed".into());
    }
    root.publish(|| to_c_string(result.to_string()))
}
async fn execute(
    engine: &BakaEngine,
    source: PendingPlugin,
    resolver: Option<PendingPlugin>,
    bindings: Vec<baka_core::plugin_contract::ResolverBinding>,
    kind: &str,
    args: &[Value],
    root: &WorkspaceRequestGuard,
    snapshot: Arc<Snapshot>,
) -> Result<Value, String> {
    snapshot.check()?;
    let scope = Arc::new(Scope(plugin_lifecycle::Owner::for_task(root.clone())));
    let provider_id = source.id.clone();
    let rt = engine.rt.clone();
    let network = engine.plugin_network.for_download(root)?;
    let owner = scope.0.clone();
    let slots = tokio::task::spawn_blocking(move || {
        let mut slots = HashMap::new();
        for mut source in std::iter::once(source).chain(resolver) {
            let lease = owner.capture()?;
            source.registry = owner.clone();
            source.lease = Some(lease.clone());
            source.network = network.clone();
            let loaded = load_pending(&rt, &source, false)?;
            slots.insert(loaded.id, loaded.host);
        }
        Ok::<_, String>(slots)
    })
    .await
    .map_err(|_| "download resolver initialization failed")??;
    let slot = slots
        .get(&provider_id)
        .ok_or("download provider is unavailable")?
        .clone();
    let host = slot.get(engine.rt.clone()).await?;
    let (mut result, media_slot, media_args) = if kind == "lyric" {
        (
            lyric_request::get_lyric(&host, args).await?,
            slot.clone(),
            Value::Null,
        )
    } else {
        let capability = if kind == "video" {
            "media.video"
        } else {
            "media.resolve"
        };
        super::plugin_media::resolve(
            engine,
            &slots,
            &bindings,
            &provider_id,
            capability,
            &serde_json::json!({"entity":args[0],"quality":args[1]}),
            std::time::Duration::from_secs(30),
        )
        .await?
    };
    if kind == "video" {
        let requested = args[1].as_str().unwrap_or("1080p");
        result = video_request::normalize(result, requested, &[])?;
        let separate = reqwest::Url::parse(result["url"].as_str().unwrap_or(""))
            .ok()
            .is_some_and(|u| u.path().to_ascii_lowercase().ends_with(".m4s"));
        if separate && !result["audioSource"].is_object() {
            let (audio, _, _) = super::plugin_media::resolve(
                engine,
                &slots,
                &bindings,
                &provider_id,
                "media.resolve",
                &serde_json::json!({"entity":args[0],"quality":"320k"}),
                std::time::Duration::from_secs(15),
            )
            .await?;
            result["audioSource"] = video_request::normalize(audio, "320k", &[])?;
        }
    }
    let host = media_slot.get(engine.rt.clone()).await?;
    snapshot.check()?;
    root.publish(|| Ok(()))?;
    if kind == "audio" && baka_proxy::apple::is_source(&result) {
        let provider = Arc::new(AppleDownloadProvider {
            host,
            scope,
            root: root.clone(),
            args: vec![media_args],
            snapshot: snapshot.clone(),
        });
        let proxy = engine
            .media_proxy
            .get_or_try_init(baka_proxy::MediaProxy::start)
            .await?;
        let result = proxy.resolve_apple_download(result, provider, root).await?;
        proxy.bind_playback_policy(&result, root)?;
        return Ok(result);
    }
    let result = if kind == "audio" && baka_proxy::MediaProxy::needs_proxy(&result) {
        let proxy = engine
            .media_proxy
            .get_or_try_init(baka_proxy::MediaProxy::start)
            .await?;
        proxy.resolve_download(result, root).await?
    } else {
        result
    };
    snapshot.check()?;
    root.publish(|| Ok(result))
}

#[cfg(test)]
mod snapshot_tests {
    use super::*;
    use serde_json::json;
    struct Fixture(*mut BakaEngine);
    impl Drop for Fixture {
        fn drop(&mut self) {
            unsafe { baka_engine_free(self.0) };
        }
    }
    impl Fixture {
        fn new() -> (Self, String) {
            let empty = CString::new("{}").unwrap();
            let fixture = Self(unsafe { baka_engine_new(empty.as_ptr()) });
            assert!(!fixture.0.is_null());
            let engine = unsafe { &*fixture.0 };
            let gate = &engine.plugin_network.workspace;
            gate.command(json!({"version":1,"command":{"op":"restore","preferences":null}}))
                .unwrap();
            for transition in [
                json!({"type":"unlock","confirmed":true}),
                json!({"type":"switch","mode":"online"}),
            ] {
                let revision = gate
                    .command(json!({"version":1,"command":{"op":"snapshot"}}))
                    .unwrap()["revision"]
                    .clone();
                gate.command(json!({"version":1,"command":{"op":"commit","revision":revision,"transition":transition}})).unwrap();
            }
            let permit = gate
                .command(json!({"version":1,"command":{"op":"permit","capability":"download"}}))
                .unwrap();
            let lease = engine.download_tasks.lock().unwrap().command(gate,json!({"version":1,"command":{"op":"start","taskId":"snapshot-test","generation":"1","permit":permit}})).unwrap()["lease"].as_str().unwrap().to_owned();
            (fixture, lease)
        }
        fn install(&self, id: &str, kind: &str) -> Arc<RegisteredPlugin> {
            self.install_qualities(id, kind, &[])
        }
        fn install_qualities(
            &self,
            id: &str,
            kind: &str,
            qualities: &[&str],
        ) -> Arc<RegisteredPlugin> {
            let engine = unsafe { &*self.0 };
            let registry = Arc::new(plugin_lifecycle::Owner::default());
            let lease = registry.capture().unwrap();
            let source = PendingPlugin {
                registry,
                lease: Some(lease.clone()),
                network: engine.plugin_network.clone(),
                id: id.into(),
                source: format!("private-implementation-{id}"),
                src_url: String::new(),
                variables: "{\"secret\":\"private-token\"}".into(),
                storage_root: None,
                snapshot: None,
            };
            let metadata = json!({"id":id,"kind":kind,"sourceId":"qq.v1","sources":["qq.v1"],"capabilities":["media.prepare","media.resolve","media.video"],"supportedQualities":qualities});
            let slot = RegisteredPlugin::deferred(source, metadata, lease);
            engine.hosts.lock().unwrap().insert(id.into(), slot.clone());
            slot
        }
    }
    #[test]
    fn audio_quality_admission_uses_frozen_resolver_catalog_only() {
        let (fixture, lease) = Fixture::new();
        let engine = unsafe { &*fixture.0 };
        fixture.install_qualities("cc.baka.qq", "provider", &["128k"]);
        fixture.install_qualities("test.first", "resolver", &["128k", "320k"]);
        *engine.bindings.lock().unwrap() = vec![
            baka_core::plugin_contract::ResolverBinding::new(
                "cc.baka.qq".into(),
                "test.first".into(),
            )
            .unwrap(),
        ];
        let snapshot = capture(engine, "cc.baka.qq", "audio").unwrap().unwrap();
        assert!(snapshot.check_audio_quality("320k").is_ok());
        assert_eq!(
            snapshot.check_audio_quality("hires").unwrap_err(),
            "plugin_failure:quality_unavailable"
        );
        // Invalid fixture source bytes must never execute for a quality that
        // the retained resolver explicitly does not support.
        assert_eq!(
            command(
                engine,
                &json!({"taskLease":lease,"providerId":"cc.baka.qq","kind":"audio",
            "args":[{"providerId":"cc.baka.qq","kind":"music","id":1},"hires"]})
            )
            .unwrap_err(),
            "plugin_failure:quality_unavailable"
        );
    }

    #[test]
    fn apple_download_license_uses_v2_payload_and_preserves_refresh_request() {
        use baka_core::workspace::NetworkCapability;
        use baka_proxy::apple::KeyProvider;

        let source = r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.apple',sourceId:'am.v1',name:'Apple',author:'Tests',version:'1.0.0',capabilities:['media.resolve','media.license']},handlers:{media:{resolve:async request=>request,license:async({payload})=>{if(!payload)throw Error('missing payload');return payload;}}}};"#;
        let sources = CString::new(json!({"test.apple":source}).to_string()).unwrap();
        let fixture = Fixture(unsafe { baka_engine_new(sources.as_ptr()) });
        assert!(!fixture.0.is_null(), "{}", take_last_error());
        let engine = unsafe { &*fixture.0 };
        let root = engine
            .plugin_network
            .workspace
            .admit_platform(NetworkCapability::Download, None)
            .unwrap()
            .guard();
        let scope = Arc::new(Scope(plugin_lifecycle::Owner::for_task(root.clone())));
        let snapshot = Arc::new(capture(engine, "test.apple", "audio").unwrap().unwrap());
        let slot = snapshot.provider.deferred_for(scope.0.capture().unwrap());
        let args = json!({"entity":{"id":"123"},"quality":"flac"});
        engine.rt.block_on(async {
            let host = slot.get(engine.rt.clone()).await.unwrap();
            let provider = AppleDownloadProvider {
                host,
                scope,
                root,
                args: vec![args.clone()],
                snapshot: snapshot.clone(),
            };
            let request = json!({"adamId":"123","uri":"skd://itunes.apple.com/a","keyEndpoint":"/music/key","payload":{"nested":true}});
            assert_eq!(provider.key(request.clone()).await.unwrap(), request);
            assert_eq!(provider.refresh().await.unwrap(), args);
            snapshot
                .revoked
                .store(true, std::sync::atomic::Ordering::Release);
            assert!(provider.key(json!({"adamId":"123"})).await.is_err());
        });
    }
    #[test]
    fn frozen_binding_rejects_later_registry_selection_and_old_requests() {
        let (fixture, lease) = Fixture::new();
        let engine = unsafe { &*fixture.0 };
        fixture.install("cc.baka.qq", "provider");
        let first = fixture.install("test.first", "resolver");
        fixture.install("test.second", "resolver");
        let bind = |id: &str| {
            baka_core::plugin_contract::ResolverBinding::new("cc.baka.qq".into(), id.into())
                .unwrap()
        };
        *engine.bindings.lock().unwrap() = vec![bind("test.first")];
        let request = json!({"taskLease":lease,"providerId":"cc.baka.qq"});
        let accepted = admission(engine, &request).unwrap();
        assert_eq!(accepted["ok"], true);
        assert_eq!(accepted["resolverId"], "test.first");
        assert!(!accepted.to_string().contains("private-token"));
        assert!(check_dependencies(engine, &lease).unwrap());
        // Suspending the generic plugin host is not descriptor revocation. An
        // explicitly retained download root may load its disposable task host.
        first.task_source().registry.stop();
        assert!(check_dependencies(engine, &lease).unwrap());
        assert!(engine.download_tasks.lock().unwrap().guard(&lease).is_ok());
        *engine.bindings.lock().unwrap() = vec![bind("test.second")];
        assert!(!check_dependencies(engine, &lease).unwrap());
        let frozen = engine
            .download_tasks
            .lock()
            .unwrap()
            .snapshot(&lease)
            .unwrap();
        assert!(Arc::ptr_eq(frozen.resolver.as_ref().unwrap(), &first));
        assert_eq!(command(engine,&json!({"taskLease":lease,"providerId":"cc.baka.qq","kind":"audio","args":[{"providerId":"cc.baka.qq","kind":"music","id":1},"128k"]})).unwrap_err(),"download_dependency_changed");
        // Repeated admission must not silently replace the frozen first binding.
        assert_eq!(
            admission(engine, &request).unwrap_err(),
            "download_dependency_changed"
        );
        first.task_source().registry.stop();
        assert!(engine.download_tasks.lock().unwrap().guard(&lease).is_err());
    }
    #[test]
    fn admission_returns_stable_dependency_failures_before_execution() {
        let (fixture, lease) = Fixture::new();
        let engine = unsafe { &*fixture.0 };
        let request = json!({"taskLease":lease,"providerId":"cc.baka.qq"});
        let missing = admission(engine, &request).unwrap();
        assert_eq!(
            missing["error"],
            json!({"code":"provider_missing","scope":"provider","stage":"admission"})
        );
        fixture.install("cc.baka.qq", "provider");
        *engine.bindings.lock().unwrap() = vec![
            baka_core::plugin_contract::ResolverBinding::new(
                "cc.baka.qq".into(),
                "test.missing".into(),
            )
            .unwrap(),
        ];
        assert_eq!(
            admission(engine, &request).unwrap()["error"]["code"],
            "resolver_missing"
        );
        fixture.install("test.missing", "provider");
        assert_eq!(
            admission(engine, &request).unwrap()["error"]["code"],
            "binding_invalid"
        );
        assert!(
            engine
                .download_tasks
                .lock()
                .unwrap()
                .snapshot(&lease)
                .is_none()
        );
    }
}
