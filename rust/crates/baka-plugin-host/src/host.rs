//! One isolated QuickJS runtime + context per plugin.

use std::sync::{Arc, Mutex};
use std::{
    collections::HashMap,
    future::{Future, poll_fn},
    sync::{
        Weak,
        atomic::{AtomicU64, Ordering},
    },
    task::{Context, Poll, Wake, Waker},
};

use baka_core::{BakaError, Result};
use rquickjs::{
    AsyncContext, AsyncRuntime, CatchResultExt, Coerced, Ctx, Function, Object, Value,
    function::Rest,
};

use crate::lifecycle::Lifecycle;
use crate::shim::{self, js::CJS_GLOBALS_JS};

/// Plugins can allocate a lot while parsing a big search response, but a
/// runaway script must not take the app down with it.
const MEMORY_LIMIT: usize = 128 * 1024 * 1024;

/// QuickJS defaults to 256 KiB. Several harvested scripts use recursive
/// descent parsers, so give them room before blaming the host for a stack
/// overflow that is really a plugin bug.
const STACK_SIZE: usize = 2 * 1024 * 1024;

/// Upper bound on captured `console` lines. Plugins log per search result, so
/// an unbounded buffer would grow for as long as the app runs.
const LOG_CAPACITY: usize = 2000;

/// Identity of a loaded plugin. Carried into every error so a failure names the
/// plugin that caused it instead of just "javascript error".
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct ScriptId(String);

