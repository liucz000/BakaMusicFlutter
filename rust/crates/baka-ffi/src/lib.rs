//! C ABI between the QuickJS plugin host and Flutter.
//!
//! The boundary is JSON strings on both sides, on purpose: the plugin host
//! already speaks serde_json at `call_entry`, the backup schema needs exact
//! JSON scalar fidelity, and a handful of string functions is small enough to
//! audit by eye. Type-safe codegen (flutter_rust_bridge) can replace this if
//! the surface ever outgrows it — nothing here would change shape.
//!
//! # Contract
//!
//! - Every function is `extern "C"`, never panics across the boundary
//!   (panics are caught and routed to `baka_last_error`).
//! - Every returned `*mut c_char` is owned by the caller and freed with
//!   `baka_string_free`.
//! - Errors return null and leave a message in `baka_last_error`.
//! - Plugin calls await their own Promise without holding the registry mutex.
//!   Network calls still block the FFI caller and require a Dart worker isolate.
//!   In-memory playback commands may be invoked synchronously by the UI.
//!
//! # Loader contract
//! Start with an empty engine. Dart persists user-imported sources and passes
//! the installed registry and activation intent to `baka_restore_plugins`.
//! Every replacement is validated (using a matching snapshot or fresh load)
//! before the enabled registry swap. No bundled sources,
//! provider URLs, or requestMusicUrl handlers are injected.

use std::cell::RefCell;
#[cfg(any(target_os = "android", test))]
mod ac4_decoder;
#[cfg(target_os = "android")]
mod ac4_jni;
#[cfg(any(target_os = "android", test))]
mod av3a_decoder;
#[cfg(any(target_os = "android", test))]
mod av3a_demux;
#[cfg(target_os = "android")]
mod av3a_jni;
mod directory_scopes;
mod lazy_plugin;
#[cfg(target_os = "android")]
mod local_alac_jni;
mod local_library;
mod music_identity;
use lazy_plugin::RegisteredPlugin;
use std::collections::HashMap;
use std::ffi::{CStr, CString, c_char};
use std::panic::AssertUnwindSafe;
use std::sync::{Arc, Mutex};

use baka_plugin_host::PluginHost;

mod apple_playback;
mod artwork_request;
mod audio_download;
mod background_download_policy;
mod cloud_backup;
mod collection_order;
mod comment_request;
mod discovery;
mod download_paths;
mod download_postprocess;
mod download_quality;
mod download_source;
#[cfg(test)]
mod download_source_tests;
mod download_state;
mod download_tags;
mod hpx;
#[cfg(test)]
mod lx_update_workspace_tests;
mod lx_updates;
mod lyric_render;
mod lyric_request;
#[cfg(feature = "native-lyric-renderer")]
mod lyric_surface;
mod music_input;
mod playback;
mod playback_queue;
mod plugin_activation;
mod plugin_call;
#[cfg(test)]
mod plugin_call_tests;
mod plugin_lifecycle;
mod plugin_source_request;
#[cfg(test)]
mod plugin_v2_tests;
mod quality_request;
mod realtime_pv;
mod realtime_pv_audio;
#[cfg(target_os = "android")]
mod realtime_pv_audio_jni;
mod realtime_pv_camera;
mod realtime_pv_glyph;
mod realtime_pv_graphics;
mod realtime_pv_motion;
mod realtime_pv_recipes;
mod realtime_pv_timing;
mod search_text;
mod sleep_timer;
mod upgrade_notice;
mod video_download;
mod video_request;
mod wallpaper;
mod webdav;

/// MusicFree convention: positive offset advances lyrics. Keep negative lyric
/// positions before the first line; only audio seek destinations are clamped.
#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_offset_position(position_us: i64, offset_ms: i64, seek: bool) -> i64 {
    let offset = offset_ms.saturating_mul(1000);
    if seek {
        position_us.saturating_sub(offset).max(0)
    } else {
        position_us.saturating_add(offset)
    }
}
mod playback_stats;
#[cfg(test)]
mod playback_tests;

mod metadata_request;
mod playlist_sync;
mod playlist_sync_store;
mod shared_request;
mod workspace_download_tasks;
mod workspace_queues;

pub struct BakaEngine {
    playlist_sync: Mutex<playlist_sync::Sessions>,
    download_tasks: Mutex<workspace_download_tasks::Owner>,
    plugin_lifecycle: Arc<plugin_lifecycle::Owner>,
    local_library: Mutex<local_library::Owner>,
    lx_network: baka_plugin_host::lx_network::LxNetwork,
    queue: Mutex<workspace_queues::Queues>,
    listening: Mutex<playback_stats::Listening>,
    playback: playback::Playback,
    catalog: Mutex<Vec<serde_json::Value>>,
    media_proxy: tokio::sync::OnceCell<baka_proxy::MediaProxy>,
    rt: Arc<tokio::runtime::Runtime>,
    hosts: Mutex<HashMap<String, Arc<RegisteredPlugin>>>,
    order: Mutex<Vec<String>>,
    operation: Mutex<()>,
    startup: Mutex<StartupProfile>,
}

impl BakaEngine {
    fn apply_plugin_policy(
        &self,
        guard: Option<baka_plugin_host::workspace_transport::WorkspaceRequestGuard>,
    ) -> Result<(), String> {
        self.plugin_lifecycle.apply(guard, |lease| {
            let mut hosts = self.hosts.lock().unwrap_or_else(|p| p.into_inner());
            for slot in hosts.values_mut() {
                *slot = slot.deferred_for(lease.clone());
            }
            self.playlist_sync
                .lock()
                .unwrap_or_else(|p| p.into_inner())
                .clear();
        })
    }
}

/// Stage timings for the startup path, written by `engine_new_impl` and
/// `reload_plugins_impl`.
///
/// Recorded unconditionally rather than behind a flag: it is a few `Instant`s
/// and one small vector per reload, and without it every startup claim is a
/// guess. Read back through `baka_call(engine, "", "__startupProfile", [])` so
/// the C ABI surface does not grow for diagnostics.
#[derive(Default)]
struct StartupProfile {
    engine_new_ms: f64,
    /// Wall clock of the parallel plugin-loading stage.
    plugin_load_ms: f64,
    /// Sum of overlapping worker spans, not an estimate of serial performance.
    plugin_sum_ms: f64,
    reload_ms: f64,
    workers: usize,
    plugins: Vec<(String, f64)>,
}

impl StartupProfile {
    fn to_json(&self) -> serde_json::Value {
        fn round(value: f64) -> f64 {
            (value * 100.).round() / 100.
        }
        serde_json::json!({
            "engineNewMs": round(self.engine_new_ms),
            "pluginLoadMs": round(self.plugin_load_ms),
            "pluginSumMs": round(self.plugin_sum_ms),
            "reloadMs": round(self.reload_ms),
            "workers": self.workers,
            "plugins": self
                .plugins
                .iter()
                .map(|(id, ms)| serde_json::json!({"id": id, "ms": round(*ms)}))
                .collect::<Vec<_>>(),
        })
    }
}

/// Emit the timings on stderr when tracing is asked for, then store them.
fn record_startup(engine: &BakaEngine, profile: StartupProfile) {
    if std::env::var_os("BAKA_STARTUP_TRACE").is_some() {
        eprintln!("BAKA_STARTUP_TRACE {}", profile.to_json());
    }
    *engine.startup.lock().unwrap_or_else(|p| p.into_inner()) = profile;
}

