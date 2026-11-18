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
        async move { self.call("getAppleMusicKey", &[request]).await }.boxed()
    }
    fn refresh(&self) -> BoxFuture<'_, Result<Value, String>> {
        async move { self.call("getMediaSource", &self.args).await }.boxed()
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
    let source = root.publish(|| {
        let hosts = engine.hosts.lock().unwrap_or_else(|p| p.into_inner());
        Ok(hosts
            .get(platform)
            .ok_or("download platform is not loaded")?
            .task_source())
    })?;
    let request = root.admit_followup()?;
    let result = engine.rt.block_on(request.run(async {
        tokio::time::timeout(budget, execute(engine, source, kind, args, &root))
            .await
            .map_err(|_| "download source resolution timed out".to_owned())?
    }))?;
    root.publish(|| to_c_string(result.to_string()))
}
async fn execute(
    engine: &BakaEngine,
    source: PendingPlugin,
    kind: &str,
    args: &[Value],
    root: &WorkspaceRequestGuard,
) -> Result<Value, String> {
    let scope = Arc::new(Scope(plugin_lifecycle::Owner::for_task(root.clone())));
    let lease = scope.0.capture()?;
    let network = engine.lx_network.for_download(root)?;
    let rt = engine.rt.clone();
    let is_lx = source.requested_kind == "lx";
    let host = tokio::task::spawn_blocking(move || {
        lease.publish(|| Ok(()))?;
        let (host, _) = load_host(
            &rt,
            &source.id,
            &source.requested_kind,
            &source.source,
            &source.src_url,
            &source.variables,
            network,
            &lease,
        )?;
        if let Some(root) = &source.storage_root {
            rt.block_on(host.configure_storage(std::path::Path::new(root)))
                .map_err(|e| e.to_string())?;
        }
        host.stop_background_driver();
        lease.publish(|| Ok(host))
    })
    .await
    .map_err(|_| "download resolver initialization failed")??;
    let result = if kind == "lyric" {
        // Preserve provider enrichment, native decryption and enhanced LRC.
        lyric_request::get_lyric(&host, args).await?
    } else if kind == "video" {
        video_request::resolve_download(&host, args).await?
    } else if is_lx {
        host.resolve_lx_media(args)
            .await
            .map_err(|e| e.to_string())?
    } else {
        host.call_entry("getMediaSource", args)
            .await
            .map_err(|e| e.to_string())?
    };
    root.publish(|| Ok(()))?;
    if kind == "audio" && baka_proxy::apple::is_source(&result) {
        let provider = Arc::new(AppleDownloadProvider {
            host,
            scope,
            root: root.clone(),
            args: args.to_vec(),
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