impl ScriptId {
    pub fn new(id: impl Into<String>) -> Self {
        Self(id.into())
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl std::fmt::Display for ScriptId {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

impl From<&str> for ScriptId {
    fn from(value: &str) -> Self {
        Self::new(value)
    }
}

impl From<String> for ScriptId {
    fn from(value: String) -> Self {
        Self::new(value)
    }
}

type LogSink = Arc<Mutex<Vec<String>>>;

type CallWakers = Arc<Mutex<HashMap<u64, Waker>>>;
struct RuntimeWake(Weak<Mutex<HashMap<u64, Waker>>>, AtomicU64);
impl Wake for RuntimeWake {
    fn wake(self: Arc<Self>) {
        self.wake_by_ref();
    }
    fn wake_by_ref(self: &Arc<Self>) {
        self.1.fetch_add(1, Ordering::Relaxed);
        if let Some(calls) = self.0.upgrade() {
            let wakers: Vec<_> = calls
                .lock()
                .unwrap_or_else(|p| p.into_inner())
                .values()
                .cloned()
                .collect();
            for waker in wakers {
                waker.wake();
            }
        }
    }
}
struct CallRegistration {
    calls: CallWakers,
    id: u64,
}
impl Drop for CallRegistration {
    fn drop(&mut self) {
        let wakers: Vec<_> = {
            let mut calls = self.calls.lock().unwrap_or_else(|p| p.into_inner());
            calls.remove(&self.id);
            calls.values().cloned().collect()
        };
        for waker in wakers {
            waker.wake();
        }
    }
}

/// A single plugin's JavaScript world.
///
/// Each `PluginHost` owns its own [`AsyncRuntime`] and [`AsyncContext`], so two
/// plugins cannot see or clobber each other's globals. That is the whole point
/// of this design: see the crate docs for the four MusicFree bugs it removes.
pub struct PluginHost {
    v2: crate::v2::V2State,
    call_scopes: crate::call_scope::CallScopes,
    lifecycle: Arc<Lifecycle>,
    lx_network: crate::lx_network::LxNetwork,
    background_abort: Mutex<Option<futures_util::future::AbortHandle>>,
    lx_update: Arc<Mutex<Option<serde_json::Value>>>,
    call_wakers: CallWakers,
    call_sequence: AtomicU64,
    id: ScriptId,
    runtime: AsyncRuntime,
    context: AsyncContext,
    logs: LogSink,
    deadline: Arc<Mutex<std::time::Instant>>,
}

impl PluginHost {
    /// Build an isolated context with `console` installed and nothing else.
    ///
    /// No network, no timers, no `require`. Those arrive as shims, each one
    /// together with the script that proves it is needed.
    pub async fn new(id: impl Into<ScriptId>) -> Result<Self> {
        Self::new_with_network(id, crate::lx_network::LxNetwork::default()).await
    }

    pub async fn new_with_network(
        id: impl Into<ScriptId>,
        network: crate::lx_network::LxNetwork,
    ) -> Result<Self> {
        Self::new_profile(id.into(), network, false).await
    }

    /// Native SDK profile for explicitly marked V2 sources. Manifest validation
    /// remains authoritative; a marked source never falls back to legacy shims.
    pub async fn new_v2_with_network(
        id: impl Into<ScriptId>,
        network: crate::lx_network::LxNetwork,
    ) -> Result<Self> {
        Self::new_profile(id.into(), network, true).await
    }

    async fn new_profile(
        id: ScriptId,
        network: crate::lx_network::LxNetwork,
        lean: bool,
    ) -> Result<Self> {
        let runtime = AsyncRuntime::new().map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;
        runtime.set_memory_limit(MEMORY_LIMIT).await;
        runtime.set_max_stack_size(STACK_SIZE).await;

        let deadline = Arc::new(Mutex::new(
            std::time::Instant::now() + std::time::Duration::from_secs(30),
        ));
        let lifecycle = Arc::new(Lifecycle::default());
        let interrupt_lifecycle = lifecycle.clone();
        let interrupt_deadline = deadline.clone();
        runtime
            .set_interrupt_handler(Some(Box::new(move || {
                interrupt_lifecycle.is_stopped()
                    || std::time::Instant::now()
                        > *interrupt_deadline.lock().unwrap_or_else(|p| p.into_inner())
            })))
            .await;

        let context = AsyncContext::full(&runtime)
            .await
            .map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;

        let logs: LogSink = Arc::new(Mutex::new(Vec::new()));
        let lx_update = Arc::new(Mutex::new(None));
        let call_scopes = crate::call_scope::CallScopes::default();

        let install = {
            let network = network.clone();
            let id = id.clone();
            let logs = logs.clone();
            let lx_update = lx_update.clone();
            let scopes = call_scopes.clone();
            context
                .with(move |ctx| {
                    install_console(&ctx, &id, logs)?;
                    if lean {
                        shim::install_v2_scoped(&ctx, network.clone(), scopes)?;
                    } else {
                        shim::install_scoped(&ctx, network.clone(), scopes)?;
                    }
                    ctx.eval::<(), _>(include_str!("v2.js"))
                        .catch(&ctx)
                        .map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;
                    let baka: Object = ctx
                        .globals()
                        .get("__baka")
                        .map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;
                    baka.set(
                        "lx_update_alert",
                        Function::new(ctx.clone(), move |text: String| {
                            if let Ok(value) = serde_json::from_str(&text) {
                                *lx_update.lock().unwrap_or_else(|p| p.into_inner()) = Some(value);
                            }
                        })
                        .map_err(|e| BakaError::js(id.as_str(), e.to_string()))?,
                    )
                    .map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;
                    Ok::<_, BakaError>(())
                })
                .await
        };
        install?;

        Ok(Self {
            v2: Default::default(),
            call_scopes,
            lifecycle,
            lx_network: network,
            background_abort: Mutex::new(None),
            lx_update,
            call_wakers: Arc::new(Mutex::new(HashMap::new())),
            call_sequence: AtomicU64::new(0),
            id,
            runtime,
            context,
            logs,
            deadline,
        })
    }

    /// Terminal for this context, including callers retaining an Arc. A future
    /// online activation must create a fresh host; it cannot resume this one.
    pub fn shutdown(&self) {
        self.lifecycle.stop();
        self.call_scopes.stop();
        self.stop_background_driver();
    }

    /// Disposable foreground resolvers do not retain an LX background executor.
    pub fn stop_background_driver(&self) {
        if let Some(abort) = self
            .background_abort
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .take()
        {
            abort.abort();
        }
    }

    /// Install durable plugin storage under the application support directory.
    pub async fn configure_storage(&self, root: &std::path::Path) -> Result<()> {
        if !root.is_absolute() {
            return Err(BakaError::js(
                self.id.as_str(),
                "storage root must be absolute",
            ));
        }
        let root = root.to_owned();
        let id = self.id.as_str().to_owned();
        self.context
            .with(move |ctx| {
                shim::storage::install(&ctx, root, &id)
                    .map_err(|e| BakaError::js(&id, e.to_string()))
            })
            .await
    }

    async fn run<T>(&self, work: impl Future<Output = Result<T>>) -> Result<T> {
        self.lifecycle
            .run(work)
            .await
            .map_err(|_| BakaError::js(self.id.as_str(), "plugin_host_stopped"))?
    }

    fn reset_deadline(&self) {
        *self.deadline.lock().unwrap_or_else(|p| p.into_inner()) =
            std::time::Instant::now() + std::time::Duration::from_secs(30);
    }

    /// The owner spawns this once on its long-lived executor after successful
    /// LX initialization. The driver owns only a weak QuickJS runtime reference;
    /// dropping/replacing the host aborts it, including idle interval workloads.
    pub fn background_driver(&self) -> impl Future<Output = ()> + Send + 'static {
        let (abort, cancellation) = futures_util::future::AbortHandle::new_pair();
        {
            let mut background = self
                .background_abort
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            if let Some(previous) = background.replace(abort) {
                previous.abort();
            }
            if self.lifecycle.is_stopped()
                && let Some(abort) = background.as_ref()
            {
                abort.abort();
            }
        }
        let driver = self.runtime.drive();
        let calls = self.call_wakers.clone();
        let registration = CallRegistration {
            calls: calls.clone(),
            id: self.call_sequence.fetch_add(1, Ordering::Relaxed),
        };
        let deadline = self.deadline.clone();
        async move {
            let work = async move {
                let mut driver = std::pin::pin!(driver);
                let wake = Waker::from(Arc::new(RuntimeWake(
                    Arc::downgrade(&calls),
                    AtomicU64::new(0),
                )));
                poll_fn(|cx| {
                    let idle = {
                        let mut calls = calls.lock().unwrap_or_else(|p| p.into_inner());
                        calls.insert(registration.id, cx.waker().clone());
                        calls.len() == 1
                    };
                    // Do not extend the deadline of an active foreground call.
                    // Refresh an idle host's budget only at an executor wake,
                    // never from inside its JS jobs (which may spin forever).
                    if idle {
                        *deadline.lock().unwrap_or_else(|p| p.into_inner()) =
                            std::time::Instant::now() + std::time::Duration::from_secs(5);
                    }
                    driver.as_mut().poll(&mut Context::from_waker(&wake))
                })
                .await;
                drop(registration);
            };
            let _ = futures_util::future::Abortable::new(work, cancellation).await;
        }
    }

    pub fn id(&self) -> &ScriptId {
        &self.id
    }

    /// Read without running JS or initializing an otherwise dormant plugin.
    pub fn take_lx_update(&self) -> Option<serde_json::Value> {
        self.lx_update
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .take()
    }

    pub async fn resolve_lx_media(&self, args: &[serde_json::Value]) -> Result<serde_json::Value> {
        self.run(self.resolve_lx_media_inner(args, None)).await
    }

    /// Bound the plugin's URL work separately from the optional CDN probe.
    /// The probe owns its transport deadline; a fast URL must not be discarded
    /// just because its CDN needs longer than the plugin budget to send headers.
    pub async fn resolve_lx_media_with_source_budget(
        &self,
        args: &[serde_json::Value],
        budget: std::time::Duration,
    ) -> Result<serde_json::Value> {
        self.run(self.resolve_lx_media_inner(args, Some(budget)))
            .await
    }

    async fn resolve_lx_media_inner(
        &self,
        args: &[serde_json::Value],
        source_budget: Option<std::time::Duration>,
    ) -> Result<serde_json::Value> {
        for attempt in 0..2 {
            let source = if let Some(budget) = source_budget {
                let call = std::pin::pin!(self.call_entry("getMediaSource", args));
                let deadline = std::pin::pin!(futures_timer::Delay::new(budget));
                match futures_util::future::select(call, deadline).await {
                    futures_util::future::Either::Left((result, _)) => result?,
                    futures_util::future::Either::Right(_) => {
                        return Err(BakaError::js(self.id.as_str(), "getMediaSource timed out"));
                    }
                }
            } else {
                self.call_entry("getMediaSource", args).await?
            };
            if !self.lx_network.probes_enabled() {
                return Ok(source);
            }
            match self.lx_network.probe_source(&source).await {
                Ok(()) => return Ok(source),
                Err((_, true)) if attempt == 0 => continue,
                Err((message, _)) => return Err(BakaError::js(self.id.as_str(), message)),
            }
        }
        unreachable!()
    }

    /// Snapshot of everything the plugin has logged so far.
    pub fn logs(&self) -> Vec<String> {
        self.logs.lock().map(|l| l.clone()).unwrap_or_default()
    }

    /// Snapshot, then clear. Useful between calls in a test.
    pub fn take_logs(&self) -> Vec<String> {
        self.logs
            .lock()
            .map(|mut l| std::mem::take(&mut *l))
            .unwrap_or_default()
    }

    /// Evaluate a script for its side effects, then drain the job queue.
    ///
    /// This is how a plugin gets loaded: LX scripts assign their entry points
    /// onto `globalThis` at top level.
    pub async fn eval(&self, source: &str) -> Result<()> {
        self.run(self.eval_inner(source)).await
    }

    async fn eval_inner(&self, source: &str) -> Result<()> {
        self.reset_deadline();
        let id = self.id.clone();
        self.context
            .with(move |ctx| {
                ctx.eval::<Value, _>(source)
                    .catch(&ctx)
                    .map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;
                Ok::<_, BakaError>(())
            })
            .await?;
        self.runtime.idle().await;
        Ok(())
    }

    /// Load a CommonJS-style plugin script.
    ///
    /// Sets up `module` / `exports` for this context (one script per context,
    /// so there is no reset problem), evaluates the source, and drains the
    /// job queue so any top-level async work settles before the first entry
    /// call.
    pub async fn load_script(&self, source: &str) -> Result<()> {
        self.run(self.load_script_inner(source)).await
    }

    async fn load_script_inner(&self, source: &str) -> Result<()> {
        self.reset_deadline();
        let id = self.id.clone();
        let source = source.to_string();
        self.context
            .with(move |ctx| {
                ctx.eval::<Value, _>(CJS_GLOBALS_JS)
                    .catch(&ctx)
                    .map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;
                ctx.eval::<Value, _>(source.as_str())
                    .catch(&ctx)
                    .map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;
                Ok::<_, BakaError>(())
            })
            .await?;
        self.runtime.idle().await;
        Ok(())
    }

    /// MusicFree execution/exports ordering from the desktop plugin host.
    /// Keep this separate from raw evaluation used by LX and shim fixtures.
    pub async fn load_musicfree_script(&self, source: &str) -> Result<()> {
        let wrapped = format!(
            r#"(() => {{
                const pluginModule = module;
                pluginModule.loaded = false;
                const pluginProcess = globalThis.process || {{}};
                let initialized;
                pluginProcess.ensurePluginInitialized = new Promise(resolve => {{ initialized = resolve; }});
                let instance = (function(require, __musicfree_require, module, exports, console, env, URL, process) {{
                    "use strict";
                    {source}
                }})(require, require, pluginModule, pluginModule.exports, console, globalThis.env, globalThis.URL, pluginProcess);
                const exportedDefault = pluginModule.exports.default;
                if (exportedDefault && typeof exportedDefault === 'object') {{
                    instance = exportedDefault;
                }} else if (pluginModule.exports && Object.keys(pluginModule.exports).length) {{
                    instance = pluginModule.exports;
                }}
                initialized();
                pluginModule.loaded = true;
                if (!instance || typeof instance !== 'object') throw new Error('Plugin did not export an object');
                if (instance.manifest && typeof instance.manifest === 'object'
                    && Object.prototype.hasOwnProperty.call(instance.manifest, 'apiVersion')) {{ instance = __baka_v2_install(instance); }}
                if (typeof instance.platform !== 'string' || !instance.platform.trim()
                    || instance.platform.length > 128
                    || ['__proto__', 'prototype', 'constructor'].includes(instance.platform)) {{
                    throw new Error('Plugin platform is not valid');
                }}
                pluginModule.exports = instance;
            }})()"#,
        );
        self.load_script(&wrapped).await?;
        let manifest = self
            .eval_json("module.exports.manifest?.apiVersion === 2 ? module.exports.manifest : null")
            .await?;
        *self
            .v2
            .capabilities
            .lock()
            .unwrap_or_else(|p| p.into_inner()) = manifest["capabilities"]
            .as_array()
            .map(|caps| {
                caps.iter()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect()
            })
            .unwrap_or_default();
        self.v2
            .enabled
            .store(!manifest.is_null(), Ordering::Release);
        Ok(())
    }

    /// Load a V2 CommonJS export in the native SDK profile. Source authors
    /// declare exports synchronously; async work belongs inside handlers.
    pub async fn load_v2_script(&self, source: &str) -> Result<()> {
        let wrapped = format!(
            r#"(() => {{
            (function(module,exports) {{ 'use strict'; {source}
            }})(module,module.exports);
            const plugin=module.exports.default || module.exports;
            module.exports=__baka_v2_install(plugin);
            module.loaded=true;
        }})()"#
        );
        self.load_script(&wrapped).await?;
        let manifest = self.eval_json("module.exports.manifest").await?;
        *self
            .v2
            .capabilities
            .lock()
            .unwrap_or_else(|p| p.into_inner()) = manifest["capabilities"]
            .as_array()
            .map(|caps| {
                caps.iter()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect()
            })
            .unwrap_or_default();
        self.v2.enabled.store(true, Ordering::Release);
        Ok(())
    }

    /// Load a script following the baka-plugins loader convention.
    ///
    /// The baka-plugins server prepends a "request handler" to every plugin
    /// it serves: the constants the script references (`UPDATE_URL`,
    /// `API_URL`, `API_KEY`) plus a generated `requestMusicUrl` function
    /// (generated per configured source — see functions/plugin.js there).
    /// The scripts call `requestMusicUrl` from `getMediaSource`; loading
    /// them without the handler is a ReferenceError. `prelude` is that
    /// handler code, verbatim from the serving side — the host stays
    /// agnostic about which remote source is configured.
    pub async fn load_script_with_prelude(&self, source: &str, prelude: &str) -> Result<()> {
        let wrapped = format!("{prelude}\n{source}");
        self.load_script(&wrapped).await
    }

    /// LX initialization ends at its inited event, not when every background
    /// timer/HTTP request has finished. Persistent intervals must not block load.
    pub async fn load_lx_script(&self, source: &str, name: &str) -> Result<()> {
        self.load_lx_script_with_timeout(source, name, std::time::Duration::from_secs(10))
            .await
    }

    async fn load_lx_script_with_timeout(
        &self,
        source: &str,
        name: &str,
        timeout: std::time::Duration,
    ) -> Result<()> {
        self.run(self.load_lx_script_inner(source, name, timeout))
            .await
    }

    async fn load_lx_script_inner(
        &self,
        source: &str,
        name: &str,
        timeout: std::time::Duration,
    ) -> Result<()> {
        if source.len() > 5 * 1024 * 1024 {
            return Err(BakaError::js(
                self.id.as_str(),
                "LX plugin code exceeds 5 MB",
            ));
        }
        *self.deadline.lock().unwrap_or_else(|p| p.into_inner()) =
            std::time::Instant::now() + std::time::Duration::from_secs(5);
        let prelude = format!(
            "{CJS_GLOBALS_JS}\nconst __pluginCode = {}; const __pluginName = {};\n{}\n{}\n{}",
            serde_json::to_string(source)?,
            serde_json::to_string(name)?,
            include_str!("lx_adapter.js"),
            include_str!("lx_runtime.js"),
            source
        );
        self.context
            .with(|ctx| {
                ctx.eval::<Value, _>(prelude)
                    .catch(&ctx)
                    .map_err(|e| BakaError::js(self.id.as_str(), e.to_string()))?;
                Ok::<_, BakaError>(())
            })
            .await?;
        let initialize = std::pin::pin!(self.call_entry("__lxInitialize", &[]));
        let deadline = std::pin::pin!(futures_timer::Delay::new(timeout));
        match futures_util::future::select(initialize, deadline).await {
            futures_util::future::Either::Left((result, _)) => result.map(|_| ()),
            futures_util::future::Either::Right(_) => Err(BakaError::js(
                self.id.as_str(),
                "LX plugin initialization timed out",
            )),
        }
    }

    /// Convenience wrapper: only the UPDATE_URL constant (enough for scripts
    /// whose URL resolution does not go through the remote handler).
    pub async fn load_script_from(&self, source: &str, update_url: &str) -> Result<()> {
        let url_json = serde_json::to_string(update_url)?;
        let prelude = format!("const UPDATE_URL = {url_json};");
        self.load_script_with_prelude(source, &prelude).await
    }

    /// Call an exported plugin function by name and bring the result back as
    /// JSON.
    ///
    /// Await the entry's own Promise; other calls may be awaiting network I/O
    /// in the same runtime without delaying or overwriting this result.
    pub async fn call_entry(
        &self,
        name: &str,
        args: &[serde_json::Value],
    ) -> Result<serde_json::Value> {
        if self.v2.enabled.load(Ordering::Acquire) {
            let call = self.v2.prepare(name, args, self.id.as_str())?;
            let mut result = self
                .run(self.call_entry_inner(
                    &format!("v2:{}", call.capability),
                    std::slice::from_ref(&call.request),
                ))
                .await?;
            if call.capability == "collections.members"
                && call.needs_legacy_metadata()
                && call.request["cursor"].is_null()
                && result.get("entity").is_none()
                && self
                    .v2
                    .capabilities
                    .lock()
                    .unwrap_or_else(|p| p.into_inner())
                    .iter()
                    .any(|cap| cap == "collections.get")
            {
                let entity = self
                    .run(self.call_entry_inner(
                        "v2:collections.get",
                        &[serde_json::json!({"entity":call.request["entity"]})],
                    ))
                    .await?;
                if result.is_object() && !entity.is_null() {
                    result["entity"] = entity;
                }
            }
            return self.v2.finish(call, result, self.id.as_str());
        }
        // Lyric providers may index traditional and simplified titles separately.
        // Preserve the caller's exact keyword for explicit lyric searches.
        if name == "search"
            && args.get(2).and_then(serde_json::Value::as_str) != Some("lyric")
            && let Some(query) = args.first().and_then(serde_json::Value::as_str)
        {
            let mut normalized = args.to_vec();
            normalized[0] = baka_core::search_text::simplified(query).into();
            return self.run(self.call_entry_inner(name, &normalized)).await;
        }
        self.run(self.call_entry_inner(name, args)).await
    }

    async fn call_entry_inner(
        &self,
        name: &str,
        args: &[serde_json::Value],
    ) -> Result<serde_json::Value> {
        self.reset_deadline();
        let id = self.id.clone();
        let name_for_err = name.to_string();
        let name_json = serde_json::to_string(name)?;
        let args_json = serde_json::to_string(args)?;
        let owner = self.call_scopes.begin();
        let scope_id = owner.id;

        let outcome = Arc::new(Mutex::new(None));
        let completed = outcome.clone();
        let registration = CallRegistration {
            calls: self.call_wakers.clone(),
            id: self.call_sequence.fetch_add(1, Ordering::Relaxed),
        };
        let completion_calls = registration.calls.clone();
        let completion_id = registration.id;
        // Register before context-lock acquisition, since another caller can
        // execute our jobs while we wait for that lock.
        let notifier = Arc::new(RuntimeWake(
            Arc::downgrade(&self.call_wakers),
            AtomicU64::new(0),
        ));
        let invocation = async {
            self.context.with(move |ctx| {
            let _context = crate::call_scope::EnteredContext::new(&ctx, scope_id);
            let callback = Function::new(ctx.clone(), move |ok: bool, value: String| {
                *completed.lock().unwrap_or_else(|p| p.into_inner()) = Some((ok, value));
                // Another caller may execute this job. Wake the result's owner,
                // even when the shared runtime has no remaining I/O to wake it.
                let waker = completion_calls.lock().unwrap_or_else(|p| p.into_inner())
                    .get(&completion_id).cloned();
                if let Some(waker) = waker { waker.wake(); }
            }).catch(&ctx).map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;
            let call = format!("(done => Promise.resolve(__baka_call_entry({name_json}, {args_json})).then(v => done(true, v), e => done(false, String(e && e.message || e))))");
            let invoke = ctx.eval::<Function, _>(call).catch(&ctx)
                .map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;
            invoke.call::<_, Value>((callback,)).catch(&ctx)
                .map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;
            Ok::<_, BakaError>(())
        }).await?;
            // No JS Value lives across an await. Cancelling an FFI call must not
            // free a Promise from another thread outside QuickJS's runtime lock.
            loop {
                if let Some((ok, value)) = outcome.lock().unwrap_or_else(|p| p.into_inner()).take()
                {
                    return if ok {
                        serde_json::from_str(&value).map_err(BakaError::from)
                    } else {
                        Err(BakaError::js(
                            self.id.as_str(),
                            format!("{name_for_err}: {value}"),
                        ))
                    };
                }
                let observed = notifier.1.load(Ordering::Relaxed);
                match self.runtime.execute_pending_job().await {
                    Ok(true) | Err(_) => continue,
                    Ok(false) => {
                        // Lock acquisition may consume a wake while another
                        // caller completes our result or advances native I/O.
                        // Check progress again before parking.
                        let mut waiting = true;
                        poll_fn(|_| {
                            if outcome.lock().unwrap_or_else(|p| p.into_inner()).is_some()
                                || notifier.1.load(Ordering::Relaxed) != observed
                            {
                                Poll::Ready(())
                            } else if std::mem::take(&mut waiting) {
                                Poll::Pending
                            } else {
                                Poll::Ready(())
                            }
                        })
                        .await;
                    }
                }
            }
        };
        let mut invocation = std::pin::pin!(invocation);
        // QuickJS's internal scheduler has one root waker. Multiplex it across
        // FFI threads, so a finished/cancelled fast call cannot strand slow I/O.
        let wake = Waker::from(notifier.clone());
        poll_fn(|cx| {
            registration
                .calls
                .lock()
                .unwrap_or_else(|p| p.into_inner())
                .insert(registration.id, cx.waker().clone());
            invocation.as_mut().poll(&mut Context::from_waker(&wake))
        })
        .await
    }

    /// Evaluate an expression and bring the result back as JSON.
    ///
    /// Going through `JSON.stringify` keeps the boundary to one well-understood
    /// format. It also means the result is exactly what a plugin would hand to
    /// its own caller, which is what the backup schema needs to preserve.
    pub async fn eval_json(&self, source: &str) -> Result<serde_json::Value> {
        self.run(self.eval_json_inner(source)).await
    }

    async fn eval_json_inner(&self, source: &str) -> Result<serde_json::Value> {
        self.reset_deadline();
        let id = self.id.clone();
        let raw = self
            .context
            .with(move |ctx| {
                let value: Value = ctx
                    .eval(source)
                    .catch(&ctx)
                    .map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;

                let json = ctx
                    .json_stringify(value)
                    .catch(&ctx)
                    .map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;

                // `undefined` stringifies to None, not to the string "null".
                let Some(json) = json else {
                    return Ok::<_, BakaError>(None);
                };

                let text = json
                    .to_string()
                    .catch(&ctx)
                    .map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;

                Ok(Some(text))
            })
            .await?;
        // A synchronous evaluation can resolve a promise owned by a parked
        // entry. No native I/O wakes that entry when jobs were queued here.
        let wakers: Vec<_> = self
            .call_wakers
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .values()
            .cloned()
            .collect();
        for waker in wakers {
            waker.wake();
        }
        match raw {
            None => Ok(serde_json::Value::Null),
            Some(text) => serde_json::from_str(&text).map_err(BakaError::from),
        }
    }

    /// Whether a global exists and is not `undefined`.
    ///
    /// After loading a script this answers the only question that matters at
    /// M0: did the plugin actually register its entry points?
    pub async fn has_global(&self, name: &str) -> Result<bool> {
        self.run(self.has_global_inner(name)).await
    }

    async fn has_global_inner(&self, name: &str) -> Result<bool> {
        let id = self.id.clone();
        let name = name.to_string();
        self.context
            .with(move |ctx| {
                let value: Option<Value> = ctx
                    .globals()
                    .get(name.as_str())
                    .catch(&ctx)
                    .map_err(|e| BakaError::js(id.as_str(), e.to_string()))?;
                Ok::<_, BakaError>(matches!(value, Some(v) if !v.is_undefined()))
            })
            .await
    }
}