thread_local! { static LAST_ERROR: RefCell<String> = const { RefCell::new(String::new()) }; }
fn set_last_error(message: String) {
    baka_logging::record("ERROR", "native", "FFI", &message, "");
    LAST_ERROR.with(|slot| *slot.borrow_mut() = message);
}
fn take_last_error() -> String {
    LAST_ERROR.with(|slot| std::mem::take(&mut *slot.borrow_mut()))
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum PluginKind {
    Native,
    Lx,
}

fn source_looks_like_lx(source: &str) -> bool {
    // This is only an ordering hint. Runtime validation below is authoritative,
    // because minifiers can hide every readable reference to the LX global.
    [
        "lx.",
        "window.lx",
        "globalThis.lx",
        "EVENT_NAMES",
        "currentScriptInfo",
    ]
    .iter()
    .any(|signal| source.contains(signal))
}

fn source_is_v2(source: &str) -> bool {
    source.trim_start_matches('\u{feff}').lines().next() == Some("// @baka-provider 2")
}

fn load_host_as_kind(
    rt: &tokio::runtime::Runtime,
    id: &str,
    kind: PluginKind,
    source: &str,
    update_url: &str,
    variables: &str,
    network: baka_plugin_host::lx_network::LxNetwork,
    lease: &plugin_lifecycle::Lease,
) -> Result<Arc<PluginHost>, String> {
    let lean_v2 = source_is_v2(source);
    if lean_v2 && kind != PluginKind::Native {
        return Err("V2 provider cannot be loaded as LX".into());
    }
    let host = Arc::new(
        rt.block_on(async {
            if lean_v2 {
                PluginHost::new_v2_with_network(id, network).await
            } else {
                PluginHost::new_with_network(id, network).await
            }
        })
        .map_err(|e| format!("host for {id}: {e}"))?,
    );
    lease.observe(&host)?;
    let vars: serde_json::Value = serde_json::from_str(variables).map_err(|e| e.to_string())?;
    if !vars.is_object() {
        return Err("Plugin variables must be an object".into());
    }
    let environment = if lean_v2 {
        format!(
            "globalThis.env = {{userVariables:{},os:{},appVersion:'0.1.0',lang:'zh-CN'}};",
            vars,
            serde_json::json!(std::env::consts::OS)
        )
    } else {
        format!(
            "globalThis.env = {{userVariables:{}, getUserVariables() {{ return this.userVariables; }}, os:{}, appVersion:'0.1.0', lang:'zh-CN'}}; globalThis.process={{env:globalThis.env,platform:env.os,version:env.appVersion}}; globalThis.__musicfree_require=globalThis.require;",
            vars,
            serde_json::json!(std::env::consts::OS)
        )
    };
    rt.block_on(host.eval(&environment))
        .map_err(|e| e.to_string())?;
    if lean_v2 {
        rt.block_on(host.load_v2_script(source))
            .map_err(|e| format!("load V2 {id}: {e}"))?;
        // The SDK captured settings during installation. Keep compatibility
        // globals out of the provider's subsequent handler execution.
        rt.block_on(host.eval("delete globalThis.env"))
            .map_err(|e| e.to_string())?;
    } else if kind == PluginKind::Lx {
        rt.block_on(host.load_lx_script(source, id))
            .map_err(|e| format!("load LX {id}: {e}"))?;
    } else {
        // A downloaded plugin is complete source, not a server template.
        rt.block_on(host.load_musicfree_script(source))
            .map_err(|e| format!("load {id}: {e}"))?;
    }
    let valid = rt.block_on(host.eval_json("(() => { const p = module.exports; if (!p || (typeof p !== 'object' && typeof p !== 'function')) throw new Error('Plugin exports are missing'); if (typeof p.platform !== 'string' || !p.platform.trim()) throw new Error('Plugin platform is required'); return true; })()"))
        .map_err(|e| e.to_string())?;
    if valid != true {
        return Err("Invalid plugin metadata".into());
    }
    if kind == PluginKind::Lx {
        rt.spawn(host.background_driver());
    }
    let _ = update_url;
    Ok(host)
}

fn load_host(
    rt: &tokio::runtime::Runtime,
    id: &str,
    requested_kind: &str,
    source: &str,
    update_url: &str,
    variables: &str,
    network: baka_plugin_host::lx_network::LxNetwork,
    lease: &plugin_lifecycle::Lease,
) -> Result<(Arc<PluginHost>, PluginKind), String> {
    // Subscription/error JSON and HTML are not executable source. Reject them
    // before trying both runtimes: asking the user to change plugin kind cannot
    // repair such a response, and response bodies may contain credentials.
    let content = source.trim_start_matches('\u{feff}').trim();
    if serde_json::from_str::<serde_json::Value>(content)
        .is_ok_and(|value| value.is_object() || value.is_array())
    {
        return Err("导入内容是 JSON 数据，可能是订阅列表或接口响应。请获取直接返回 JavaScript 的 .js 音源链接后重试。".into());
    }
    if content.starts_with('<') {
        return Err("音源链接返回了网页。请使用直接返回 JavaScript 的 .js 音源链接后重试。".into());
    }
    let load = |kind| {
        load_host_as_kind(
            rt,
            id,
            kind,
            source,
            update_url,
            variables,
            network.clone(),
            lease,
        )
        .map(|host| (host, kind))
    };
    if source_is_v2(source) {
        return match requested_kind {
            "auto" | "native" => load(PluginKind::Native),
            "lx" => Err("V2 provider cannot be loaded as LX".into()),
            other => Err(format!("Unsupported plugin kind: {other}")),
        };
    }
    match requested_kind {
        "native" => load(PluginKind::Native),
        "lx" => load(PluginKind::Lx),
        "auto" => {
            let (first, second) = if source_looks_like_lx(source) {
                (PluginKind::Lx, PluginKind::Native)
            } else {
                (PluginKind::Native, PluginKind::Lx)
            };
            match load(first) {
                Ok(loaded) => Ok(loaded),
                Err(first_error) => match load(second) {
                    Ok(loaded) => Ok(loaded),
                    Err(second_error) => {
                        let (native_error, lx_error) = if first == PluginKind::Native {
                            (first_error, second_error)
                        } else {
                            (second_error, first_error)
                        };
                        Err(format!(
                            "[plugin-kind:auto] 插件类型自动识别失败，请手动选择普通插件或 LX 音源。\n普通插件：{native_error}\nLX 音源：{lx_error}"
                        ))
                    }
                },
            }
        }
        other => Err(format!("Unsupported plugin kind: {other}")),
    }
}

/// A reload entry that has been parsed and validated, but not yet executed.
#[derive(Clone)]
struct PendingPlugin {
    registry: Arc<plugin_lifecycle::Owner>,
    lease: Option<plugin_lifecycle::Lease>,
    network: baka_plugin_host::lx_network::LxNetwork,
    id: String,
    requested_kind: String,
    source: String,
    src_url: String,
    variables: String,
    storage_root: Option<String>,
    snapshot: Option<String>,
}

struct LoadedPlugin {
    id: String,
    host: Arc<RegisteredPlugin>,
    /// `module.exports.platform` for native plugins. `None` for LX sources,
    /// whose display name comes from the adapter's own catalog instead.
    native_name: Option<serde_json::Value>,
    metadata: serde_json::Value,
    elapsed_ms: f64,
}

/// Outcome of one parallel loading stage.
struct LoadStage {
    workers: usize,
    wall_ms: f64,
    results: Vec<Result<LoadedPlugin, String>>,
}

/// Bound parallel initialization to avoid creating one runtime per input at once.
fn load_worker_count(plugins: usize) -> usize {
    std::thread::available_parallelism()
        .map(|count| count.get())
        .unwrap_or(1)
        .min(4)
        .min(plugins)
}

fn load_pending(
    rt: &tokio::runtime::Runtime,
    plugin: &PendingPlugin,
    lazy: bool,
) -> Result<LoadedPlugin, String> {
    let started = std::time::Instant::now();
    let lease = plugin
        .lease
        .clone()
        .map(Ok)
        .unwrap_or_else(|| plugin.registry.capture())?;
    if lazy && let Some(mut metadata) = lazy_plugin::cached_metadata(plugin) {
        let kind = if metadata["kind"] == "lx" {
            PluginKind::Lx
        } else {
            PluginKind::Native
        };
        let native_name = (kind != PluginKind::Lx).then(|| metadata["platform"].clone());
        metadata["_lazySnapshot"] = serde_json::json!(plugin.snapshot);
        return Ok(LoadedPlugin {
            id: plugin.id.clone(),
            host: RegisteredPlugin::deferred(plugin.clone(), metadata.clone(), lease.clone()),
            native_name,
            metadata,
            elapsed_ms: started.elapsed().as_secs_f64() * 1000.,
        });
    }
    let (host, kind) = load_host(
        rt,
        &plugin.id,
        &plugin.requested_kind,
        &plugin.source,
        &plugin.src_url,
        &plugin.variables,
        plugin.network.clone(),
        &lease,
    )?;
    if let Some(root) = &plugin.storage_root {
        rt.block_on(host.configure_storage(std::path::Path::new(root)))
            .map_err(|e| e.to_string())?;
    }
    let mut metadata = host_metadata(rt, &host, &plugin.id, &plugin.src_url)?;
    metadata["_lazySnapshot"] = serde_json::json!(lazy_plugin::snapshot(plugin, &metadata));
    let host = RegisteredPlugin::ready(host, metadata.clone(), plugin.clone(), lease);
    let native_name = (kind != PluginKind::Lx).then(|| metadata["platform"].clone());
    Ok(LoadedPlugin {
        id: plugin.id.clone(),
        host,
        native_name,
        metadata,
        elapsed_ms: started.elapsed().as_secs_f64() * 1000.,
    })
}

/// Instantiate every plugin, in parallel when there is more than one.
///
/// Each [`PluginHost`] owns its own QuickJS runtime and context, so hosts share
/// no state while loading; the only shared resource is the tokio runtime, which
/// already serves concurrent `block_on` calls from the FFI threads that call
/// `baka_call`. Results keep their input order, so the caller's error and
/// duplicate-platform checks report exactly what the former sequential loop
/// reported.
fn load_all(rt: &tokio::runtime::Runtime, pending: Vec<PendingPlugin>, lazy: bool) -> LoadStage {
    let started = std::time::Instant::now();
    let count = pending.len();
    let workers = load_worker_count(count);

    let results = if workers < 2 {
        pending
            .iter()
            .map(|plugin| load_pending(rt, plugin, lazy))
            .collect()
    } else {
        let queue = Mutex::new(pending.into_iter().enumerate());
        let slots: Vec<Mutex<Option<Result<LoadedPlugin, String>>>> =
            (0..count).map(|_| Mutex::new(None)).collect();
        std::thread::scope(|scope| {
            for _ in 0..workers {
                scope.spawn(|| {
                    loop {
                        let next = {
                            let mut queue = queue.lock().unwrap_or_else(|p| p.into_inner());
                            queue.next()
                        };
                        let Some((index, plugin)) = next else { break };
                        let outcome = load_pending(rt, &plugin, lazy);
                        *slots[index].lock().unwrap_or_else(|p| p.into_inner()) = Some(outcome);
                    }
                });
            }
        });
        slots
            .into_iter()
            .map(|slot| {
                slot.into_inner()
                    .unwrap_or_else(|p| p.into_inner())
                    .unwrap_or_else(|| Err("plugin load did not run".into()))
            })
            .collect()
    };

    LoadStage {
        workers,
        wall_ms: started.elapsed().as_secs_f64() * 1000.,
        results,
    }
}

/// Create an engine from an optional JSON source map. Production starts with
/// `{}` and restores the user registry through `baka_restore_plugins`.
///
/// # Safety
/// `sources_json` must be a valid NUL-terminated UTF-8 string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_engine_new(sources_json: *const c_char) -> *mut BakaEngine {
    match std::panic::catch_unwind(AssertUnwindSafe(|| unsafe {
        engine_new_impl(sources_json)
    })) {
        Ok(Ok(engine)) => engine,
        Ok(Err(e)) => {
            set_last_error(e);
            std::ptr::null_mut()
        }
        Err(panic) => {
            set_last_error(format!("host panic: {panic:?}"));
            std::ptr::null_mut()
        }
    }
}

unsafe fn engine_new_impl(sources_json: *const c_char) -> Result<*mut BakaEngine, String> {
    let started = std::time::Instant::now();
    let sources_json = if sources_json.is_null() {
        return Err("sources_json is null".into());
    } else {
        unsafe { CStr::from_ptr(sources_json) }
            .to_string_lossy()
            .into_owned()
    };
    let sources: HashMap<String, String> =
        serde_json::from_str(&sources_json).map_err(|e| format!("bad sources_json: {e}"))?;

    let rt = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .map_err(|e| format!("tokio runtime: {e}"))?;

    let network = baka_plugin_host::lx_network::LxNetwork::default();
    let plugin_lifecycle = Arc::new(plugin_lifecycle::Owner::default());
    let mut hosts = HashMap::new();
    for (id, source) in &sources {
        let source = PendingPlugin {
            registry: plugin_lifecycle.clone(),
            lease: None,
            network: network.clone(),
            id: id.clone(),
            requested_kind: "native".into(),
            source: source.clone(),
            src_url: "".into(),
            variables: "{}".into(),
            storage_root: None,
            snapshot: None,
        };
        let loaded = load_pending(&rt, &source, false)?;
        hosts.insert(id.clone(), loaded.host);
    }

    let mut order: Vec<_> = hosts.keys().cloned().collect();
    order.sort();
    let engine = Box::new(BakaEngine {
        plugin_lifecycle,
        local_library: Mutex::new(local_library::Owner::default()),
        lx_network: network,
        queue: Mutex::new(workspace_queues::Queues::default()),
        listening: Mutex::new(playback_stats::Listening::default()),
        playback: playback::Playback::default(),
        catalog: Mutex::new(Vec::new()),
        playlist_sync: Mutex::default(),
        download_tasks: Mutex::default(),
        media_proxy: tokio::sync::OnceCell::new(),
        rt: Arc::new(rt),
        hosts: Mutex::new(hosts),
        order: Mutex::new(order),
        operation: Mutex::new(()),
        startup: Mutex::new(StartupProfile {
            engine_new_ms: started.elapsed().as_secs_f64() * 1000.,
            ..StartupProfile::default()
        }),
    });
    Ok(Box::into_raw(engine))
}

