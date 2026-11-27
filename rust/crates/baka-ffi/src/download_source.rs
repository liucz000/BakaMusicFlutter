//! Source and lyric requests run in disposable, task-bound plugin contexts.
use super::*;
use baka_plugin_host::workspace_transport::WorkspaceRequestGuard;
use futures_util::{FutureExt, future::BoxFuture};
use serde_json::Value;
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
}
impl AppleDownloadProvider {
    async fn call(&self, entry: &str, args: &[Value]) -> Result<Value, String> {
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
                self.scope.0.capture()?.publish(|| Ok(result))
            })
            .await
    }
}
impl baka_proxy::apple::KeyProvider for AppleDownloadProvider {
    fn key(&self, request: Value) -> BoxFuture<'_, Result<Value, String>> {
        async move { self.call("media.license", &[request]).await }.boxed()
    }
    fn refresh(&self) -> BoxFuture<'_, Result<Value, String>> {
        async move { self.call("media.resolve", &self.args).await }.boxed()
    }
    fn check(&self) -> Result<(), String> {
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
    let platform = request["platform"]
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
    let (source, resolver, bindings) = root.publish(|| {
        let hosts = engine.hosts.lock().unwrap_or_else(|p| p.into_inner());
        let source = hosts
            .get(platform)
            .ok_or("download provider is not loaded")?
            .task_source();
        let bindings = engine
            .bindings
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .clone();
        let resolver = bindings
            .iter()
            .find(|b| b.provider_id() == platform)
            .map(|b| {
                hosts
                    .get(b.resolver_id())
                    .ok_or("download bound resolver is not loaded")
                    .map(|s| s.task_source())
            })
            .transpose()?;
        Ok((source, resolver, bindings))
    })?;
    let request = root.admit_followup()?;
    let result = engine.rt.block_on(request.run(async {
        tokio::time::timeout(
            budget,
            execute(engine, source, resolver, bindings, kind, args, &root),
        )
        .await
        .map_err(|_| "download source resolution timed out".to_owned())?
    }))?;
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
) -> Result<Value, String> {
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
    root.publish(|| Ok(()))?;
    if kind == "audio" && baka_proxy::apple::is_source(&result) {
        let provider = Arc::new(AppleDownloadProvider {
            host,
            scope,
            root: root.clone(),
            args: vec![media_args],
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
    root.publish(|| Ok(result))
}