impl Drop for PluginHost {
    fn drop(&mut self) {
        self.lifecycle.stop();
        self.call_scopes.stop();
        if let Some(abort) = self
            .background_abort
            .get_mut()
            .unwrap_or_else(|p| p.into_inner())
            .take()
        {
            abort.abort();
        }
    }
}

/// Install `console.{log,info,warn,error,debug}`.
///
/// Every level lands in the same per-plugin buffer, tagged only with its level,
/// because plugin authors are not consistent about which level they use for the
/// line you actually want. The plugin ID is redundant in this buffer's UI.
fn install_console(ctx: &Ctx<'_>, id: &ScriptId, logs: LogSink) -> Result<()> {
    let to_js_err = |e: rquickjs::Error| BakaError::js(id.as_str(), e.to_string());

    let console = Object::new(ctx.clone()).map_err(to_js_err)?;

    for level in ["log", "info", "warn", "error", "debug"] {
        let logs = logs.clone();
        let diagnostic_tag = id.as_str().to_string();

        let f = Function::new(ctx.clone(), move |args: Rest<Coerced<String>>| {
            let body = args
                .iter()
                .map(|arg| arg.0.as_str())
                .collect::<Vec<_>>()
                .join(" ");
            baka_logging::record(level, "plugin", &diagnostic_tag, &body, "");
            let line = format!("{level}: {body}");

            // Mirror to stderr so a hanging plugin still shows progress.
            eprintln!("{line}");

            if let Ok(mut logs) = logs.lock()
                && logs.len() < LOG_CAPACITY
            {
                logs.push(line);
            }
        })
        .map_err(to_js_err)?;

        console.set(level, f).map_err(to_js_err)?;
    }

    ctx.globals().set("console", console).map_err(to_js_err)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn lx_initialization_deadline_does_not_wait_for_unrelated_timers() {
        let host = PluginHost::new("lx-timeout").await.unwrap();
        let error = host
            .load_lx_script_with_timeout(
                "setInterval(() => {}, 1000); lx.on('request', () => 'https://example.test/a');",
                "fixture",
                std::time::Duration::from_millis(30),
            )
            .await
            .unwrap_err();
        assert!(
            error
                .to_string()
                .contains("LX plugin initialization timed out"),
            "{error}"
        );
    }

    #[tokio::test]
    async fn completion_driven_by_another_caller_wakes_the_waiter() {
        struct Counter(AtomicU64);
        impl Wake for Counter {
            fn wake(self: Arc<Self>) {
                self.0.fetch_add(1, Ordering::SeqCst);
            }
            fn wake_by_ref(self: &Arc<Self>) {
                self.0.fetch_add(1, Ordering::SeqCst);
            }
        }
        let host = PluginHost::new("wake-completion").await.unwrap();
        host.load_script("module.exports={pending:()=>new Promise(r=>globalThis.finish=r)}")
            .await
            .unwrap();
        let counter = Arc::new(Counter(AtomicU64::new(0)));
        let waker = Waker::from(counter.clone());
        let mut call = std::pin::pin!(host.call_entry("pending", &[]));
        assert!(
            call.as_mut()
                .poll(&mut Context::from_waker(&waker))
                .is_pending()
        );
        let before = counter.0.load(Ordering::SeqCst);
        host.eval("finish('ready')").await.unwrap();
        // Simulate another FFI caller driving the shared QuickJS job queue.
        while host.runtime.execute_pending_job().await.unwrap() {}
        assert!(
            counter.0.load(Ordering::SeqCst) > before,
            "completed JS result must wake its owner even when another caller drives it"
        );
        assert_eq!(call.await.unwrap(), serde_json::json!("ready"));
    }

    #[tokio::test]
    async fn evaluates_and_returns_json() {
        let host = PluginHost::new("test").await.unwrap();
        let value = host
            .eval_json("({ ok: true, list: [1, 2, 3], name: 'baka' })")
            .await
            .unwrap();

        assert_eq!(value["ok"], serde_json::json!(true));
        assert_eq!(value["list"], serde_json::json!([1, 2, 3]));
        assert_eq!(value["name"], serde_json::json!("baka"));
    }

    #[tokio::test]
    async fn undefined_becomes_null() {
        let host = PluginHost::new("test").await.unwrap();
        assert_eq!(
            host.eval_json("undefined").await.unwrap(),
            serde_json::Value::Null
        );
    }

    /// The reason this crate exists. Two plugins must not share a global.
    #[tokio::test]
    async fn contexts_are_isolated() {
        let a = PluginHost::new("plugin-a").await.unwrap();
        let b = PluginHost::new("plugin-b").await.unwrap();

        a.eval("globalThis.leaked = 'from-a';").await.unwrap();

        assert!(a.has_global("leaked").await.unwrap());
        assert!(!b.has_global("leaked").await.unwrap());
    }

    /// MusicFree's notes record `let` redeclaration collisions caused by
    /// reusing one global across plugins. Separate contexts make the same
    /// declaration in two plugins a non-event.
    #[tokio::test]
    async fn same_top_level_declaration_in_two_plugins() {
        let a = PluginHost::new("plugin-a").await.unwrap();
        let b = PluginHost::new("plugin-b").await.unwrap();

        a.eval("let env = 'a';").await.unwrap();
        b.eval("let env = 'b';").await.unwrap();
    }

    #[tokio::test]
    async fn console_is_captured_without_plugin_id_prefix() {
        let host = PluginHost::new("lx-0123456789abcdef0123456789abcdef0123456789abcdef")
            .await
            .unwrap();
        host.eval(
            "console.log('hello', 42);
             console.info('[source] ready');
             console.warn('careful');
             console.error('failed');
             console.debug('first\\nsecond');",
        )
        .await
        .unwrap();

        let expected = [
            "log: hello 42",
            "info: [source] ready",
            "warn: careful",
            "error: failed",
            "debug: first\nsecond",
        ];
        assert_eq!(host.logs(), expected);
        assert_eq!(host.take_logs(), expected);
        assert!(host.take_logs().is_empty());
    }

    #[tokio::test]
    async fn syntax_error_names_the_plugin() {
        let host = PluginHost::new("wy").await.unwrap();
        let err = host.eval("this is not javascript").await.unwrap_err();

        let text = err.to_string();
        assert!(text.contains("wy"), "{text}");
    }

    #[tokio::test]
    async fn thrown_error_is_reported_not_swallowed() {
        let host = PluginHost::new("kg").await.unwrap();
        let err = host
            .eval("throw new Error('no playable url');")
            .await
            .unwrap_err();

        let text = err.to_string();
        assert!(text.contains("no playable url"), "{text}");
    }

    #[tokio::test]
    async fn search_accepts_both_scripts_and_preserves_other_plugin_arguments() {
        let host = PluginHost::new("test").await.unwrap();
        host.load_script("module.exports = { search: (...args) => args, echo: value => value };")
            .await
            .unwrap();
        for query in ["爱乐之城", "愛樂之城", "愛乐之城"] {
            let args = serde_json::json!([format!("{query} LIVE"), 2, "album"]);
            let result = host
                .call_entry("search", args.as_array().unwrap())
                .await
                .unwrap();
            assert_eq!(result, serde_json::json!(["爱乐之城 LIVE", 2, "album"]));
            assert_eq!(args[0], format!("{query} LIVE"));
        }
        assert_eq!(
            host.call_entry("echo", &[serde_json::json!("愛樂")])
                .await
                .unwrap(),
            "愛樂"
        );
    }
    #[tokio::test]
    async fn lyric_search_preserves_exact_script_and_context() {
        let host = PluginHost::new("lyric-search").await.unwrap();
        host.load_script("module.exports = { search: (...args) => args };")
            .await
            .unwrap();
        for query in [
            "测试歌手甲 - 測試歌曲",
            "測試歌手甲 - 測試歌曲",
            "测试歌手甲 - 测试歌曲",
        ] {
            let args = serde_json::json!([query, 1, "lyric", {
                "title": "測試歌曲", "artist": "测试歌手甲", "durationMs": 291000,
                "musicItem": {"id": "123", "hash": "abc"}
            }]);
            let result = host
                .call_entry("search", args.as_array().unwrap())
                .await
                .unwrap();
            assert_eq!(result, args);
        }
    }

    /// A plugin that has not been loaded has no entry points. `require` and
    /// friends come from the shim and exist from the start; `module` (and
    /// with it the plugin's exports) only exists once load_script ran.
    #[tokio::test]
    async fn fresh_context_has_no_plugin_globals() {
        let host = PluginHost::new("test").await.unwrap();
        assert!(host.has_global("require").await.unwrap());
        assert!(!host.has_global("module").await.unwrap());
        assert!(!host.has_global("lx").await.unwrap());
    }

    #[tokio::test]
    async fn loads_commonjs_and_calls_entries() {
        let host = PluginHost::new("test").await.unwrap();
        host.load_script(
            r#"
            const { Buffer } = require("buffer");
            const CryptoJs = require("crypto-js");
            module.exports = {
              async echo(x) { return { got: x, md5: CryptoJs.MD5(String(x)).toString() }; },
              async b64() { return Buffer.from("hi").toString("base64"); },
            };
        "#,
        )
        .await
        .unwrap();

        let out = host
            .call_entry("echo", &[serde_json::json!("abc")])
            .await
            .unwrap();
        assert_eq!(out["got"], serde_json::json!("abc"));
        assert_eq!(
            out["md5"],
            serde_json::json!("900150983cd24fb0d6963f7d28e17f72")
        );

        let out = host.call_entry("b64", &[]).await.unwrap();
        assert_eq!(out, serde_json::json!("aGk="));
    }

    /// The scripts declare `const qs = require("qs")`, `const Buffer`, etc.
    /// at top level. Those must not collide with shim globals — the shim
    /// exposes everything as globalThis properties, which top-level `const`
    /// legally shadows.
    #[tokio::test]
    async fn plugin_can_redeclare_shim_module_names() {
        let host = PluginHost::new("test").await.unwrap();
        host.load_script(
            r#"
            const qs = require("qs");
            const he = require("he");
            const bigInt = require("big-integer");
            const { Buffer } = require("buffer");
            module.exports = {
              async run() {
                const { Buffer: B } = require("buffer");
                return {
                  qs: qs.stringify({ a: "1&2", b: "x y" }),
                  he: he.decode("a &amp; b"),
                  rsa: bigInt("010001", 16).toString(16),
                  buf: Buffer.from("ok").toString(),
                };
              },
            };
        "#,
        )
        .await
        .unwrap();
        let out = host.call_entry("run", &[]).await.unwrap();
        assert_eq!(out["qs"], serde_json::json!("a=1%262&b=x%20y"));
        assert_eq!(out["he"], serde_json::json!("a & b"));
        assert_eq!(out["rsa"], serde_json::json!("10001"));
        assert_eq!(out["buf"], serde_json::json!("ok"));
    }

    #[tokio::test]
    async fn missing_entry_is_an_error_naming_the_entry() {
        let host = PluginHost::new("test").await.unwrap();
        host.load_script("module.exports = {};").await.unwrap();
        let err = host.call_entry("search", &[]).await.unwrap_err();
        let text = err.to_string();
        assert!(text.contains("search"), "{text}");
        assert!(text.contains("test"), "{text}");
    }

    #[tokio::test]
    async fn thrown_error_surfaces_message() {
        let host = PluginHost::new("test").await.unwrap();
        host.load_script("module.exports = { async boom() { throw new Error('kaboom'); } };")
            .await
            .unwrap();
        let err = host.call_entry("boom", &[]).await.unwrap_err();
        assert!(err.to_string().contains("kaboom"), "{err}");
    }

    /// axios against a local server: JSON auto-parse, headers, and the
    /// validateStatus rejection scripts rely on for fallbacks.
    #[tokio::test]
    async fn axios_end_to_end() {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        std::thread::spawn(move || {
            use std::io::{BufRead, BufReader, Read, Write};
            for stream in listener.incoming() {
                let mut stream = match stream {
                    Ok(s) => s,
                    Err(_) => return,
                };
                let mut reader = BufReader::new(stream.try_clone().unwrap());
                let mut line = String::new();
                if reader.read_line(&mut line).unwrap_or(0) == 0 {
                    continue;
                }
                loop {
                    let mut h = String::new();
                    if reader.read_line(&mut h).unwrap_or(0) == 0 || h == "\r\n" {
                        break;
                    }
                }
                let body = br#"{"ok":true,"items":[1,2,3]}"#;
                let _ = stream.write_all(
                    format!(
                        "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n",
                        body.len()
                    )
                    .as_bytes(),
                );
                let _ = stream.write_all(body);
                let _ = stream.shutdown(std::net::Shutdown::Write);
                let _ = stream.set_read_timeout(Some(std::time::Duration::from_secs(2)));
                let _ = reader.read_to_end(&mut Vec::new());
            }
        });

        let host = PluginHost::new("test").await.unwrap();
        host.load_script(
            r#"
            const axios = require("axios");
            module.exports = {
              async get(url) { const r = await axios.get(url, { timeout: 5000 }); return r.data; },
            };
        "#,
        )
        .await
        .unwrap();
        let out = host
            .call_entry("get", &[serde_json::json!(format!("http://{addr}/data"))])
            .await
            .unwrap();
        assert_eq!(out["ok"], serde_json::json!(true));
        assert_eq!(out["items"], serde_json::json!([1, 2, 3]));
    }
}