/// # Safety
/// `engine` must have been returned by `baka_engine_new` and not freed before.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_engine_free(engine: *mut BakaEngine) {
    if !engine.is_null() {
        drop(unsafe { Box::from_raw(engine) });
    }
}

/// JSON array of the platform ids the engine loaded, e.g. `["wy","qq",...]`.
///
/// # Safety
/// `engine` must be a live engine pointer.
#[cfg(test)]
unsafe fn baka_platforms(engine: *mut BakaEngine) -> *mut c_char {
    match std::panic::catch_unwind(AssertUnwindSafe(|| unsafe { platforms_impl(engine) })) {
        Ok(Ok(s)) => s,
        Ok(Err(e)) => {
            set_last_error(e);
            std::ptr::null_mut()
        }
        Err(panic) => {
            set_last_error(format!("host panic: {panic:?}"));
            std::ptr::null_mut()
        }
    }
}

#[cfg(test)]
unsafe fn platforms_impl(engine: *mut BakaEngine) -> Result<*mut c_char, String> {
    let engine = if engine.is_null() {
        return Err("engine is null".into());
    } else {
        unsafe { &*engine }
    };
    let ids = engine
        .order
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .clone();
    let json = serde_json::to_string(&ids).map_err(|e| e.to_string())?;
    to_c_string(json)
}

/// Metadata for every running plugin. The script is the authority for its
/// display platform/version/srcUrl; srcUrl falls back to the URL used by the
/// loader because a few otherwise-valid plugins omit that optional field.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_plugin_catalog(engine: *mut BakaEngine) -> *mut c_char {
    match std::panic::catch_unwind(AssertUnwindSafe(|| {
        let engine_ref = unsafe { engine.as_ref() }.ok_or("engine is null".to_string())?;
        let _operation = engine_ref
            .operation
            .lock()
            .unwrap_or_else(|p| p.into_inner());
        unsafe { catalog_impl(engine) }
    })) {
        Ok(Ok(s)) => s,
        Ok(Err(e)) => {
            set_last_error(e);
            std::ptr::null_mut()
        }
        Err(panic) => {
            set_last_error(format!("host panic: {panic:?}"));
            std::ptr::null_mut()
        }
    }
}

// Validate the complete catalog before publishing a replacement registry.
fn host_metadata(
    rt: &tokio::runtime::Runtime,
    host: &PluginHost,
    id: &str,
    src_url: &str,
) -> Result<serde_json::Value, String> {
    let mut metadata = rt.block_on(host.eval_json(
        "(() => { const p = module.exports; if (!p || (typeof p !== 'object' && typeof p !== 'function')) throw new Error('Plugin exports are missing'); const m = p.manifest && p.manifest.apiVersion === 2 ? p.manifest : null; return { apiVersion:m ? 2 : 1, providerId:m ? m.id : p.platform, displayName:m ? m.name : (p.name || p.platform), manifest:m, capabilities:m ? m.capabilities : [], platform:p.platform, version:p.version || '', author:p.author || '', description:p.description || '', hints:p.hints || {}, kind:p.kind || 'native', sources:p.sources || {}, supportedSearchType:p.supportedSearchType ?? null, supportedQualities:p.supportedQualities || [], userVariables:p.userVariables || [], methods:Object.keys(p).filter(k => typeof p[k] === 'function') }; })()"
    )).map_err(|e| format!("catalog for {id}: {e}"))?;
    metadata["id"] = serde_json::json!(id);
    metadata["hints"] = music_input::normalize_hints(&metadata["hints"]);
    metadata["srcUrl"] = serde_json::json!(src_url);
    Ok(metadata)
}

unsafe fn catalog_impl(engine: *mut BakaEngine) -> Result<*mut c_char, String> {
    let engine = if engine.is_null() {
        return Err("engine is null".into());
    } else {
        unsafe { &*engine }
    };
    let hosts = engine
        .hosts
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .clone();
    let mut catalog = Vec::new();
    let ids = engine
        .order
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .clone();
    for id in &ids {
        let host = &hosts[id];
        let metadata = host.metadata.clone();
        catalog.push(metadata);
    }
    *engine.catalog.lock().unwrap_or_else(|p| p.into_inner()) = catalog.clone();
    to_c_string(serde_json::to_string(&catalog).map_err(|e| e.to_string())?)
}

/// Atomically replace one or more running plugin contexts with source text
/// fetched by Dart. Input shape:
/// `[{"platform":"wy","srcUrl":"https://.../wy.js","source":"..."}]`.
/// Dart persists source text, variables and enabled state. This endpoint receives
/// the complete enabled registry; an empty array removes all running plugins.
// Eager loading is a test oracle, not part of the shipped FFI surface.
#[cfg(test)]
unsafe fn baka_reload_plugins(engine: *mut BakaEngine, plugins_json: *const c_char) -> *mut c_char {
    match std::panic::catch_unwind(AssertUnwindSafe(|| unsafe {
        reload_plugins_impl(engine, plugins_json, false)
    })) {
        Ok(Ok(s)) => s,
        Ok(Err(e)) => {
            set_last_error(e);
            std::ptr::null_mut()
        }
        Err(panic) => {
            set_last_error(format!("host panic: {panic:?}"));
            std::ptr::null_mut()
        }
    }
}

/// Restore validated catalog snapshots without executing matching scripts.
/// Missing, stale or corrupt snapshots use the normal validated loader.
/// `{plugins:[...], activation:{import?, toggle?, legacySelectedLx?}}` accepts
/// the complete installed registry and returns `{plugins, catalog}` with LX
/// activation normalized. Legacy array input still returns an enabled catalog.
/// # Safety
/// `engine` must be live; `plugins_json` must be NUL-terminated UTF-8 JSON.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_restore_plugins(
    engine: *mut BakaEngine,
    plugins_json: *const c_char,
) -> *mut c_char {
    match std::panic::catch_unwind(AssertUnwindSafe(|| unsafe {
        reload_plugins_impl(engine, plugins_json, true)
    })) {
        Ok(Ok(value)) => value,
        Ok(Err(error)) => {
            set_last_error(error);
            std::ptr::null_mut()
        }
        Err(error) => {
            set_last_error(format!("host panic: {error:?}"));
            std::ptr::null_mut()
        }
    }
}

/// Reserve the platform dispatch permit before waiting for the registry lock.
/// Admission and lease capture share the policy lock; never adopt a newer epoch.
fn plugin_registry_lease(
    engine: &BakaEngine,
    input: &serde_json::Value,
) -> Result<plugin_lifecycle::Lease, String> {
    let permit = input
        .get("workspacePermit")
        .map(|value| serde_json::from_value::<baka_core::workspace::Permit>(value.clone()))
        .transpose()
        .map_err(|_| "workspace_plugin_permit_invalid")?;
    let request = engine.lx_network.workspace.admit_platform(
        baka_core::workspace::NetworkCapability::Plugin,
        permit.as_ref(),
    )?;
    request
        .guard()
        .publish(|| engine.plugin_lifecycle.capture())
}

unsafe fn reload_plugins_impl(
    engine: *mut BakaEngine,
    plugins_json: *const c_char,
    lazy: bool,
) -> Result<*mut c_char, String> {
    let reload_started = std::time::Instant::now();
    let engine = if engine.is_null() {
        return Err("engine is null".into());
    } else {
        unsafe { &*engine }
    };
    let raw = unsafe { read_str(plugins_json, "plugins_json")? };
    let plugins = serde_json::from_str::<serde_json::Value>(&raw)
        .map_err(|e| format!("bad plugins_json: {e}"))?;
    let lease = plugin_registry_lease(engine, &plugins)?;
    let _operation = engine.operation.lock().unwrap_or_else(|p| p.into_inner());
    let installed: HashMap<_, _> = engine
        .hosts
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .iter()
        .map(|(id, slot)| (id.clone(), slot.metadata.clone()))
        .collect();
    // Array input retains the enabled-registry ABI. Production sends the full
    // persisted registry plus an activation intent; Rust owns LX exclusivity.
    let mut update = if plugins.is_object() {
        Some(plugin_activation::RegistryUpdate::new(&plugins)?)
    } else {
        None
    };
    let entries = update.as_ref().map(|update| update.load_entries());
    let plugins = entries
        .as_ref()
        .or_else(|| plugins.as_array())
        .ok_or_else(|| "plugins_json must be an array or registry update".to_string())?;

    // A disabled import is validated too, but never occupies an enabled slot.
    if plugins.len() > if update.is_some() { 65 } else { 64 } {
        return Err("At most 64 enabled plugins are supported".into());
    }

    // Parse and validate everything before any JavaScript runs: the loading
    // stage below only touches input already known to be well formed.
    let mut pending = Vec::with_capacity(plugins.len());
    for plugin in plugins {
        let object = plugin
            .as_object()
            .ok_or_else(|| "plugin reload entry must be an object".to_string())?;
        let id = object
            .get("platform")
            .and_then(serde_json::Value::as_str)
            .ok_or_else(|| "plugin reload entry is missing platform".to_string())?;
        let file = object
            .get("kind")
            .and_then(serde_json::Value::as_str)
            .unwrap_or("native");
        let src_url = object
            .get("srcUrl")
            .and_then(serde_json::Value::as_str)
            .unwrap_or("");
        let source = object
            .get("source")
            .and_then(serde_json::Value::as_str)
            .filter(|source| !source.is_empty())
            .ok_or_else(|| format!("plugin `{id}` has empty source"))?;
        if pending
            .iter()
            .any(|existing: &PendingPlugin| existing.id == id)
        {
            return Err(format!("platform `{id}` appears more than once"));
        }
        if source.len() > 5 * 1024 * 1024 {
            return Err("Plugin exceeds 5 MB".into());
        }
        if !matches!(file, "auto" | "native" | "lx") {
            return Err(format!("Unsupported plugin kind: {file}"));
        }
        let variables = object
            .get("variables")
            .and_then(serde_json::Value::as_str)
            .unwrap_or("{}");
        if !serde_json::from_str::<serde_json::Value>(variables)
            .map_err(|e| e.to_string())?
            .is_object()
        {
            return Err("Plugin variables must be an object".into());
        }
        pending.push(PendingPlugin {
            registry: engine.plugin_lifecycle.clone(),
            lease: Some(lease.clone()),
            network: engine.lx_network.clone(),
            id: id.to_string(),
            requested_kind: file.to_string(),
            source: source.to_string(),
            src_url: src_url.to_string(),
            storage_root: object
                .get("storageRoot")
                .and_then(serde_json::Value::as_str)
                .map(str::to_owned),
            snapshot: object
                .get("lazySnapshot")
                .and_then(serde_json::Value::as_str)
                .map(str::to_owned),
            variables: object
                .get("variables")
                .and_then(serde_json::Value::as_str)
                .unwrap_or("{}")
                .to_string(),
        });
    }

    let stage = load_all(&engine.rt, pending, lazy);
    let mut loaded = Vec::with_capacity(stage.results.len());
    let mut native_names = std::collections::HashSet::new();
    // Preserve input-order error precedence, including duplicate platforms.
    for outcome in stage.results {
        let plugin = outcome?;
        if let Some(previous) = installed.get(&plugin.id) {
            plugin_activation::validate_provider_identity(previous, &plugin.metadata)?;
        }
        if let Some(update) = &mut update {
            update.validate_metadata(&plugin.id, &plugin.metadata)?;
            update.remember_metadata(&plugin.id, &plugin.metadata);
        }
        if update
            .as_ref()
            .is_none_or(|update| update.is_enabled(&plugin.id))
            && let Some(name) = &plugin.native_name
            && !native_names.insert(name.to_string())
        {
            return Err(format!("Duplicate native plugin platform: {name}"));
        }
        loaded.push(plugin);
    }
    if let Some(update) = &mut update {
        // Runtime kind detection is authoritative, including minified scripts.
        update.normalize();
        loaded.retain(|plugin| update.is_enabled(&plugin.id));
    }
    if loaded.len() > 64 {
        return Err("At most 64 enabled plugins are supported".into());
    }
    let mut replacements = Vec::with_capacity(loaded.len());
    let mut timings = Vec::with_capacity(loaded.len());
    let mut plugin_sum_ms = 0.0;
    let mut catalog = Vec::with_capacity(loaded.len());
    for plugin in loaded {
        let LoadedPlugin {
            id,
            host,
            metadata,
            elapsed_ms,
            ..
        } = plugin;
        catalog.push(metadata);
        plugin_sum_ms += elapsed_ms;
        timings.push((id.clone(), elapsed_ms));
        replacements.push((id, host));
    }

    let catalog_json = match update {
        Some(update) => serde_json::json!({"plugins":update.plugins,"catalog":catalog}).to_string(),
        None => serde_json::to_string(&catalog).map_err(|e| e.to_string())?,
    };
    let order = replacements.iter().map(|(id, _)| id.clone()).collect();
    lease.publish(|| {
        {
            let mut hosts = engine
                .hosts
                .lock()
                .unwrap_or_else(|poisoned| poisoned.into_inner());
            hosts.clear();
            for (id, host) in replacements {
                hosts.insert(id, host);
            }
        }
        *engine.order.lock().unwrap_or_else(|p| p.into_inner()) = order;
        *engine.catalog.lock().unwrap_or_else(|p| p.into_inner()) = catalog;
        Ok(())
    })?;
    engine.playback.invalidate();
    let engine_new_ms = engine
        .startup
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .engine_new_ms;
    record_startup(
        engine,
        StartupProfile {
            engine_new_ms,
            plugin_load_ms: stage.wall_ms,
            plugin_sum_ms,
            reload_ms: reload_started.elapsed().as_secs_f64() * 1000.,
            workers: stage.workers,
            plugins: timings,
        },
    );
    to_c_string(catalog_json)
}

/// Reorder the enabled registry without reinitializing plugin contexts.
/// # Safety
/// `engine` is live; `ids_json` is a NUL-terminated JSON array of IDs.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_reorder_plugins(
    engine: *mut BakaEngine,
    ids_json: *const c_char,
) -> *mut c_char {
    let result = std::panic::catch_unwind(AssertUnwindSafe(|| -> Result<*mut c_char, String> {
        let engine_ref = unsafe { engine.as_ref() }.ok_or("engine is null")?;
        let input: serde_json::Value =
            serde_json::from_str(&unsafe { read_str(ids_json, "ids_json")? })
                .map_err(|e| e.to_string())?;
        let lease = plugin_registry_lease(engine_ref, &input)?;
        let _operation = engine_ref
            .operation
            .lock()
            .unwrap_or_else(|p| p.into_inner());
        let ids: Vec<String> = serde_json::from_value(input.get("ids").unwrap_or(&input).clone())
            .map_err(|e| e.to_string())?;
        let hosts = engine_ref.hosts.lock().unwrap_or_else(|p| p.into_inner());
        let unique: std::collections::HashSet<_> = ids.iter().collect();
        if ids.len() != hosts.len()
            || unique.len() != ids.len()
            || ids.iter().any(|id| !hosts.contains_key(id))
        {
            return Err("Order must contain each enabled plugin exactly once".into());
        }
        drop(hosts);
        lease.publish(|| {
            *engine_ref.order.lock().unwrap_or_else(|p| p.into_inner()) = ids;
            Ok(())
        })?;
        engine_ref.playback.invalidate();
        unsafe { catalog_impl(engine) }
    }));
    match result {
        Ok(Ok(value)) => value,
        Ok(Err(error)) => {
            set_last_error(error);
            std::ptr::null_mut()
        }
        Err(error) => {
            set_last_error(format!("host panic: {error:?}"));
            std::ptr::null_mut()
        }
    }
}

/// Call an entry point on one platform's plugin.
///
/// `args_json` is a JSON array of arguments, the result is the entry's return
/// value as JSON (`null` included — the plugin may legitimately return null).
///
/// # Safety
/// `engine`, `platform`, `entry`, `args_json` must be valid NUL-terminated
/// UTF-8 strings (or null where marked optional); the result is freed with
/// `baka_string_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_call(
    engine: *mut BakaEngine,
    platform: *const c_char,
    entry: *const c_char,
    args_json: *const c_char,
) -> *mut c_char {
    match std::panic::catch_unwind(AssertUnwindSafe(|| unsafe {
        call_impl(engine, platform, entry, args_json)
    })) {
        Ok(Ok(s)) => s,
        Ok(Err(e)) => {
            set_last_error(e);
            std::ptr::null_mut()
        }
        Err(panic) => {
            set_last_error(format!("host panic: {panic:?}"));
            std::ptr::null_mut()
        }
    }
}

unsafe fn call_impl(
    engine: *mut BakaEngine,
    platform: *const c_char,
    entry: *const c_char,
    args_json: *const c_char,
) -> Result<*mut c_char, String> {
    let engine = if engine.is_null() {
        return Err("engine is null".into());
    } else {
        unsafe { &*engine }
    };
    let platform = unsafe { read_str(platform, "platform")? };
    let entry = unsafe { read_str(entry, "entry")? };
    let args_json = unsafe { read_str(args_json, "args_json")? };
    let (args, plugin_permit) = plugin_call::decode(&platform, &args_json)?;

    if entry == "__discoveryTags" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("discovery_invalid_envelope".into());
        }
        return to_c_string(discovery::normalize(&args[0])?.to_string());
    }

    if matches!(
        entry.as_str(),
        "__playlistSyncBegin" | "__playlistSyncCommit" | "__playlistSyncCancel"
    ) {
        if !platform.is_empty() || args.len() != 1 {
            return Err("playlist_sync_invalid_envelope".into());
        }
        let value = match entry.as_str() {
            "__playlistSyncBegin" => playlist_sync::begin(engine, args[0].clone())?,
            "__playlistSyncCommit" => playlist_sync::commit(engine, args[0].clone())?,
            _ => playlist_sync::cancel(
                engine,
                args[0].as_str().ok_or("playlist_sync_invalid_session")?,
            ),
        };
        return to_c_string(value.to_string());
    }

    if entry == "__playlistSyncPlan" {
        let result = baka_core::playlist_sync::plan(args.first().ok_or("Missing sync plan")?)?;
        return to_c_string(result.to_string());
    }

    // Policy and native plugin transports share engine-scoped admission.
    // Other media/Dart transports still require independent integration.
    if entry == "__workspace" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("workspace_invalid_envelope".into());
        }
        // Only the native playback owner may choose a stream chain. Do not
        // expose raw descriptors before installed-source acknowledgement exists.
        if args[0]["command"]["transition"]["type"] == "continueStream" {
            return Err("workspace_current_stream_requires_installed_playback".into());
        }
        // Raw task descriptors remain internal until the native download owner
        // can confirm the actual task generation and installed playback chain.
        if args[0]["command"]["transition"]["type"] == "continueTasks" {
            return Err("workspace_current_tasks_requires_native_owner".into());
        }
        let envelope = args[0].clone();
        let result = if envelope["command"]["transition"]["type"] == "continueCurrent" {
            engine.playback.continue_current(engine, envelope)?
        } else {
            engine
                .lx_network
                .workspace
                .command_observe(envelope, |guard| engine.apply_plugin_policy(guard))?
        };
        return to_c_string(result.to_string());
    }

    if entry == "__workspaceUpgradeNotice" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("upgrade_notice_invalid_envelope".into());
        }
        return to_c_string(upgrade_notice::command(args[0].clone())?.to_string());
    }

    if entry == "__cloudBackupCommit" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("cloud_backup_invalid_envelope".into());
        }
        return to_c_string(cloud_backup::command(engine, args[0].clone())?.to_string());
    }

    if entry == "__hpxSettings" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("hpx_invalid_envelope".into());
        }
        return to_c_string(hpx::command(args[0].clone())?.to_string());
    }

    if entry == "__webdav" {
        if !platform.is_empty() {
            return Err("webdav_invalid_envelope".into());
        }
        return to_c_string(webdav::command(engine, &args)?.to_string());
    }

    if entry == "__workspaceDownloadTask" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("workspace_download_invalid_envelope".into());
        }
        let result = engine
            .download_tasks
            .lock()
            .map_err(|_| "workspace_download_owner_poisoned")?
            .command(&engine.lx_network.workspace, args[0].clone())?;
        return to_c_string(result.to_string());
    }

    if entry == "__releaseAppleLocalPlayback" {
        if !platform.is_empty() || args.len() != 1 || !args[0].is_string() {
            return Err("apple_local_playback_invalid_lease".into());
        }
        if let Some(proxy) = engine.media_proxy.get() {
            proxy.release_apple_local_playback(args[0].as_str().unwrap());
        }
        return to_c_string("null".into());
    }

    if entry == "__appleLocalPlayback" {
        if !platform.is_empty()
            || args.len() != 1
            || args[0]["url"]
                .as_str()
                .and_then(|raw| reqwest::Url::parse(raw).ok())
                .is_none_or(|url| url.scheme() != "file")
        {
            return Err("apple_local_playback_invalid_source".into());
        }
        let source = engine.rt.block_on(async {
            let proxy = engine
                .media_proxy
                .get_or_try_init(baka_proxy::MediaProxy::start)
                .await?;
            proxy.prepare_apple_local_playback(args[0].clone()).await
        })?;
        return to_c_string(source.to_string());
    }

    if entry == "__localLibrary" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("local_library_invalid_envelope".into());
        }
        let result = engine
            .local_library
            .lock()
            .map_err(|_| "local_library_owner_poisoned")?
            .command(args[0].clone())?;
        return to_c_string(result.to_string());
    }

    if entry == "__startupProfile" {
        let mut profile = engine
            .startup
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .to_json();
        let hosts = engine
            .hosts
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .clone();
        profile["runtimeStates"] = serde_json::json!(
            hosts
                .iter()
                .map(|(id, slot)| (id.clone(), slot.state()))
                .collect::<HashMap<_, _>>()
        );
        return to_c_string(profile.to_string());
    }
    if entry == "__playbackBegin" {
        return to_c_string(engine.playback.begin().to_string());
    }
    if entry == "__playbackToken" {
        return to_c_string(engine.playback.subscribe().borrow().to_string());
    }
    if entry == "__playbackInstalled" || entry == "__playbackReleased" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("playback_installation_invalid_envelope".into());
        }
        let result = if entry == "__playbackInstalled" {
            engine.playback.acknowledge_installation(&args[0])?
        } else {
            engine.playback.release_installation(&args[0])?
        };
        return to_c_string(result.to_string());
    }
    if entry == "__playbackProgress" {
        return to_c_string(
            playback::progress(engine, args.first().ok_or("missing progress")?).to_string(),
        );
    }
    if entry == "__playbackQueue" {
        let input = args.first().ok_or("missing queue command")?;
        let value = engine.lx_network.workspace.local_effect(|online_allowed| {
            engine
                .queue
                .lock()
                .unwrap_or_else(|p| p.into_inner())
                .command_checked(input, online_allowed)
        })?;
        return to_c_string(value.to_string());
    }
    if entry == "__playbackListening" {
        return to_c_string(
            engine
                .listening
                .lock()
                .unwrap_or_else(|p| p.into_inner())
                .event(args.first().ok_or("missing listening event")?)?
                .to_string(),
        );
    }
    if entry == "__playbackResolve" {
        return to_c_string(
            engine
                .rt
                .block_on(playback::resolve(engine, &args))?
                .to_string(),
        );
    }

    if entry == "__lxUpdates" {
        return to_c_string(
            engine
                .rt
                .block_on(lx_updates::collect(engine, &args))?
                .to_string(),
        );
    }
    if entry == "__lxNetwork" {
        let config = args.first().ok_or("Missing LX network settings")?;
        let permit = config
            .get("workspacePermit")
            .cloned()
            .map(serde_json::from_value::<baka_core::workspace::Permit>)
            .transpose()
            .map_err(|_| "workspace_invalid_permit")?;
        let request = engine.lx_network.workspace.admit_platform(
            baka_core::workspace::NetworkCapability::Plugin,
            permit.as_ref(),
        )?;
        request.guard().publish(|| {
            engine
                .lx_network
                .configure(config["proxyUrl"].as_str(), config["probeMedia"] == true)
        })?;
        engine.playback.invalidate();
        return to_c_string("null".into());
    }
    // Metadata probes do not execute plugins or hold up music/lyric requests.
    if entry == "__musicIdentity" {
        return to_c_string(
            music_identity::metadata(args.first().unwrap_or(&serde_json::Value::Null)).to_string(),
        );
    }
    if entry == "__pluginSourceFetch" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("plugin_source_invalid_envelope".into());
        }
        return to_c_string(
            plugin_source_request::command(&engine.rt, &engine.lx_network.workspace, &args)?
                .to_string(),
        );
    }
    if entry == "__artworkFetch" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("artwork_invalid_envelope".into());
        }
        return to_c_string(
            artwork_request::command(&engine.rt, &engine.lx_network.workspace, &args)?.to_string(),
        );
    }
    if entry == "__downloadPostprocess" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("download_postprocess_invalid_envelope".into());
        }
        return download_postprocess::command(engine, &args[0]);
    }
    if entry == "__downloadSource" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("workspace_download_invalid_envelope".into());
        }
        return download_source::command(engine, &args[0]);
    }
    if entry == "__audioDownload" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("workspace_download_invalid_envelope".into());
        }
        let request = &args[0];
        let task = if request["operation"] == "start" || request["operation"] == "transcode" {
            let lease = request["taskLease"]
                .as_str()
                .ok_or("workspace_download_invalid_lease")?;
            if request["operation"] == "start" {
                Some(
                    engine
                        .download_tasks
                        .lock()
                        .map_err(|_| "workspace_download_owner_poisoned")?
                        .claim_transfer(lease)?,
                )
            } else if lease.is_empty() {
                Some(
                    engine
                        .lx_network
                        .workspace
                        .admit_platform(baka_core::workspace::NetworkCapability::Download, None)?
                        .guard(),
                )
            } else {
                Some(
                    engine
                        .download_tasks
                        .lock()
                        .map_err(|_| "workspace_download_owner_poisoned")?
                        .guard(lease)?,
                )
            }
        } else {
            None
        };
        return to_c_string(
            audio_download::command(&engine.rt, request, task.as_ref())?.to_string(),
        );
    }
    if entry == "__mvDownload" {
        let task = match args.first().and_then(|request| request.get("taskLease")) {
            Some(serde_json::Value::String(lease)) => {
                if !platform.is_empty() || args.len() != 1 || args[0]["operation"] != "start" {
                    return Err("workspace_download_invalid_envelope".into());
                }
                Some(
                    engine
                        .download_tasks
                        .lock()
                        .map_err(|_| "workspace_download_owner_poisoned")?
                        .claim_mv(lease)?,
                )
            }
            Some(_) => return Err("workspace_download_invalid_lease".into()),
            None => None,
        };
        return to_c_string(
            video_download::command_with_task(
                &engine.rt,
                &engine.lx_network.workspace,
                &args,
                task.as_ref(),
            )?
            .to_string(),
        );
    }
    if entry == "__mvProbeSize" {
        let result = engine.rt.block_on(video_request::probe_size(
            &args,
            &engine.lx_network.workspace,
        ))?;
        return to_c_string(result.to_string());
    }

    if entry == "__musicShare" && platform.is_empty() {
        let result = engine.rt.block_on(music_identity::resolve_share(
            None,
            args.first().unwrap_or(&serde_json::Value::Null),
        ));
        return to_c_string(result.to_string());
    }
    plugin_call::call(engine, &platform, &entry, &args, plugin_permit.as_ref())
}

/// # Safety
/// `s` must have been returned by one of the baka_* functions returning a
/// string. Calling it on anything else is undefined behavior.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_string_free(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}

/// Last error on the calling OS thread. Owned result, free with `baka_string_free`.
#[unsafe(no_mangle)]
pub extern "C" fn baka_last_error() -> *mut c_char {
    match to_c_string(take_last_error()) {
        Ok(s) => s,
        Err(_) => std::ptr::null_mut(),
    }
}

unsafe fn read_str(ptr: *const c_char, name: &str) -> Result<String, String> {
    if ptr.is_null() {
        return Err(format!("{name} is null"));
    }
    Ok(unsafe { CStr::from_ptr(ptr) }
        .to_string_lossy()
        .into_owned())
}

fn to_c_string(s: String) -> Result<*mut c_char, String> {
    CString::new(s)
        .map(CString::into_raw)
        .map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn download_directory_checks_and_probe_cleanup() {
        assert!(prepare_download_directory("").is_err());
        assert!(prepare_download_directory("relative/Music").is_err());
        let root = std::env::temp_dir().join(format!("baka-directory-test-{}", std::process::id()));
        let directory = root.join("Music").join("BakaMusic");
        let path = directory.to_str().unwrap();
        assert_eq!(prepare_download_directory(path).unwrap(), path);
        assert_eq!(std::fs::read_dir(&directory).unwrap().count(), 0);
        let occupied = root.join("file");
        std::fs::write(&occupied, b"keep").unwrap();
        assert!(prepare_download_directory(occupied.to_str().unwrap()).is_err());
        assert_eq!(std::fs::read(occupied).unwrap(), b"keep");
        std::fs::remove_dir_all(root).unwrap();
    }
    fn json_result(ptr: *mut c_char) -> serde_json::Value {
        assert!(!ptr.is_null(), "{}", take_last_error());
        let value = unsafe { CString::from_raw(ptr) };
        serde_json::from_str(value.to_str().unwrap()).unwrap()
    }
    fn engine() -> *mut BakaEngine {
        let sources = CString::new("{}").unwrap();
        let engine = unsafe { baka_engine_new(sources.as_ptr()) };
        assert!(!engine.is_null(), "{}", take_last_error());
        engine
    }
    #[test]
    fn lazy_restore_routes_playback_without_loading_unrelated_plugins() {
        let engine = engine();
        let mut payload = serde_json::json!([
            {"platform":"test","kind":"native","source":"module.exports={platform:'Test',supportedQualities:['128k'],getMediaSource:async()=>({url:'https://example.test/audio.mp3'})}"},
            {"platform":"unused","kind":"native","source":"module.exports={platform:'Unused',search:async()=>[]}"}
        ]);
        let catalog = json_result(reload(engine, payload.clone()));
        for (index, entry) in payload.as_array_mut().unwrap().iter_mut().enumerate() {
            entry["lazySnapshot"] = catalog[index]["_lazySnapshot"].clone();
        }
        let input = CString::new(payload.to_string()).unwrap();
        json_result(unsafe { baka_restore_plugins(engine, input.as_ptr()) });
        json_result(unsafe { baka_plugin_catalog(engine) });
        let profile = call(engine, "", "__startupProfile", serde_json::json!([]));
        assert_eq!(profile["runtimeStates"]["test"]["state"], "pending");
        assert_eq!(profile["runtimeStates"]["unused"]["state"], "pending");
        let resolved = call(
            engine,
            "test",
            "__playbackResolve",
            serde_json::json!([{
                "platform":"test","track":{"id":"1","title":"One"},
                "preferred":"128k","fallback":false
            }]),
        );
        assert_eq!(resolved["source"]["url"], "https://example.test/audio.mp3");
        let profile = call(engine, "", "__startupProfile", serde_json::json!([]));
        assert_eq!(profile["runtimeStates"]["test"]["state"], "ready");
        assert_eq!(profile["runtimeStates"]["unused"]["state"], "pending");
        unsafe { baka_engine_free(engine) };
    }
    fn reload(engine: *mut BakaEngine, payload: serde_json::Value) -> *mut c_char {
        let permit = unsafe { &*engine }
            .lx_network
            .workspace
            .admit(baka_core::workspace::NetworkCapability::Plugin)
            .unwrap()
            .guard()
            .cache_scope();
        let payload = if permit.is_object() {
            serde_json::json!({"plugins":payload,"workspacePermit":permit})
        } else {
            payload
        };
        let input = CString::new(payload.to_string()).unwrap();
        unsafe { baka_reload_plugins(engine, input.as_ptr()) }
    }
    fn call(
        engine: *mut BakaEngine,
        id: &str,
        entry: &str,
        args: serde_json::Value,
    ) -> serde_json::Value {
        let permit = unsafe { &*engine }
            .lx_network
            .workspace
            .admit(baka_core::workspace::NetworkCapability::Plugin)
            .ok()
            .map(|request| request.guard().cache_scope())
            .filter(|value| value.is_object());
        let args = if !id.is_empty() && permit.is_some() {
            serde_json::json!({"args":args,"workspacePermit":permit})
        } else {
            args
        };
        let id = CString::new(id).unwrap();
        let entry = CString::new(entry).unwrap();
        let args = CString::new(args.to_string()).unwrap();
        json_result(unsafe { baka_call(engine, id.as_ptr(), entry.as_ptr(), args.as_ptr()) })
    }
    #[test]
    fn workspace_cancels_inflight_reload_without_installing_late_catalog() {
        let engine = engine();
        let workspace = |value: serde_json::Value| {
            call(
                engine,
                "",
                "__workspace",
                serde_json::json!([{"version":1,"command":value}]),
            )
        };
        workspace(serde_json::json!({"op":"restore","preferences":null}));
        let transition = |value: serde_json::Value| {
            let revision = workspace(serde_json::json!({"op":"snapshot"}))["revision"].clone();
            workspace(serde_json::json!({"op":"commit","revision":revision,"transition":value}));
        };
        transition(serde_json::json!({"type":"unlock","confirmed":true}));
        transition(serde_json::json!({"type":"switch","mode":"online"}));
        let catalog = json_result(reload(
            engine,
            serde_json::json!([
                {"platform":"keep","kind":"native","source":"module.exports={platform:'Keep',search:async()=>1}"}
            ]),
        ));
        let catalog = catalog.get("catalog").unwrap_or(&catalog).clone();
        let permit = unsafe { &*engine }
            .lx_network
            .workspace
            .admit(baka_core::workspace::NetworkCapability::Plugin)
            .unwrap()
            .guard()
            .cache_scope();
        let address = engine as usize;
        let worker = std::thread::spawn(move || {
            let payload = CString::new(serde_json::json!({"workspacePermit":permit,"plugins":[
                {"platform":"late","kind":"native","source":"console.log('loading'); module.exports={platform:'Late',search:async()=>2};setTimeout(()=>{},3600000)"}
            ]}).to_string()).unwrap();
            let result =
                unsafe { reload_plugins_impl(address as *mut BakaEngine, payload.as_ptr(), false) };
            assert!(result.is_err());
            result.err().unwrap()
        });
        let native = unsafe { &*engine };
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(5);
        while !native
            .plugin_lifecycle
            .observed_hosts()
            .iter()
            .any(|host| !host.logs().is_empty())
        {
            assert!(std::time::Instant::now() < deadline);
            std::thread::yield_now();
        }
        transition(serde_json::json!({"type":"switch","mode":"local"}));
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(5);
        while !worker.is_finished() {
            assert!(std::time::Instant::now() < deadline);
            std::thread::yield_now();
        }
        assert!(worker.join().unwrap().contains("plugin_host_stopped"));
        transition(serde_json::json!({"type":"switch","mode":"online"}));
        assert_eq!(json_result(unsafe { baka_plugin_catalog(engine) }), catalog);
        assert_eq!(call(engine, "keep", "search", serde_json::json!([])), 1);
        unsafe { baka_engine_free(engine) };
    }
    #[test]
    fn workspace_stops_registry_preserves_catalog_and_rebuilds_only_on_demand() {
        let engine = engine();
        let workspace = |value: serde_json::Value| {
            call(
                engine,
                "",
                "__workspace",
                serde_json::json!([{"version":1,"command":value}]),
            )
        };
        workspace(serde_json::json!({"op":"restore","preferences":null}));
        let transition = |value: serde_json::Value| {
            let revision = workspace(serde_json::json!({"op":"snapshot"}))["revision"].clone();
            workspace(serde_json::json!({"op":"commit","revision":revision,"transition":value}));
        };
        transition(serde_json::json!({"type":"unlock","confirmed":true}));
        transition(serde_json::json!({"type":"switch","mode":"online"}));
        let catalog = json_result(reload(
            engine,
            serde_json::json!([
                {"platform":"test","kind":"native","source":"let n=0;module.exports={platform:'Test',search:async()=>++n}"},
                {"platform":"other","kind":"native","source":"module.exports={platform:'Other',search:async()=>9}"}
            ]),
        ));
        let catalog = catalog.get("catalog").unwrap_or(&catalog).clone();
        assert_eq!(call(engine, "test", "search", serde_json::json!([])), 1);
        let native = unsafe { &*engine };
        let old = native.hosts.lock().unwrap()["test"].clone();
        let old_host = old.ready_host().unwrap();
        let permit = native
            .lx_network
            .workspace
            .admit(baka_core::workspace::NetworkCapability::Plugin)
            .unwrap()
            .guard()
            .cache_scope();
        transition(serde_json::json!({"type":"switch","mode":"local"}));
        assert_eq!(json_result(unsafe { baka_plugin_catalog(engine) }), catalog);
        assert_eq!(
            call(engine, "", "__startupProfile", serde_json::json!([]))["runtimeStates"]["test"]["state"],
            "stopped"
        );
        assert!(
            native
                .rt
                .block_on(old_host.call_entry("search", &[]))
                .is_err()
        );
        let payload = CString::new("[]").unwrap();
        assert!(unsafe { baka_restore_plugins(engine, payload.as_ptr()) }.is_null());
        assert_eq!(json_result(unsafe { baka_plugin_catalog(engine) }), catalog);
        transition(serde_json::json!({"type":"switch","mode":"online"}));
        let stale = CString::new(
            serde_json::json!({"workspacePermit":permit,"plugins":[
                {"platform":"late","kind":"native","source":"throw new Error('must not execute')"}
            ]})
            .to_string(),
        )
        .unwrap();
        assert!(unsafe { baka_restore_plugins(engine, stale.as_ptr()) }.is_null());
        assert_eq!(take_last_error(), "workspace_request_expired");
        let missing = CString::new("[]").unwrap();
        assert!(unsafe { baka_restore_plugins(engine, missing.as_ptr()) }.is_null());
        assert_eq!(take_last_error(), "workspace_permit_required");
        assert_eq!(json_result(unsafe { baka_plugin_catalog(engine) }), catalog);
        let states = call(engine, "", "__startupProfile", serde_json::json!([]));
        assert_eq!(states["runtimeStates"]["test"]["state"], "pending");
        assert_eq!(states["runtimeStates"]["other"]["state"], "pending");
        assert!(native.rt.block_on(old.get(native.rt.clone())).is_err());
        assert_eq!(call(engine, "test", "search", serde_json::json!([])), 1);
        assert_eq!(call(engine, "test", "search", serde_json::json!([])), 2);
        assert_eq!(
            call(engine, "", "__startupProfile", serde_json::json!([]))["runtimeStates"]["other"]["state"],
            "pending"
        );
        assert_eq!(json_result(unsafe { baka_plugin_catalog(engine) }), catalog);
        unsafe { baka_engine_free(engine) };
    }
    #[test]
    fn empty_install_replace_failure_rollback_remove() {
        let engine = engine();
        assert_eq!(
            json_result(unsafe { baka_platforms(engine) }),
            serde_json::json!([])
        );
        let plugin = serde_json::json!({"platform":"custom", "srcUrl":"https://example.test/arbitrary.js", "source":
            "module.exports={platform:'Custom Music',version:'1.2.3',search:async(q,p)=>({isEnd:true,data:[{id:42,title:q,page:p}]}),getMediaSource:async(t,q)=>({url:'https://example.test/'+t.id+'/'+q,headers:{Referer:'https://example.test'}})}"});
        let catalog = json_result(reload(engine, serde_json::json!([plugin])));
        assert_eq!(catalog[0]["platform"], "Custom Music");
        assert_eq!(catalog[0]["methods"][0], "search");
        assert_eq!(
            call(engine, "custom", "search", serde_json::json!(["hello", 2]))["data"][0]["id"],
            42
        );
        let conflict = reload(
            engine,
            serde_json::json!([
                {"platform":"a","source":"module.exports={platform:'Duplicate'}"},
                {"platform":"b","source":"module.exports={platform:'Duplicate'}"}
            ]),
        );
        assert!(conflict.is_null());
        let bad = reload(
            engine,
            serde_json::json!([{"platform":"broken", "source":"throw new Error('bad plugin')"}]),
        );
        assert!(bad.is_null());
        assert_eq!(
            call(
                engine,
                "custom",
                "getMediaSource",
                serde_json::json!([{"id":42},"master"])
            )["url"],
            "https://example.test/42/master"
        );
        assert_eq!(
            json_result(reload(engine, serde_json::json!([]))),
            serde_json::json!([])
        );
        unsafe { baka_engine_free(engine) };
    }
    #[test]
    fn registry_order_is_native_and_rejects_invalid_permutations() {
        let engine = engine();
        let plugins = serde_json::json!([
            {"platform":"z","source":"module.exports={platform:'Z'}"},
            {"platform":"a","source":"module.exports={platform:'A'}"}
        ]);
        let catalog = json_result(reload(engine, plugins));
        assert_eq!(catalog[0]["id"], "z");
        assert_eq!(
            json_result(unsafe { baka_platforms(engine) }),
            serde_json::json!(["z", "a"])
        );
        let order = CString::new("[\"a\",\"z\"]").unwrap();
        let catalog = json_result(unsafe { baka_reorder_plugins(engine, order.as_ptr()) });
        assert_eq!(catalog[0]["id"], "a");
        for bad in ["[\"a\",\"a\"]", "[\"a\"]", "[\"a\",\"missing\"]"] {
            let bad = CString::new(bad).unwrap();
            assert!(unsafe { baka_reorder_plugins(engine, bad.as_ptr()) }.is_null());
            assert_eq!(
                json_result(unsafe { baka_platforms(engine) }),
                serde_json::json!(["a", "z"])
            );
        }
        unsafe { baka_engine_free(engine) };
    }
    #[test]
    fn lx_initialization_adapter_hashes_and_crypto() {
        let engine = engine();
        let code = r#"/**
 * @name Test LX
 * @version 2.0
 */
const { EVENT_NAMES, on, send, utils } = lx;
on(EVENT_NAMES.request, async ({source,action,info}) => {
  if (action !== 'musicUrl' || source !== 'kg') throw Error('routing');
  const m = info.musicInfo;
  if (m.songmid !== 900 || m._types.flac.hash !== 'lossless-hash' || m.meta._qualitys.flac.hash !== 'lossless-hash') throw Error('hash mapping');
  if (utils.crypto.md5('hello') !== '5d41402abc4b2a76b9719d911017c592') throw Error('md5');
  if (utils.crypto.randomBytes(16).length !== 16) throw Error('random');
  const compressed = await utils.zlib.deflate('hello');
  if(utils.buffer.bufToString(await utils.zlib.inflate(compressed)) !== 'hello') throw Error('zlib');
  const encrypted = utils.crypto.aesEncrypt('hello','aes-128-cbc','1234567890123456','1234567890123456');
  if(encrypted.length !== 16) throw Error('aes');
  return 'https://example.test/' + m.id + '/' + info.type;
});
send(EVENT_NAMES.inited,{sources:{kg:{name:'KG',type:'music',actions:['musicUrl'],qualitys:['96k','128k','flac','master','bogus']}}});
"#;
        let catalog = json_result(reload(
            engine,
            serde_json::json!([{"platform":"lx-fixture","kind":"lx","source":code}]),
        ));
        assert_eq!(catalog[0]["platform"], "Test LX");
        assert_eq!(
            catalog[0]["sources"]["kg"]["qualities"],
            serde_json::json!(["96k", "128k", "flac", "master"])
        );
        assert_eq!(
            call(
                engine,
                "lx-fixture",
                "getMediaSource",
                serde_json::json!([
                    {"id":"hash-id","audio_id":900,"title":"Song","artist":"Singer","duration":240,"qualities":{"flac":{"hash":"lossless-hash","size":123}}},"96k","kg"
                ])
            )["url"],
            "https://example.test/hash-id/96k"
        );
        assert_eq!(
            call(
                engine,
                "lx-fixture",
                "getMediaSource",
                serde_json::json!([
                    {"id":"hash-id","audio_id":900,"title":"Song","artist":"Singer","duration":240,"qualities":{"flac":{"hash":"lossless-hash","size":123}}},"flac","kg"
                ])
            )["url"],
            "https://example.test/hash-id/flac"
        );
        unsafe { baka_engine_free(engine) };
    }
    #[test]
    fn auto_kind_runtime_fallback_loads_obfuscated_lx_and_native_plugins() {
        let engine = engine();
        let encoded_lx = r#"/**
 * @name Encoded Source
 * @version 7
 */
const api = globalThis[String.fromCharCode(108, 120)];
const events = api[String.fromCharCode(69, 86, 69, 78, 84, 95, 78, 65, 77, 69, 83)];
api[['o', 'n'].join('')](events[['r', 'e', 'q', 'u', 'e', 's', 't'].join('')], async () => ({url:'https://example.test/encoded'}));
api[['s', 'e', 'n', 'd'].join('')](events[['i', 'n', 'i', 't', 'e', 'd'].join('')], {sources:{tx:{actions:['musicUrl'],qualitys:['320k']}}});
"#;
        assert!(!source_looks_like_lx(encoded_lx));
        let catalog = json_result(reload(
            engine,
            serde_json::json!([
                {"platform":"native-auto","kind":"auto","source":"module.exports={platform:'Native Auto',version:'1'}"},
                {"platform":"encoded-auto","kind":"auto","source":encoded_lx}
            ]),
        ));
        assert_eq!(catalog[0]["kind"], "native");
        assert_eq!(catalog[1]["platform"], "Encoded Source");
        assert_eq!(catalog[1]["kind"], "lx");
        assert_eq!(
            call(
                engine,
                "encoded-auto",
                "getMediaSource",
                serde_json::json!([{"id":"song"}, "320k", "tx"])
            )["url"],
            "https://example.test/encoded"
        );
        unsafe { baka_engine_free(engine) };
    }
    #[test]
    fn auto_kind_failure_reports_manual_choices_without_catalog_type_error() {
        let engine = engine();
        let result = reload(
            engine,
            serde_json::json!([{"platform":"unknown","kind":"auto","source":"const value = 1"}]),
        );
        assert!(result.is_null());
        let error = take_last_error();
        assert!(error.contains("[plugin-kind:auto]"), "{error}");
        assert!(error.contains("普通插件"), "{error}");
        assert!(error.contains("LX 音源"), "{error}");
        assert!(!error.contains("Cannot convert undefined or null to object"));
        unsafe { baka_engine_free(engine) };
    }
    #[test]
    fn non_script_imports_do_not_suggest_switching_kind_or_expose_response_secrets() {
        let engine = engine();
        for kind in ["auto", "native", "lx"] {
            for (source, expected) in [
                (
                    "\u{feff} {\"plugins\":[\"https://example.test/private-script.js\"]}",
                    "JSON",
                ),
                ("[{\"key\":\"private-token\"}]", "JSON"),
                ("{\"error\":\"private-token\"}", "JSON"),
                ("<!DOCTYPE html><html>private-token</html>", "网页"),
            ] {
                let result = reload(
                    engine,
                    serde_json::json!([
                        {"platform":"bad-response","kind":kind,"source":source}
                    ]),
                );
                assert!(result.is_null());
                let error = take_last_error();
                assert!(error.contains(expected), "{error}");
                assert!(error.contains(".js"), "{error}");
                assert!(!error.contains("[plugin-kind:auto]"), "{error}");
                assert!(!error.contains("private-"), "{error}");
                assert!(!error.contains("example.test"), "{error}");
            }
        }
        unsafe { baka_engine_free(engine) };
    }
    #[test]
    fn auto_kind_supports_destructured_global_lx_api() {
        let engine = engine();
        // Credential-free reproduction of a dynamically configured LX source.
        let source = r#"/*!
 * @name Dynamic LX Fixture
 * @version v8.5
 */
const MUSIC_QUALITY = {tx:['128k','flac'],kg:['320k']};
const { EVENT_NAMES, request, on, send, env, version } = globalThis.lx;
const sources = {};
Object.keys(MUSIC_QUALITY).forEach(source => {
  sources[source] = {type:'music',actions:['musicUrl'],qualitys:MUSIC_QUALITY[source]};
});
on(EVENT_NAMES.request, async () => 'https://example.test/audio');
send(EVENT_NAMES.inited, {status:true,sources});
"#;
        for kind in ["auto", "lx"] {
            let catalog = json_result(reload(
                engine,
                serde_json::json!([
                    {"platform":"dynamic-lx","kind":kind,"source":source}
                ]),
            ));
            assert_eq!(catalog[0]["kind"], "lx");
            assert_eq!(catalog[0]["version"], "v8.5");
            assert_eq!(
                catalog[0]["sources"]["tx"]["qualities"],
                serde_json::json!(["128k", "flac"])
            );
        }
        unsafe { baka_engine_free(engine) };
    }
    #[test]
    fn lx_requires_initialization_and_handler() {
        let engine = engine();
        let result = reload(
            engine,
            serde_json::json!([{"platform":"lx","kind":"lx","source":"lx.on('request',()=> 'https://example.test/a')"}]),
        );
        assert!(result.is_null());
        assert_eq!(
            json_result(unsafe { baka_plugin_catalog(engine) }),
            serde_json::json!([])
        );
        unsafe { baka_engine_free(engine) };
    }

    /// Loading plugins in parallel must not reorder the registry, drop a
    /// per-plugin timing, or lose the metadata the serial loop used to read
    /// inline.
    #[test]
    fn parallel_reload_keeps_registry_order_and_reports_per_plugin_timing() {
        let engine = engine();
        let catalog = json_result(reload(
            engine,
            serde_json::json!([
                {"platform":"first","source":"module.exports={platform:'First',version:'1'}"},
                {"platform":"second","source":"module.exports={platform:'Second',version:'2'}"},
                {"platform":"third","kind":"lx","source":"const {EVENT_NAMES,on,send}=globalThis.lx;on(EVENT_NAMES.request,async()=>'https://example.test/a');send(EVENT_NAMES.inited,{sources:{kg:{actions:['musicUrl'],qualitys:['128k']}}});"},
                {"platform":"fourth","source":"module.exports={platform:'Fourth',version:'4'}"}
            ]),
        ));
        let ids: Vec<_> = catalog
            .as_array()
            .unwrap()
            .iter()
            .map(|item| item["id"].as_str().unwrap().to_string())
            .collect();
        assert_eq!(ids, ["first", "second", "third", "fourth"]);
        assert_eq!(catalog[0]["platform"], "First");
        assert_eq!(catalog[1]["platform"], "Second");
        assert_eq!(catalog[2]["kind"], "lx");
        assert_eq!(catalog[3]["platform"], "Fourth");
        assert_eq!(
            json_result(unsafe { baka_platforms(engine) }),
            serde_json::json!(["first", "second", "third", "fourth"])
        );

        let profile = call(engine, "", "__startupProfile", serde_json::json!([]));
        let per_plugin: Vec<_> = profile["plugins"]
            .as_array()
            .unwrap()
            .iter()
            .map(|item| item["id"].as_str().unwrap().to_string())
            .collect();
        assert_eq!(per_plugin, ["first", "second", "third", "fourth"]);
        assert!(profile["pluginLoadMs"].as_f64().unwrap() > 0.);
        assert!(profile["pluginSumMs"].as_f64().unwrap() > 0.);
        assert!(profile["reloadMs"].as_f64().unwrap() > 0.);
        assert_eq!(
            profile["workers"].as_u64().unwrap() as usize,
            load_worker_count(4)
        );
        unsafe { baka_engine_free(engine) };
    }

    #[test]
    fn catalog_failure_does_not_publish_replacement_hosts() {
        let engine = engine();
        let original = json_result(reload(
            engine,
            serde_json::json!([
                {"platform":"keep","source":"module.exports={platform:'Keep',search:()=>42}"}
            ]),
        ));
        for source in [
            "module.exports={platform:'Bad', get author(){throw Error('bad catalog')}}",
            "module.exports={platform:'Bad', sources:{value:1n}}",
        ] {
            assert!(
                reload(
                    engine,
                    serde_json::json!([
                        {"platform":"bad","source":source}
                    ])
                )
                .is_null()
            );
            assert_eq!(
                json_result(unsafe { baka_plugin_catalog(engine) }),
                original
            );
            assert_eq!(call(engine, "keep", "search", serde_json::json!([])), 42);
        }
        unsafe { baka_engine_free(engine) };
    }

    #[test]
    fn parallel_reload_rejects_duplicate_display_platforms_atomically() {
        let engine = engine();
        let original = json_result(reload(
            engine,
            serde_json::json!([
                {"platform":"keep","source":"module.exports={platform:'Keep'}"}
            ]),
        ));
        assert!(
            reload(
                engine,
                serde_json::json!([
                    {"platform":"a","source":"module.exports={platform:'Same'}"},
                    {"platform":"b","source":"module.exports={platform:'Same'}"}
                ])
            )
            .is_null()
        );
        assert!(take_last_error().contains("Duplicate native plugin platform"));
        assert_eq!(
            json_result(unsafe { baka_plugin_catalog(engine) }),
            original
        );
        unsafe { baka_engine_free(engine) };
    }

    #[test]
    fn worker_count_is_bounded_and_handles_empty_registry() {
        assert_eq!(load_worker_count(0), 0);
        assert_eq!(load_worker_count(1), 1);
        assert!((1..=4).contains(&load_worker_count(64)));
    }

    /// A multi-plugin reload that must fail still reports the *first* failure
    /// in input order and leaves the previous registry untouched.
    #[test]
    fn parallel_reload_reports_lowest_index_failure_and_keeps_old_registry() {
        let engine = engine();
        assert_eq!(
            json_result(reload(
                engine,
                serde_json::json!([{"platform":"keep","source":"module.exports={platform:'Keep'}"}]),
            ))[0]["platform"],
            "Keep"
        );
        let failed = reload(
            engine,
            serde_json::json!([
                {"platform":"a","source":"module.exports={platform:'A'}"},
                {"platform":"b","source":"throw new Error('second is broken')"},
                {"platform":"c","source":"throw new Error('third is broken')"}
            ]),
        );
        assert!(failed.is_null());
        let error = take_last_error();
        assert!(error.contains("second is broken"), "{error}");
        assert!(!error.contains("third is broken"), "{error}");
        assert_eq!(
            json_result(unsafe { baka_platforms(engine) }),
            serde_json::json!(["keep"])
        );
        unsafe { baka_engine_free(engine) };
    }
}

/// Desktop overlay clock. Monotonic sample age is bounded so a disconnected
/// playback engine freezes instead of singing indefinitely. Units are ms.
#[unsafe(no_mangle)]
pub extern "C" fn baka_desktop_lyric_clock(
    position: f64,
    age: f64,
    speed: f64,
    duration: f64,
) -> f64 {
    if !position.is_finite() || !age.is_finite() || !speed.is_finite() {
        return 0.;
    }
    let value = (position + age.clamp(0., 600.) * speed.clamp(0., 8.)).max(0.);
    if duration.is_finite() && duration > 0. {
        value.min(duration)
    } else {
        value
    }
}

#[cfg(test)]
mod desktop_clock_tests {
    use super::baka_desktop_lyric_clock as clock;
    #[test]
    fn bounds_pause_speed_seek_and_invalid_samples() {
        assert_eq!(clock(1000., 200., 1.5, 5000.), 1300.);
        assert_eq!(clock(1000., 9000., 1., 5000.), 1600.);
        assert_eq!(clock(1000., 200., 0., 5000.), 1000.);
        assert_eq!(clock(100., 0., 1., 5000.), 100.);
        assert_eq!(clock(4900., 200., 1., 5000.), 5000.);
        assert_eq!(clock(1000., -20., 1., 0.), 1000.);
        assert_eq!(clock(f64::NAN, 0., 1., 0.), 0.);
    }
}

/// Allocation-free timeline evaluation. Inputs are count triples (start,end,bg).
/// Output has count bytes. Independent of engine locks and plugin/network work.
/// # Safety
/// Caller owns valid arrays of count*3 doubles and count bytes for this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_lyric_timeline(
    input: *const f64,
    count: usize,
    seconds: f64,
    active: *mut u8,
) -> i32 {
    if input.is_null() || active.is_null() || count > 20_000 || !seconds.is_finite() {
        return -1;
    }
    let data = unsafe { std::slice::from_raw_parts(input, count * 3) };
    let flags = unsafe { std::slice::from_raw_parts_mut(active, count) };
    let (mut first, mut main, mut previous) = (-1, -1, -1);
    for (i, row) in data.as_chunks::<3>().0.iter().enumerate() {
        let hot = row[0] <= seconds && seconds < row[1];
        flags[i] = u8::from(hot);
        if row[0] <= seconds {
            previous = i as i32;
        }
        if hot {
            if first < 0 {
                first = i as i32;
            }
            if main < 0 && row[2] == 0. {
                main = i as i32;
            }
        }
    }
    if main >= 0 {
        main
    } else if first >= 0 {
        first
    } else {
        previous
    }
}

/// Bounded pure motion math, safe to call as a leaf from the UI isolate.
#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_motion(elapsed: f64, duration: f64, kind: i32) -> f64 {
    if kind == 4 {
        return lyric_render::progress(elapsed, duration);
    }
    if !elapsed.is_finite() || !duration.is_finite() {
        return 0.;
    }
    let t = (elapsed / duration.max(1.)).clamp(0., 1.);
    match kind {
        // Successive visible lines: 50 ms, with a 1.05 falloff after anchor.
        3 => 0.05 * (1. - (1. / 1.05_f64).powf(elapsed.clamp(0., 20.))) / (1. - 1. / 1.05),
        2 => {
            if t >= 1. {
                0.
            } else {
                (-7. * t).exp()
            }
        }
        // Duration-dependent halo strength (milliseconds), based on desktop's
        // emphasize-word curve. Keep mobile ink crisp with a lower peak.
        5 => {
            if duration < 1000. {
                return 0.;
            }
            let ratio = duration / 3000.;
            let strength = if ratio > 1. {
                ratio.sqrt()
            } else {
                ratio.powi(3)
            };
            (strength * 0.5).min(0.6)
        }
        // CSS ease-out (0,0,.58,1), inverted by bounded bisection.
        0 => {
            let (mut lo, mut hi) = (0., 1.);
            for _ in 0..20 {
                let m = (lo + hi) / 2.;
                let x = 3. * (1. - m) * m * m * 0.58 + m * m * m;
                if x < t {
                    lo = m;
                } else {
                    hi = m;
                }
            }
            let m = (lo + hi) / 2.;
            3. * (1. - m) * m * m + m * m * m
        }
        // Smooth emphasis envelope. Zero outside its finite interval.
        1 => {
            if elapsed <= 0. || elapsed >= duration.max(1.) {
                0.
            } else {
                (std::f64::consts::PI * t).sin().powi(2)
            }
        }
        _ => t,
    }
}

fn prepare_download_directory(path: &str) -> Result<String, String> {
    use std::io::Write;
    static NEXT_PROBE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
    let directory = std::path::Path::new(path);
    if !directory.is_absolute() {
        return Err("Download directory must be an absolute path".into());
    }
    std::fs::create_dir_all(directory).map_err(|e| e.to_string())?;
    let probe = directory.join(format!(
        ".baka-write-{}-{}",
        std::process::id(),
        NEXT_PROBE.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
    ));
    let mut file = std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&probe)
        .map_err(|e| e.to_string())?;
    let written = file.write_all(b"BakaMusic").and_then(|_| file.sync_all());
    drop(file);
    let removed = std::fs::remove_file(probe);
    written.and(removed).map_err(|e| e.to_string())?;
    Ok(directory.to_string_lossy().into_owned())
}

/// Validate and prepare a writable download directory. Owned result.
/// # Safety
/// `path` must point to a null-terminated UTF-8 string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_prepare_download_directory(path: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        let path = unsafe { read_str(path, "path") }?;
        to_c_string(prepare_download_directory(&path)?)
    });
    match result {
        Ok(Ok(value)) => value,
        Ok(Err(error)) => {
            set_last_error(error);
            std::ptr::null_mut()
        }
        Err(_) => {
            set_last_error("Download directory preparation panicked".into());
            std::ptr::null_mut()
        }
    }
}

/// AMLL Y spring (mass .9, stiffness 90, damping 15). Seconds, pixels.
#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_spring(
    time: f64,
    start: f64,
    target: f64,
    velocity: f64,
    kind: i32,
) -> f64 {
    if ![time, start, target, velocity]
        .iter()
        .all(|v| v.is_finite())
    {
        return 0.;
    }
    let t = time.max(0.);
    let a = 15. / (2. * 0.9);
    let w = (90. / 0.9_f64 - a * a).sqrt();
    let c = start - target;
    let d = (velocity + a * c) / w;
    let decay = (-a * t).exp();
    let wave = c * (w * t).cos() + d * (w * t).sin();
    if kind == 1 {
        decay * (-a * wave + w * (-c * (w * t).sin() + d * (w * t).cos()))
    } else {
        target + decay * wave
    }
}

#[cfg(test)]
mod lyric_motion_tests {
    use super::*;
    #[test]
    fn release_matches_desktop_exponential_and_has_finite_endpoints() {
        assert_eq!(baka_lyric_motion(0., 1000., 2), 1.);
        for elapsed in [16., 90., 100., 200., 300., 400., 500.] {
            let expected = (-7.0_f64 * elapsed / 1000.).exp();
            assert!((baka_lyric_motion(elapsed, 1000., 2) - expected).abs() < 1e-12);
        }
        let step = baka_lyric_motion(16., 1000., 2);
        assert!((step.powi(25) - baka_lyric_motion(400., 1000., 2)).abs() < 1e-12);
        assert!(baka_lyric_motion(100., 1000., 2) < 0.5);
        assert!(baka_lyric_motion(300., 1000., 2) < 0.13);
        assert!(baka_lyric_motion(500., 1000., 2) < 0.031);
        assert_eq!(baka_lyric_motion(1000., 1000., 2), 0.);
        assert_eq!(baka_lyric_motion(-100., 1000., 2), 1.);
        assert_eq!(baka_lyric_motion(1100., 1000., 2), 0.);
        assert_eq!(baka_lyric_motion(f64::NAN, 1000., 2), 0.);
        let mut previous = 1.;
        for elapsed in 0..=1000 {
            let alpha = baka_lyric_motion(elapsed as f64, 1000., 2);
            assert!(alpha <= previous && previous - alpha < 0.007);
            previous = alpha;
        }
    }
    #[test]
    fn halo_is_subtle_for_short_sustains_and_bounded_for_long_ones() {
        assert_eq!(baka_lyric_motion(0., 999., 5), 0.);
        assert!(baka_lyric_motion(0., 1000., 5) < 0.02);
        assert!(baka_lyric_motion(0., 2000., 5) < 0.15);
        assert_eq!(baka_lyric_motion(0., 3000., 5), 0.5);
        assert_eq!(baka_lyric_motion(0., 30000., 5), 0.6);
        assert_eq!(baka_lyric_motion(0., f64::NAN, 5), 0.);
    }
    #[test]
    fn spring_preserves_initial_state_and_settles() {
        assert!((baka_lyric_spring(0., 20., 300., 40., 0) - 20.).abs() < 1e-8);
        assert!((baka_lyric_spring(0., 20., 300., 40., 1) - 40.).abs() < 1e-8);
        assert!((baka_lyric_spring(3., 20., 300., 40., 0) - 300.).abs() < 0.001);
    }
}

/// Process-wide diagnostics, independent of plugin/workspace engine lifetime.
/// # Safety
/// `input` must point to a null-terminated UTF-8 JSON command.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_diagnostics(input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        let input = unsafe { read_str(input, "diagnostics") }?;
        let value: serde_json::Value = serde_json::from_str(&input).map_err(|e| e.to_string())?;
        let output = baka_logging::command(&value)?;
        to_c_string(output.to_string())
    });
    match result {
        Ok(Ok(value)) => value,
        _ => std::ptr::null_mut(),
    }
}
