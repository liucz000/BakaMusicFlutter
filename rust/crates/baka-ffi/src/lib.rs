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
mod local_library;
mod music_identity;
use lazy_plugin::RegisteredPlugin;
use std::collections::HashMap;
use std::ffi::{CStr, CString, c_char};
use std::panic::AssertUnwindSafe;
use std::sync::{Arc, Mutex};

use baka_plugin_host::PluginHost;

mod app_link;
mod apple_playback;
mod artwork_request;
mod audio_effects;
mod audio_download;
mod background_download_policy;
mod cloud_backup;
mod collection_order;
mod comment_request;
mod discovery;
mod download_coordinator;
mod download_coordinator_ffi;
mod download_paths;
mod download_postprocess;
mod download_quality;
mod download_source;
#[cfg(test)]
mod download_source_tests;
mod download_state;
mod download_store;
mod download_tags;
mod embedded_lyrics;
mod entity_storage;
mod hpx;
mod lx_adapter_refresh;
mod lx_v2_migration;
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
mod plugin_media;
mod plugin_phone_import;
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
mod visualization;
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
#[cfg(test)]
mod local_playback_tests;
mod playback_stats;
#[cfg(test)]
mod playback_tests;

mod metadata_request;
mod read_cache;
mod remote_read;
mod playlist_sync;
mod playlist_sync_store;
mod workspace_download_tasks;
mod workspace_queues;

pub struct BakaEngine {
    plugin_phone_import: Mutex<plugin_phone_import::Owner>,
    playlist_sync: Mutex<playlist_sync::Sessions>,
    download_tasks: Mutex<workspace_download_tasks::Owner>,
    plugin_lifecycle: Arc<plugin_lifecycle::Owner>,
    local_library: Mutex<local_library::Owner>,
    plugin_network: baka_plugin_host::plugin_network::PluginNetwork,
    queue: Mutex<workspace_queues::Queues>,
    listening: Mutex<playback_stats::Listening>,
    playback: playback::Playback,
    catalog: Mutex<Vec<serde_json::Value>>,
    bindings: Mutex<Vec<baka_core::plugin_contract::ResolverBinding>>,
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

const PLUGIN_RUNTIME_MARKER: &str = "[plugin-runtime:v2-only]";
fn load_host(
    rt: &tokio::runtime::Runtime,
    id: &str,
    source: &str,
    _url: &str,
    variables: &str,
    network: baka_plugin_host::plugin_network::PluginNetwork,
    lease: &plugin_lifecycle::Lease,
) -> Result<Arc<PluginHost>, String> {
    load_host_cancellable(rt, id, source, _url, variables, network, lease, true, None)
}

fn load_host_cancellable(
    rt: &tokio::runtime::Runtime,
    id: &str,
    source: &str,
    _url: &str,
    variables: &str,
    network: baka_plugin_host::plugin_network::PluginNetwork,
    lease: &plugin_lifecycle::Lease,
    initialize_lx: bool,
    cancellation: Option<&plugin_phone_import::Cancellation>,
) -> Result<Arc<PluginHost>, String> {
    let vars: serde_json::Value = serde_json::from_str(variables).map_err(|e| e.to_string())?;
    let source = lx_adapter_refresh::refresh(source);
    if !vars.is_object() {
        return Err("Plugin variables must be an object".into());
    }
    let host = Arc::new(
        rt.block_on(PluginHost::new_with_network(id, network))
            .map_err(|e| e.to_string())?,
    );
    lease.observe(&host)?;
    rt.block_on(async {
        let load = async {
            host.eval(&format!("globalThis.env = {vars};"))
                .await
                .map_err(|e| e.to_string())?;
            host.load_v2_script(&source)
                .await
                .map_err(|e| format!("{PLUGIN_RUNTIME_MARKER} load {id}: {e}"))?;
            host.eval("delete globalThis.env")
                .await
                .map_err(|e| e.to_string())?;
            // Loading compiles LX originals; initialization executes them and
            // is permitted only for enabled registry entries.
            if initialize_lx
                && host.manifest().await.map_err(|e| e.to_string())?["conversion"]["format"]
                    == "lx-to-v2"
            {
                tokio::time::timeout(
                    std::time::Duration::from_secs(70),
                    host.call_entry_with_budget(
                        "media.resolve",
                        &[serde_json::json!({"__bakaLxInitialize":true})],
                        std::time::Duration::from_secs(70),
                    ),
                )
                .await
                .map_err(|_| "LX initialization timed out".to_owned())?
                .map_err(|e| e.to_string())?;
            }
            Ok::<(), String>(())
        };
        if let Some(cancel) = cancellation {
            tokio::select! {
                biased;
                _ = cancel.cancelled() => {
                    host.shutdown();
                    Err("phone_import_session_closed".into())
                },
                result = load => result,
            }
        } else {
            load.await
        }
    })?;
    Ok(host)
}

/// A reload entry that has been parsed and validated, but not yet executed.
#[derive(Clone)]
struct PendingPlugin {
    registry: Arc<plugin_lifecycle::Owner>,
    lease: Option<plugin_lifecycle::Lease>,
    network: baka_plugin_host::plugin_network::PluginNetwork,
    id: String,
    source: String,
    src_url: String,
    variables: String,
    storage_root: Option<String>,
    snapshot: Option<String>,
}

struct LoadedPlugin {
    id: String,
    host: Arc<RegisteredPlugin>,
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
    load_pending_cancellable(rt, plugin, lazy, true, None)
}

fn load_pending_cancellable(
    rt: &tokio::runtime::Runtime,
    plugin: &PendingPlugin,
    lazy: bool,
    initialize_lx: bool,
    cancellation: Option<&plugin_phone_import::Cancellation>,
) -> Result<LoadedPlugin, String> {
    if cancellation.is_some_and(|cancel| !cancel.is_active()) {
        return Err("phone_import_session_closed".into());
    }
    let started = std::time::Instant::now();
    let lease = plugin
        .lease
        .clone()
        .map(Ok)
        .unwrap_or_else(|| plugin.registry.capture())?;
    if lazy && let Some(mut metadata) = lazy_plugin::cached_metadata(plugin) {
        metadata["_lazySnapshot"] = serde_json::json!(plugin.snapshot);
        return Ok(LoadedPlugin {
            id: plugin.id.clone(),
            host: RegisteredPlugin::deferred(plugin.clone(), metadata.clone(), lease.clone()),
            metadata,
            elapsed_ms: started.elapsed().as_secs_f64() * 1000.,
        });
    }
    let host = load_host_cancellable(
        rt,
        &plugin.id,
        &plugin.source,
        &plugin.src_url,
        &plugin.variables,
        plugin.network.clone(),
        &lease,
        initialize_lx,
        cancellation,
    )?;
    if let Some(root) = &plugin.storage_root {
        rt.block_on(host.configure_storage(std::path::Path::new(root)))
            .map_err(|e| e.to_string())?;
    }
    let mut metadata = host_metadata(rt, &host, &plugin.id, &plugin.src_url)?;
    metadata["_lazySnapshot"] = serde_json::json!(lazy_plugin::snapshot(plugin, &metadata));
    let host = RegisteredPlugin::ready(host, metadata.clone(), plugin.clone(), lease);
    Ok(LoadedPlugin {
        id: plugin.id.clone(),
        host,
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
fn load_all(
    rt: &tokio::runtime::Runtime,
    pending: Vec<PendingPlugin>,
    lazy: bool,
    update: &plugin_activation::RegistryUpdate,
    cancellation: Option<&plugin_phone_import::Cancellation>,
) -> LoadStage {
    let started = std::time::Instant::now();
    let count = pending.len();
    let workers = load_worker_count(count);

    let results = if workers < 2 {
        pending
            .iter()
            .map(|plugin| {
                load_pending_cancellable(
                    rt,
                    plugin,
                    lazy,
                    update.is_enabled(&plugin.id),
                    cancellation,
                )
            })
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
                        let outcome = load_pending_cancellable(
                            rt,
                            &plugin,
                            lazy,
                            update.is_enabled(&plugin.id),
                            cancellation,
                        );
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

    let network = baka_plugin_host::plugin_network::PluginNetwork::default();
    let plugin_lifecycle = Arc::new(plugin_lifecycle::Owner::default());
    let mut hosts = HashMap::new();
    for (id, source) in &sources {
        let source = PendingPlugin {
            registry: plugin_lifecycle.clone(),
            lease: None,
            network: network.clone(),
            id: id.clone(),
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
        plugin_phone_import: Mutex::default(),
        plugin_lifecycle,
        local_library: Mutex::new(local_library::Owner::default()),
        plugin_network: network,
        queue: Mutex::new(workspace_queues::Queues::default()),
        listening: Mutex::new(playback_stats::Listening::default()),
        playback: playback::Playback::default(),
        catalog: Mutex::new(Vec::new()),
        bindings: Mutex::new(Vec::new()),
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
    let manifest = rt
        .block_on(host.manifest())
        .map_err(|e| format!("catalog for {id}: {e}"))?;
    let validated = baka_core::plugin_contract::PackageManifest::from_value(manifest.clone())
        .map_err(|e| e.to_string())?;
    if validated.id() != id {
        return Err("V2 update package id does not match installed plugin".into());
    }
    let mut metadata = manifest.clone();
    metadata["manifest"] = manifest;
    metadata["displayName"] = serde_json::json!(validated.name());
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
    let request = engine.plugin_network.workspace.admit_platform(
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
    let cancellation = plugin_phone_import::for_request(engine, &plugins["activation"])?;
    let _operation = engine.operation.lock().unwrap_or_else(|p| p.into_inner());
    let installed: HashMap<_, _> = engine
        .hosts
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .iter()
        .map(|(id, slot)| (id.clone(), slot.metadata.clone()))
        .collect();
    let mut update = plugin_activation::RegistryUpdate::new(&plugins)?;
    let phone_manifests = plugins["activation"].get("phoneManifests");
    if phone_manifests.is_some_and(|value| !value.is_object()) {
        return Err("phone_import_invalid_manifests".into());
    }
    // An explicit LX enable must observe initialization even when its
    // descriptor has a valid snapshot from a stopped installation.
    let enabling = plugins["activation"]["toggle"]["id"]
        .as_str()
        .filter(|_| plugins["activation"]["toggle"]["enabled"] == true)
        .map(str::to_owned);
    let plugins = update.load_entries();
    if plugins.len() > 64 {
        return Err("At most 64 installed plugins are supported".into());
    }
    let mut pending = Vec::with_capacity(plugins.len());
    for plugin in &plugins {
        let object = plugin
            .as_object()
            .ok_or_else(|| "plugin reload entry must be an object".to_string())?;
        let id = object
            .get("id")
            .and_then(serde_json::Value::as_str)
            .ok_or_else(|| "plugin reload entry is missing id".to_string())?;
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
        if source.len() > baka_plugin_host::limits::PLUGIN_SOURCE_BYTES {
            return Err("Plugin exceeds 10 MB".into());
        }
        let variables = object
            .get("variables")
            .cloned()
            .unwrap_or_else(|| serde_json::json!({}));
        if !variables.is_object() {
            return Err("Plugin variables must be an object".into());
        }
        pending.push(PendingPlugin {
            registry: engine.plugin_lifecycle.clone(),
            lease: Some(lease.clone()),
            network: engine.plugin_network.clone(),
            id: id.to_string(),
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
            variables: variables.to_string(),
        });
    }

    if let Some(plugin) = pending
        .iter_mut()
        .find(|plugin| enabling.as_deref() == Some(plugin.id.as_str()))
        && lazy_plugin::cached_metadata(plugin)
            .is_some_and(|metadata| metadata["conversion"]["format"] == "lx-to-v2")
    {
        plugin.snapshot = None;
    }
    let stage = load_all(&engine.rt, pending, lazy, &update, cancellation.as_ref());
    let mut loaded = Vec::with_capacity(stage.results.len());
    // Preserve input-order error precedence, including duplicate platforms.
    for outcome in stage.results {
        let plugin = outcome?;
        if let Some(manifest) = phone_manifests.and_then(|value| value.get(&plugin.id)) {
            if manifest != &plugin.metadata["manifest"] {
                return Err("phone_import_preview_changed".into());
            }
        }
        if let Some(previous) = installed.get(&plugin.id) {
            plugin_activation::validate_provider_identity(previous, &plugin.metadata)?;
        }
        update.validate_metadata(&plugin.id, &plugin.metadata)?;
        update.remember_metadata(&plugin.id, &plugin.metadata);
        loaded.push(plugin);
    }
    update.validate_bindings()?;
    loaded.retain(|plugin| update.is_enabled(&plugin.id));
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

    let bindings = update.bindings.clone();
    let catalog_json =
        serde_json::json!({"plugins":update.plugins,"catalog":catalog,"bindings":bindings})
            .to_string();
    let order = replacements.iter().map(|(id, _)| id.clone()).collect();
    let publish = || {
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
        *engine.bindings.lock().unwrap_or_else(|p| p.into_inner()) = bindings;
        *engine.order.lock().unwrap_or_else(|p| p.into_inner()) = order;
        *engine.catalog.lock().unwrap_or_else(|p| p.into_inner()) = catalog;
        Ok(())
    };
    lease.publish(|| match &cancellation {
        Some(cancel) => cancel.publish(publish),
        None => publish(),
    })?;
    download_source::registry_changed(engine)?;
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

    if entry == "__installedAppVersion" {
        if !platform.is_empty() || args.len() != 1 || (!args[0].is_null() && !args[0].is_string()) {
            return Err("installed_app_version_invalid_envelope".into());
        }
        baka_plugin_host::app_identity::set_installed_app_version(args[0].as_str())?;
        return to_c_string("null".into());
    }

    if entry == "__exportEmbeddedLyrics" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("embedded_lyrics_invalid_envelope".into());
        }
        return to_c_string(
            serde_json::to_string(&embedded_lyrics::export(&args[0])?)
                .map_err(|e| e.to_string())?,
        );
    }

    if entry == "__appLink" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("app_link_invalid_envelope".into());
        }
        return to_c_string(app_link::command(&args[0])?.to_string());
    }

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

    if entry == "__entityStorage" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("entity_storage_invalid_envelope".into());
        }
        return to_c_string(entity_storage::command(args[0].clone())?.to_string());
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
                .plugin_network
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

    if entry == "__audioEffects" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("audio_effects_invalid_envelope".into());
        }
        return to_c_string(audio_effects::command(args[0].clone())?.to_string());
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
        if args[0]["command"]["op"] == "check" {
            let lease = args[0]["command"]["lease"]
                .as_str()
                .ok_or("workspace_download_invalid_lease")?;
            if !download_source::check_dependencies(engine, lease)? {
                return to_c_string("false".into());
            }
        }
        let result = engine
            .download_tasks
            .lock()
            .map_err(|_| "workspace_download_owner_poisoned")?
            .command(&engine.plugin_network.workspace, args[0].clone())?;
        return to_c_string(result.to_string());
    }

    if entry == "__releasePlaybackSource" || entry == "__releaseAppleLocalPlayback" {
        if !platform.is_empty() || args.len() != 1 || !args[0].is_string() {
            return Err("apple_local_playback_invalid_lease".into());
        }
        if let Some(proxy) = engine.media_proxy.get() {
            proxy.release_playback(args[0].as_str().unwrap());
        }
        return to_c_string("null".into());
    }

    if entry == "__preparePlaybackSource" || entry == "__appleLocalPlayback" {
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
            if entry == "__appleLocalPlayback" {
                proxy.prepare_apple_local_playback(args[0].clone()).await
            } else {
                let source = args[0].clone();
                let software_flac = match source.get("softwareFlac") {
                    None | Some(serde_json::Value::Bool(false)) => false,
                    Some(serde_json::Value::Bool(true)) => true,
                    _ => return Err("playback_source_invalid_policy".into()),
                };
                let path = reqwest::Url::parse(source["url"].as_str().unwrap())
                    .map_err(|_| "playback_source_invalid_url")?
                    .to_file_path()
                    .map_err(|_| "playback_source_invalid_url")?;
                let file = tokio::task::spawn_blocking(move || {
                    let scope = baka_original_io::scope::acquire(&path)?;
                    let file =
                        baka_original_io::with_read(&path, |actual| std::fs::File::open(actual))?;
                    Ok::<_, std::io::Error>((file, scope))
                })
                .await
                .map_err(|_| "playback_source_worker_failed")?
                .map_err(|_| "playback_source_unavailable")?;
                let _scope = file.1;
                proxy
                    .prepare_local_playback(source, file.0, software_flac)
                    .await
            }
        })?;
        return to_c_string(source.to_string());
    }

    if entry == "__localLibrary" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("local_library_invalid_envelope".into());
        }
        if args[0]["command"]["op"] == "resolvePlayback" {
            let mut request = args[0].clone();
            let command = request["command"]
                .as_object_mut()
                .ok_or("local_library_invalid_protocol")?;
            let software_flac = match command.remove("softwareFlac") {
                None | Some(serde_json::Value::Bool(false)) => false,
                Some(serde_json::Value::Bool(true)) => true,
                _ => return Err("local_library_invalid_protocol".into()),
            };
            command.insert(
                "op".into(),
                serde_json::Value::String("resolveAsset".into()),
            );
            let (mut resolved, file) = {
                let mut owner = engine
                    .local_library
                    .lock()
                    .map_err(|_| "local_library_owner_poisoned")?;
                let resolved = owner.command(request)?;
                let file = owner.playback_original(&resolved)?;
                (resolved, file)
            };
            let source =
                serde_json::json!({"url":resolved["uri"], "audioInfo":resolved["metadata"]});
            let prepared = engine.rt.block_on(async {
                let proxy = engine
                    .media_proxy
                    .get_or_try_init(baka_proxy::MediaProxy::start)
                    .await?;
                proxy
                    .prepare_local_playback(source, file, software_flac)
                    .await
            })?;
            resolved["playbackSource"] = prepared;
            return to_c_string(resolved.to_string());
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
        let value = engine
            .plugin_network
            .workspace
            .local_effect(|online_allowed| {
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

    if entry == "__pluginNetwork" {
        let config = args.first().ok_or("Missing plugin network settings")?;
        let permit = config
            .get("workspacePermit")
            .cloned()
            .map(serde_json::from_value::<baka_core::workspace::Permit>)
            .transpose()
            .map_err(|_| "workspace_invalid_permit")?;
        let request = engine.plugin_network.workspace.admit_platform(
            baka_core::workspace::NetworkCapability::Plugin,
            permit.as_ref(),
        )?;
        request.guard().publish(|| {
            engine
                .plugin_network
                .configure(config["proxyUrl"].as_str(), config["probeMedia"] == true)
        })?;
        engine.playback.invalidate();
        return to_c_string("null".into());
    }
    if entry == "__pluginPhoneImport" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("phone_import_invalid_envelope".into());
        }
        return to_c_string(plugin_phone_import::command(engine, &args[0])?.to_string());
    }
    if entry == "__pluginPrepareImport" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("plugin_import_invalid_envelope".into());
        }
        let request = &args[0];
        let lease = plugin_registry_lease(engine, request)?;
        let cancellation = plugin_phone_import::for_request(engine, request)?;
        let prepared = engine.rt.block_on(async {
            let prepare =
                lx_v2_migration::prepare_import(request, engine.plugin_network.clone(), &lease);
            if let Some(cancel) = &cancellation {
                tokio::select! {
                    biased;
                    _ = cancel.cancelled() => Err("phone_import_session_expired".into()),
                    result = prepare => result,
                }
            } else {
                prepare.await
            }
        })?;
        if cancellation
            .as_ref()
            .is_some_and(|cancel| !cancel.is_active())
        {
            return Err("phone_import_session_expired".into());
        }
        return lease.publish(|| match &cancellation {
            Some(cancel) => cancel.publish(|| to_c_string(prepared.to_string())),
            None => to_c_string(prepared.to_string()),
        });
    }
    if entry == "__pluginConvertLegacyLx" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("lx_conversion_invalid_envelope".into());
        }
        let request = &args[0];
        let lease = plugin_registry_lease(engine, request)?;
        let converted = engine.rt.block_on(lx_v2_migration::convert(
            request,
            engine.plugin_network.clone(),
            &lease,
        ))?;
        return lease.publish(|| to_c_string(converted.to_string()));
    }
    if entry == "__pluginInspect" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("plugin_inspect_invalid_envelope".into());
        }
        let request = &args[0];
        let lease = plugin_registry_lease(engine, request)?;
        let source = request["source"]
            .as_str()
            .ok_or("plugin_inspect_missing_source")?;
        if source.len() > baka_plugin_host::limits::PLUGIN_SOURCE_BYTES {
            return Err("Plugin exceeds 10 MB".into());
        }
        let variables = request
            .get("variables")
            .cloned()
            .unwrap_or_else(|| serde_json::json!({}));
        let cancellation = plugin_phone_import::for_request(engine, request)?;
        let manifest = engine.rt.block_on(async {
            let inspect = async {
                PluginHost::inspect_source(source, variables)
                    .await
                    .map_err(|e| e.to_string())
            };
            if let Some(cancel) = &cancellation {
                tokio::select! {
                    biased;
                    _ = cancel.cancelled() => Err("phone_import_session_expired".into()),
                    result = inspect => result,
                }
            } else {
                inspect.await
            }
        })?;
        if cancellation
            .as_ref()
            .is_some_and(|cancel| !cancel.is_active())
        {
            return Err("phone_import_session_expired".into());
        }
        return lease.publish(|| match &cancellation {
            Some(cancel) => cancel.publish(|| to_c_string(manifest.to_string())),
            None => to_c_string(manifest.to_string()),
        });
    }
    // Metadata probes do not execute plugins or hold up music/lyric requests.
    if entry == "__musicIdentity" {
        return to_c_string(
            music_identity::metadata(args.first().unwrap_or(&serde_json::Value::Null)).to_string(),
        );
    }
    if entry == "__pluginPhoneSource" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("phone_import_invalid_envelope".into());
        }
        return to_c_string(plugin_source_request::phone_command(engine, &args)?.to_string());
    }
    if entry == "__pluginSourceFetch" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("plugin_source_invalid_envelope".into());
        }
        return to_c_string(
            plugin_source_request::command(&engine.rt, &engine.plugin_network.workspace, &args)?
                .to_string(),
        );
    }
    if entry == "__artworkFetch" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("artwork_invalid_envelope".into());
        }
        return to_c_string(
            artwork_request::command(&engine.rt, &engine.plugin_network.workspace, &args)?
                .to_string(),
        );
    }
    if entry == "__downloadPostprocess" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("download_postprocess_invalid_envelope".into());
        }
        return download_postprocess::command(engine, &args[0]);
    }
    if entry == "__downloadDependencies" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("download_invalid_admission".into());
        }
        return to_c_string(download_source::dependencies(engine, &args[0])?.to_string());
    }
    if entry == "__downloadAdmission" {
        if !platform.is_empty() || args.len() != 1 {
            return Err("download_invalid_admission".into());
        }
        return to_c_string(download_source::admission(engine, &args[0])?.to_string());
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
                        .plugin_network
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
        let snapshot = engine
            .download_tasks
            .lock()
            .map_err(|_| "workspace_download_owner_poisoned")?
            .snapshot(request["taskLease"].as_str().unwrap_or(""));
        return to_c_string(
            audio_download::command_with_snapshot(&engine.rt, request, task.as_ref(), snapshot)?
                .to_string(),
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
        let snapshot = engine
            .download_tasks
            .lock()
            .map_err(|_| "workspace_download_owner_poisoned")?
            .snapshot(
                args.first()
                    .and_then(|r| r["taskLease"].as_str())
                    .unwrap_or(""),
            );
        return to_c_string(
            video_download::command_with_snapshot(
                &engine.rt,
                &engine.plugin_network.workspace,
                &args,
                task.as_ref(),
                snapshot,
            )?
            .to_string(),
        );
    }
    if entry == "__mvProbeSize" {
        let result = engine.rt.block_on(video_request::probe_size(
            &args,
            &engine.plugin_network.workspace,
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
    use serde_json::{Value, json};
    #[test]
    fn embedded_lyrics_abi_is_pure_in_local_and_online_workspaces() {
        let engine = engine();
        let request = json!([{
            "lines":[{"time":1.25,"lrc":"Repaired"}],"raw":"[00:50.00]Raw",
            "options":{"order":["original"],"wordByWord":false,"romanizationWordByWord":false}
        }]);
        command(engine, json!({"op":"restore","preferences":null}));
        assert!(unsafe { &*engine }.hosts.lock().unwrap().is_empty());
        let local = call(engine, "", "__exportEmbeddedLyrics", request.clone());
        let parsed = baka_plugin_host::lyric_native::parse_core(local.as_str().unwrap()).unwrap();
        assert_eq!(parsed[0].lrc, "Repaired");
        assert_eq!(parsed[0].time, 1.25);
        assert!(!parsed[0].has_word_timeline);
        transition(engine, json!({"type":"unlock","confirmed":true}));
        transition(engine, json!({"type":"switch","mode":"online"}));
        assert_eq!(
            call(engine, "", "__exportEmbeddedLyrics", request),
            local
        );
        for (platform, args) in [
            ("", json!([])),
            ("", json!([{}, {}])),
            ("test.provider", json!([{}])),
        ] {
            let platform = CString::new(platform).unwrap();
            let entry = CString::new("__exportEmbeddedLyrics").unwrap();
            let args = CString::new(args.to_string()).unwrap();
            assert!(
                unsafe { baka_call(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) }
                    .is_null()
            );
            assert_eq!(take_last_error(), "embedded_lyrics_invalid_envelope");
        }
        unsafe { baka_engine_free(engine) };
    }

    #[test]
    fn app_link_existing_abi_validates_envelope_and_stays_registry_independent() {
        let engine = engine();
        assert_eq!(
            call(engine, "", "__appLink", json!([{"uri":"bakamusic://home"}])),
            json!({"target":"home"})
        );
        assert_eq!(
            call(
                engine,
                "",
                "__appLink",
                json!([{"uri":"https://example.test"}])
            ),
            Value::Null
        );
        for (platform, args) in [
            ("", json!([])),
            ("", json!([{}, {}])),
            ("test.provider", json!([{"uri":"bakamusic://home"}])),
            ("", json!([{"uri":"bakamusic://search?keyword=%FF"}])),
            ("", json!([{"uri":"bakamusic://home","extra":1}])),
        ] {
            let platform = CString::new(platform).unwrap();
            let entry = CString::new("__appLink").unwrap();
            let args = CString::new(args.to_string()).unwrap();
            let result =
                unsafe { baka_call(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) };
            assert!(result.is_null());
            assert!(take_last_error().starts_with("app_link_invalid"));
        }
        unsafe { baka_engine_free(engine) };
    }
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

    fn json_result(ptr: *mut c_char) -> Value {
        assert!(!ptr.is_null(), "{}", take_last_error());
        let raw = unsafe { CString::from_raw(ptr) };
        serde_json::from_str(raw.to_str().unwrap()).unwrap()
    }
    fn engine() -> *mut BakaEngine {
        let config = CString::new("{}").unwrap();
        let e = unsafe { baka_engine_new(config.as_ptr()) };
        assert!(!e.is_null(), "{}", take_last_error());
        e
    }
    fn package(id: &str, name: &str, body: &str) -> Value {
        let source = format!(
            "// @baka-provider 2\nlet n=0;module.exports={{manifest:{{apiVersion:2,kind:'provider',id:{id:?},sourceId:'fixture.v1',name:{name:?},author:'Tests',version:'1.0.0',capabilities:['media.resolve'],supportedQualities:['128k']}},handlers:{{media:{{resolve:async(r,sdk)=>{{{body}}}}}}}}}"
        );
        json!({"id":id,"enabled":true,"variables":{},"source":source})
    }
    fn permit(engine: *mut BakaEngine) -> Value {
        unsafe { &*engine }
            .plugin_network
            .workspace
            .admit(baka_core::workspace::NetworkCapability::Plugin)
            .unwrap()
            .guard()
            .cache_scope()
    }
    fn restore(engine: *mut BakaEngine, mut request: Value, lazy: bool) -> Result<Value, String> {
        let token = permit(engine);
        if token.is_object() {
            request["workspacePermit"] = token;
        }
        let input = CString::new(request.to_string()).unwrap();
        unsafe { reload_plugins_impl(engine, input.as_ptr(), lazy) }.map(json_result)
    }
    fn reload(engine: *mut BakaEngine, plugins: Value) -> Result<Value, String> {
        restore(engine, json!({"plugins":plugins,"bindings":[]}), false)
    }
    fn call(engine: *mut BakaEngine, id: &str, entry: &str, args: Value) -> Value {
        let token = unsafe { &*engine }
            .plugin_network
            .workspace
            .admit(baka_core::workspace::NetworkCapability::Plugin)
            .ok()
            .map(|r| r.guard().cache_scope())
            .filter(Value::is_object);
        let args = if !id.is_empty() && token.is_some() {
            json!({"args":args,"workspacePermit":token})
        } else {
            args
        };
        let id = CString::new(id).unwrap();
        let entry = CString::new(entry).unwrap();
        let args = CString::new(args.to_string()).unwrap();
        json_result(unsafe { baka_call(engine, id.as_ptr(), entry.as_ptr(), args.as_ptr()) })
    }
    fn command(engine: *mut BakaEngine, value: Value) -> Value {
        call(
            engine,
            "",
            "__workspace",
            json!([{"version":1,"command":value}]),
        )
    }
    fn transition(engine: *mut BakaEngine, value: Value) {
        let revision = command(engine, json!({"op":"snapshot"}))["revision"].clone();
        command(
            engine,
            json!({"op":"commit","revision":revision,"transition":value}),
        );
    }
    fn online(engine: *mut BakaEngine) {
        command(engine, json!({"op":"restore","preferences":null}));
        transition(engine, json!({"type":"unlock","confirmed":true}));
        transition(engine, json!({"type":"switch","mode":"online"}));
    }
    fn catalog(engine: *mut BakaEngine) -> Value {
        json_result(unsafe { baka_plugin_catalog(engine) })
    }

    fn lx_package(engine: *mut BakaEngine, original: &str, enabled: bool) -> Value {
        let converted = call(
            engine,
            "",
            "__pluginConvertLegacyLx",
            json!([{
                "id":"registry-lx","name":"Registry LX.js","source":original,
                "enabled":enabled,"variables":{"secret":"keep"}
            }]),
        );
        json!({
            "id":converted["id"],"source":converted["source"],"enabled":enabled,
            "variables":{"secret":"keep"},"legacyLxId":"registry-lx",
            "legacyLxSource":original
        })
    }

    #[test]
    fn disabled_lx_registry_restores_cold_and_cached_without_executing_original() {
        let e = engine();
        let stopped = lx_package(e, "throw Error('disabled source executed')", false);
        let id = stopped["id"].as_str().unwrap();
        for lazy in [false, true] {
            let cold = restore(
                e,
                json!({"plugins":[package("test.keep","Keep","return 42"),stopped],"bindings":[]}),
                lazy,
            )
            .unwrap();
            assert_eq!(cold["plugins"][1]["enabled"], false);
            assert_eq!(cold["plugins"][1]["variables"], stopped["variables"]);
            assert_eq!(cold["plugins"][1]["legacyLxId"], "registry-lx");
            assert!(cold["plugins"][1]["lazySnapshot"].is_string());
            let cached =
                restore(e, json!({"plugins":cold["plugins"],"bindings":[]}), true).unwrap();
            assert_eq!(cached["plugins"], cold["plugins"]);
            assert_eq!(cached["catalog"].as_array().unwrap().len(), 1);
            assert!(!unsafe { &*e }.hosts.lock().unwrap().contains_key(id));
            assert_eq!(call(e, "test.keep", "media.resolve", json!([{}])), 42);
        }
        unsafe { baka_engine_free(e) };
    }

    #[test]
    fn disabled_lx_registry_cached_enable_failure_preserves_active_registry() {
        let e = engine();
        let stopped = lx_package(e, "throw Error('explicit enable failed')", false);
        let id = stopped["id"].as_str().unwrap();
        let initial = restore(
            e,
            json!({"plugins":[package("test.keep","Keep","return ++n"),stopped],"bindings":[]}),
            true,
        )
        .unwrap();
        assert_eq!(call(e, "test.keep", "media.resolve", json!([{}])), 1);
        let error = restore(
            e,
            json!({
                "plugins":initial["plugins"],"bindings":[],
                "activation":{"toggle":{"id":id,"enabled":true}}
            }),
            true,
        )
        .unwrap_err();
        assert!(error.contains("explicit enable failed"), "{error}");
        assert_eq!(catalog(e), initial["catalog"]);
        assert!(!unsafe { &*e }.hosts.lock().unwrap().contains_key(id));
        assert_eq!(call(e, "test.keep", "media.resolve", json!([{}])), 2);
        let retry = restore(e, json!({"plugins":initial["plugins"],"bindings":[]}), true).unwrap();
        assert_eq!(retry["plugins"], initial["plugins"]);
        unsafe { baka_engine_free(e) };
    }

    #[test]
    fn disabled_lx_registry_rejects_malformed_original_with_stale_snapshot() {
        let e = engine();
        let original = "throw Error('disabled source executed')";
        let stopped = lx_package(e, original, false);
        let initial = restore(
            e,
            json!({"plugins":[package("test.keep","Keep","return 42"),stopped],"bindings":[]}),
            true,
        )
        .unwrap();
        let mut malformed = initial["plugins"].clone();
        malformed[1]["source"] = json!(malformed[1]["source"].as_str().unwrap().replacen(
            &serde_json::to_string(original).unwrap(),
            &serde_json::to_string("const = ;").unwrap(),
            1,
        ));
        assert_ne!(malformed[1]["source"], initial["plugins"][1]["source"]);
        for lazy in [false, true] {
            assert!(restore(e, json!({"plugins":malformed,"bindings":[]}), lazy).is_err());
            assert_eq!(catalog(e), initial["catalog"]);
            assert_eq!(call(e, "test.keep", "media.resolve", json!([{}])), 42);
        }
        unsafe { baka_engine_free(e) };
    }

    #[test]
    fn disabled_lx_registry_explicit_enable_initializes_refreshed_cached_source() {
        let e = engine();
        let original = "if(env.secret!=='keep')throw Error('saved setting lost');lx.on('request',()=> 'https://fixture.invalid/kept');lx.send('inited',{sources:{tx:{actions:['musicUrl'],qualitys:['128k','flac']}}});";
        let stopped = lx_package(e, original, false);
        let id = stopped["id"].as_str().unwrap();
        let cold = restore(e, json!({"plugins":[stopped],"bindings":[]}), true).unwrap();
        assert_eq!(
            cold["plugins"][0]["metadata"]["supportedQualities"],
            json!([])
        );

        // Explicit enable first refreshes LX metadata through the source converter.
        let mut refreshed = lx_package(e, original, true);
        refreshed["enabled"] = json!(false);
        let prepared = restore(
            e,
            json!({
                "plugins":[refreshed],"bindings":[],
                "activation":{"import":{"id":id,"isNew":false}}
            }),
            true,
        )
        .unwrap();
        assert!(!unsafe { &*e }.hosts.lock().unwrap().contains_key(id));
        let enabled = restore(
            e,
            json!({
                "plugins":prepared["plugins"],"bindings":[],
                "activation":{"toggle":{"id":id,"enabled":true}}
            }),
            true,
        )
        .unwrap();
        assert_eq!(enabled["plugins"][0]["id"], id);
        assert_eq!(enabled["plugins"][0]["variables"], json!({"secret":"keep"}));
        assert_eq!(enabled["catalog"][0]["sources"], json!(["qq.v1"]));
        assert_eq!(
            enabled["catalog"][0]["supportedQualities"],
            json!(["128k", "flac"])
        );
        assert_eq!(
            call(e, "", "__startupProfile", json!([]))["runtimeStates"][id]["state"],
            "ready"
        );

        // Toggle normalization takes precedence over both the input enabled flag
        // and its formerly enabled snapshot, even when the source also changes.
        let poisoned = lx_package(e, "throw Error('disable must not initialize')", false);
        let mut disabling = enabled["plugins"].clone();
        disabling[0]["source"] = poisoned["source"].clone();
        let disabled = restore(
            e,
            json!({
                "plugins":disabling,"bindings":[],
                "activation":{"toggle":{"id":id,"enabled":false}}
            }),
            true,
        )
        .unwrap();
        assert_eq!(disabled["plugins"][0]["enabled"], false);
        assert_eq!(disabled["catalog"], json!([]));
        assert!(unsafe { &*e }.hosts.lock().unwrap().is_empty());
        unsafe { baka_engine_free(e) };
    }

    #[test]
    fn ordinary_v2_registry_cached_enable_remains_deferred() {
        let e = engine();
        let initial = reload(e, json!([package("test.lazy", "Lazy", "return 42")])).unwrap();
        let disabled = restore(
            e,
            json!({
                "plugins":initial["plugins"],"bindings":[],
                "activation":{"toggle":{"id":"test.lazy","enabled":false}}
            }),
            true,
        )
        .unwrap();
        assert_eq!(disabled["catalog"], json!([]));
        restore(
            e,
            json!({
                "plugins":disabled["plugins"],"bindings":[],
                "activation":{"toggle":{"id":"test.lazy","enabled":true}}
            }),
            true,
        )
        .unwrap();
        assert_eq!(
            call(e, "", "__startupProfile", json!([]))["runtimeStates"]["test.lazy"]["state"],
            "pending"
        );
        unsafe { baka_engine_free(e) };
    }

    #[test]
    fn lazy_restore_routes_playback_without_loading_unrelated_plugins() {
        let e = engine();
        let initial = reload(
            e,
            json!([
                package(
                    "test.active",
                    "Active",
                    "return {url:'https://example.test/audio.mp3'}"
                ),
                package("test.unused", "Unused", "return 9")
            ]),
        )
        .unwrap();
        restore(e, json!({"plugins":initial["plugins"],"bindings":[]}), true).unwrap();
        let profile = call(e, "", "__startupProfile", json!([]));
        assert_eq!(profile["runtimeStates"]["test.active"]["state"], "pending");
        assert_eq!(profile["runtimeStates"]["test.unused"]["state"], "pending");
        let resolved = call(
            e,
            "test.active",
            "__playbackResolve",
            json!([{"providerId":"test.active","track":{"providerId":"test.active","kind":"music","id":"1","title":"One"},"preferred":"128k","fallback":false}]),
        );
        assert_eq!(resolved["source"]["url"], "https://example.test/audio.mp3");
        let profile = call(e, "", "__startupProfile", json!([]));
        assert_eq!(profile["runtimeStates"]["test.active"]["state"], "ready");
        assert_eq!(profile["runtimeStates"]["test.unused"]["state"], "pending");
        unsafe { baka_engine_free(e) };
    }
    #[test]
    fn workspace_cancels_inflight_reload_without_installing_late_catalog() {
        let e = engine();
        online(e);
        let original =
            reload(e, json!([package("test.keep", "Keep", "return 1")])).unwrap()["catalog"]
                .clone();
        let token = permit(e);
        let address = e as usize;
        let mut late = package("test.late", "Late", "return 2");
        late["source"] = json!(format!(
            "{};console.log('loading');setTimeout(()=>{{}},3600000)",
            late["source"].as_str().unwrap()
        ));
        let worker = std::thread::spawn(move || {
            let request = CString::new(
                json!({"plugins":[late],"bindings":[],"workspacePermit":token}).to_string(),
            )
            .unwrap();
            unsafe { reload_plugins_impl(address as *mut BakaEngine, request.as_ptr(), false) }
                .err()
                .unwrap()
        });
        let native = unsafe { &*e };
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(5);
        while !native
            .plugin_lifecycle
            .observed_hosts()
            .iter()
            .any(|h| !h.logs().is_empty())
        {
            assert!(std::time::Instant::now() < deadline);
            std::thread::yield_now();
        }
        transition(e, json!({"type":"switch","mode":"local"}));
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(5);
        while !worker.is_finished() {
            assert!(std::time::Instant::now() < deadline);
            std::thread::yield_now();
        }
        assert!(worker.join().unwrap().contains("plugin_host_stopped"));
        transition(e, json!({"type":"switch","mode":"online"}));
        assert_eq!(catalog(e), original);
        assert_eq!(call(e, "test.keep", "media.resolve", json!([{}])), 1);
        unsafe { baka_engine_free(e) };
    }
    #[test]
    fn workspace_stops_registry_preserves_catalog_and_rebuilds_only_on_demand() {
        let e = engine();
        online(e);
        let original = reload(
            e,
            json!([
                package("test.active", "Active", "return ++n"),
                package("test.other", "Other", "return 9")
            ]),
        )
        .unwrap()["catalog"]
            .clone();
        assert_eq!(call(e, "test.active", "media.resolve", json!([{}])), 1);
        let native = unsafe { &*e };
        let old = native.hosts.lock().unwrap()["test.active"].clone();
        let old_host = old.ready_host().unwrap();
        let token = permit(e);
        transition(e, json!({"type":"switch","mode":"local"}));
        assert_eq!(catalog(e), original);
        assert_eq!(
            call(e, "", "__startupProfile", json!([]))["runtimeStates"]["test.active"]["state"],
            "stopped"
        );
        assert!(
            native
                .rt
                .block_on(old_host.call_entry("media.resolve", &[json!({})]))
                .is_err()
        );
        let empty = CString::new("{\"plugins\":[],\"bindings\":[]}").unwrap();
        assert!(unsafe { baka_restore_plugins(e, empty.as_ptr()) }.is_null());
        assert_eq!(catalog(e), original);
        transition(e, json!({"type":"switch","mode":"online"}));
        let stale =
            CString::new(json!({"plugins":[],"bindings":[],"workspacePermit":token}).to_string())
                .unwrap();
        assert!(unsafe { baka_restore_plugins(e, stale.as_ptr()) }.is_null());
        assert_eq!(take_last_error(), "workspace_request_expired");
        assert!(unsafe { baka_restore_plugins(e, empty.as_ptr()) }.is_null());
        assert_eq!(take_last_error(), "workspace_permit_required");
        let states = call(e, "", "__startupProfile", json!([]));
        assert_eq!(states["runtimeStates"]["test.active"]["state"], "pending");
        assert_eq!(states["runtimeStates"]["test.other"]["state"], "pending");
        assert!(native.rt.block_on(old.get(native.rt.clone())).is_err());
        assert_eq!(call(e, "test.active", "media.resolve", json!([{}])), 1);
        assert_eq!(call(e, "test.active", "media.resolve", json!([{}])), 2);
        assert_eq!(catalog(e), original);
        unsafe { baka_engine_free(e) };
    }
    #[test]
    fn empty_install_replace_failure_rollback_remove() {
        let e = engine();
        assert_eq!(json_result(unsafe { baka_platforms(e) }), json!([]));
        let mut plugin = package(
            "test.custom",
            "Custom Music",
            "return {url:'https://example.test/'+r.entity.id+'/'+r.quality,headers:{Referer:'https://example.test'}}",
        );
        plugin["srcUrl"] = json!("https://example.test/arbitrary.js");
        let first = reload(e, json!([plugin])).unwrap();
        assert_eq!(first["catalog"][0]["displayName"], "Custom Music");
        assert_eq!(
            first["catalog"][0]["capabilities"],
            json!(["media.resolve"])
        );
        let duplicate = package("test.duplicate", "Duplicate", "return 42");
        assert!(reload(e, json!([duplicate.clone(), duplicate])).is_err());
        let mut bad = package("test.broken", "Broken", "return 0");
        bad["source"] = json!("// @baka-provider 2\nthrow Error('bad plugin')");
        assert!(reload(e, json!([bad])).is_err());
        assert_eq!(catalog(e), first["catalog"]);
        assert_eq!(
            call(
                e,
                "test.custom",
                "media.resolve",
                json!([{"entity":{"id":42},"quality":"master"}])
            )["url"],
            "https://example.test/42/master"
        );
        assert_eq!(reload(e, json!([])).unwrap()["catalog"], json!([]));
        unsafe { baka_engine_free(e) };
    }
    #[test]
    fn registry_order_is_native_and_rejects_invalid_permutations() {
        let e = engine();
        let initial = reload(
            e,
            json!([
                package("test.z", "Z", "return 1"),
                package("test.a", "A", "return 2")
            ]),
        )
        .unwrap();
        assert_eq!(initial["catalog"][0]["id"], "test.z");
        assert_eq!(
            json_result(unsafe { baka_platforms(e) }),
            json!(["test.z", "test.a"])
        );
        let order = CString::new("[\"test.a\",\"test.z\"]").unwrap();
        assert_eq!(
            json_result(unsafe { baka_reorder_plugins(e, order.as_ptr()) })[0]["id"],
            "test.a"
        );
        for bad in [
            json!(["test.a", "test.a"]),
            json!(["test.a"]),
            json!(["test.a", "test.missing"]),
        ] {
            let bad = CString::new(bad.to_string()).unwrap();
            assert!(unsafe { baka_reorder_plugins(e, bad.as_ptr()) }.is_null());
            assert_eq!(
                json_result(unsafe { baka_platforms(e) }),
                json!(["test.a", "test.z"])
            );
        }
        unsafe { baka_engine_free(e) };
    }
    #[test]
    fn strict_sources_reject_old_execution_and_sanitize_non_script_responses() {
        let e = engine();
        for source in [
            "module.exports={platform:'Old'}",
            "lx.send('inited',{})",
            "globalThis[String.fromCharCode(108,120)].send('inited',{})",
            "const value=1",
            "{\"error\":\"private-token\"}",
            "<!DOCTYPE html><html>private-token</html>",
        ] {
            let mut bad = package("test.bad", "Bad", "return 0");
            bad["source"] = json!(source);
            let error = reload(e, json!([bad])).unwrap_err();
            assert!(!error.contains("private-token"), "{error}");
            assert!(!error.contains("plugin-kind:auto"), "{error}");
            assert_eq!(catalog(e), json!([]));
        }
        unsafe { baka_engine_free(e) };
    }
    #[test]
    fn resolver_bindings_validate_kinds_protocols_and_disabled_updates_atomically() {
        let e = engine();
        let mut provider = package("cc.baka.qq", "Same", "return 1");
        provider["source"] = json!(
            provider["source"]
                .as_str()
                .unwrap()
                .replace(
                    "capabilities:['media.resolve']",
                    "capabilities:['media.prepare','media.resolve']"
                )
                .replace("fixture.v1", "qq.v1")
                .replace("media:{resolve:", "media:{prepare:r=>r,resolve:")
        );
        let mut resolver = package(
            "test.resolver",
            "Same",
            "return {url:'https://example.test/selected'}",
        );
        resolver["source"] = json!(
            resolver["source"]
                .as_str()
                .unwrap()
                .replace("kind:'provider'", "kind:'resolver'")
                .replace("sourceId:'fixture.v1'", "sources:['qq.v1']")
        );
        let binding = json!([{"providerId":"cc.baka.qq","resolverId":"test.resolver"}]);
        let initial = restore(
            e,
            json!({"plugins":[provider.clone(),resolver.clone()],"bindings":binding}),
            false,
        )
        .unwrap();
        assert_eq!(initial["bindings"], binding);
        assert_eq!(initial["catalog"].as_array().unwrap().len(), 2);
        let mut disabled = resolver.clone();
        disabled["enabled"] = json!(false);
        let mut incompatible = resolver.clone();
        incompatible["source"] = json!(
            incompatible["source"]
                .as_str()
                .unwrap()
                .replace("qq.v1", "other.v1")
        );
        for plugins in [
            json!([provider.clone(), disabled]),
            json!([provider.clone(), incompatible]),
            json!([provider.clone()]),
        ] {
            assert!(restore(e, json!({"plugins":plugins,"bindings":binding}), false).is_err());
            assert_eq!(catalog(e), initial["catalog"]);
            assert_eq!(
                *unsafe { &*e }.bindings.lock().unwrap(),
                serde_json::from_value::<Vec<baka_core::plugin_contract::ResolverBinding>>(
                    binding.clone()
                )
                .unwrap()
            );
        }
        // Reject app-ineligible identities even when the generic protocol matches.
        for (id, source) in [
            ("lyra.mesh.qq", "qq.v1"),
            ("org.bakamusic.qq", "qq.v1"),
            ("test.provider", "qq.v1"),
            ("cc.baka", "qq.v1"),
            ("cc.bakax.qq", "qq.v1"),
            ("cc.baka.qq.forged", "qq.v1"),
            ("cc.baka.soda.other", "catalog.custom-v2"),
        ] {
            let mut candidate = provider.clone();
            candidate["id"] = json!(id);
            candidate["source"] = json!(
                candidate["source"]
                    .as_str()
                    .unwrap()
                    .replace("cc.baka.qq", id)
                    .replace("qq.v1", source)
            );
            let mut matching_resolver = resolver.clone();
            matching_resolver["source"] = json!(
                matching_resolver["source"]
                    .as_str()
                    .unwrap()
                    .replace("qq.v1", source)
            );
            let error = restore(
                e,
                json!({"plugins":[candidate, matching_resolver],
                "bindings":[{"providerId":id,"resolverId":"test.resolver"}]}),
                false,
            )
            .unwrap_err();
            assert!(error.contains("not eligible"), "{id}: {error}");
            assert_eq!(catalog(e), initial["catalog"]);
            assert_eq!(
                serde_json::to_value(&*unsafe { &*e }.bindings.lock().unwrap()).unwrap(),
                binding
            );
        }
        assert!(restore(e,json!({"plugins":[provider,resolver],"bindings":[{"providerId":"test.resolver","resolverId":"cc.baka.qq"}]}),false).is_err());
        assert_eq!(catalog(e), initial["catalog"]);
        unsafe { baka_engine_free(e) };
    }
    #[test]
    fn public_series_restore_and_route_media_using_independent_source_protocols() {
        let e = engine();
        for (series, source) in [
            ("am", "am.v1"),
            ("bilibili", "bilibili.v2"),
            ("soda", "catalog.custom-v2"),
            ("future-series", "new.protocol.v3"),
            ("qq", "wy.v2"),
        ] {
            let id = format!("cc.baka.{series}");
            let mut provider = package(
                &id,
                "Catalog",
                "throw Error('selected resolver must own media resolution')",
            );
            provider["source"] = json!(
                provider["source"]
                    .as_str()
                    .unwrap()
                    .replace("fixture.v1", source)
                    .replace(
                        "capabilities:['media.resolve']",
                        "capabilities:['media.prepare','media.resolve']"
                    )
                    .replace(
                        "media:{resolve:",
                        "media:{prepare:r=>({entityId:r.entity.id,sourceId:r.sourceId,quality:r.quality}),resolve:"
                    )
            );
            let mut resolver = package(
                "test.resolver",
                "Resolver",
                "return {url:'https://example.test/selected.mp3',providerId:r.providerId,sourceId:r.sourceId,entity:r.entity,quality:r.quality,context:r.context}",
            );
            resolver["source"] = json!(
                resolver["source"]
                    .as_str()
                    .unwrap()
                    .replace("kind:'provider'", "kind:'resolver'")
                    .replace("sourceId:'fixture.v1'", &format!("sources:[{source:?}]"))
            );
            let bindings = json!([{"providerId":id,"resolverId":"test.resolver"}]);
            let input = CString::new(
                json!({"plugins":[provider,resolver],"bindings":bindings}).to_string(),
            )
            .unwrap();
            let installed = json_result(unsafe { baka_restore_plugins(e, input.as_ptr()) });
            assert_eq!(installed["bindings"], bindings);
            assert_eq!(installed["catalog"][0]["sourceId"], source);

            // Repeat the public restore with validated snapshots before routing.
            let cached = CString::new(
                json!({"plugins":installed["plugins"],"bindings":bindings}).to_string(),
            )
            .unwrap();
            let restored = json_result(unsafe { baka_restore_plugins(e, cached.as_ptr()) });
            assert_eq!(restored["bindings"], bindings);
            let profile = call(e, "", "__startupProfile", json!([]));
            assert_eq!(profile["runtimeStates"][&id]["state"], "pending");
            assert_eq!(
                profile["runtimeStates"]["test.resolver"]["state"],
                "pending"
            );

            for entity_id in [json!(42), json!("0042")] {
                let entity = json!({"providerId":id,"kind":"music","id":entity_id});
                let result = call(
                    e,
                    &id,
                    "media.resolve",
                    json!([{"entity":entity,"quality":"128k"}]),
                );
                assert_eq!(
                    result,
                    json!({
                        "url":"https://example.test/selected.mp3",
                        "providerId":id,"sourceId":source,"entity":entity,"quality":"128k",
                        "context":{"entityId":entity_id,"sourceId":source,"quality":"128k"}
                    })
                );
            }
        }
        unsafe { baka_engine_free(e) };
    }
    #[test]
    fn parallel_reload_keeps_registry_order_and_reports_per_plugin_timing() {
        let e = engine();
        let ids = ["test.first", "test.second", "test.third", "test.fourth"];
        let plugins = ids
            .iter()
            .map(|id| package(id, id, "return 1"))
            .collect::<Vec<_>>();
        let loaded = reload(e, json!(plugins)).unwrap();
        let actual = loaded["catalog"]
            .as_array()
            .unwrap()
            .iter()
            .map(|p| p["id"].as_str().unwrap())
            .collect::<Vec<_>>();
        assert_eq!(actual, ids);
        assert_eq!(json_result(unsafe { baka_platforms(e) }), json!(ids));
        let profile = call(e, "", "__startupProfile", json!([]));
        let actual = profile["plugins"]
            .as_array()
            .unwrap()
            .iter()
            .map(|p| p["id"].as_str().unwrap())
            .collect::<Vec<_>>();
        assert_eq!(actual, ids);
        for field in ["pluginLoadMs", "pluginSumMs", "reloadMs"] {
            assert!(profile[field].as_f64().unwrap() > 0.);
        }
        assert_eq!(
            profile["workers"].as_u64().unwrap() as usize,
            load_worker_count(4)
        );
        unsafe { baka_engine_free(e) };
    }
    #[test]
    fn catalog_failure_does_not_publish_replacement_hosts() {
        let e = engine();
        let first =
            reload(e, json!([package("test.keep", "Keep", "return 42")])).unwrap()["catalog"]
                .clone();
        for tail in [
            "Object.defineProperty(module.exports.manifest,'author',{enumerable:true,get(){throw Error('bad catalog')}})",
            "module.exports.manifest.extra=1n",
        ] {
            let mut bad = package("test.bad", "Bad", "return 0");
            bad["source"] = json!(format!("{};{tail}", bad["source"].as_str().unwrap()));
            assert!(reload(e, json!([bad])).is_err());
            assert_eq!(catalog(e), first);
            assert_eq!(call(e, "test.keep", "media.resolve", json!([{}])), 42);
        }
        unsafe { baka_engine_free(e) };
    }
    #[test]
    fn duplicate_package_ids_reject_but_duplicate_display_names_are_independent() {
        let e = engine();
        let plugins = json!([
            package("test.a", "Same", "return 1"),
            package("test.b", "Same", "return 2")
        ]);
        let first = reload(e, plugins.clone()).unwrap()["catalog"].clone();
        assert_eq!(first.as_array().unwrap().len(), 2);
        assert_eq!(call(e, "test.a", "media.resolve", json!([{}])), 1);
        assert_eq!(call(e, "test.b", "media.resolve", json!([{}])), 2);
        let mut duplicate = plugins;
        duplicate[1]["id"] = json!("test.a");
        assert!(reload(e, duplicate).is_err());
        assert_eq!(catalog(e), first);
        unsafe { baka_engine_free(e) };
    }
    #[test]
    fn worker_count_is_bounded_and_handles_empty_registry() {
        assert_eq!(load_worker_count(0), 0);
        assert_eq!(load_worker_count(1), 1);
        assert!((1..=4).contains(&load_worker_count(64)));
    }
    #[test]
    fn parallel_reload_reports_lowest_index_failure_and_keeps_old_registry() {
        let e = engine();
        let original =
            reload(e, json!([package("test.keep", "Keep", "return 42")])).unwrap()["catalog"]
                .clone();
        let mut second = package("test.b", "B", "return 1");
        second["source"] = json!("// @baka-provider 2\nthrow Error('second is broken')");
        let mut third = package("test.c", "C", "return 2");
        third["source"] = json!("// @baka-provider 2\nthrow Error('third is broken')");
        let error = reload(
            e,
            json!([package("test.a", "A", "return 0"), second, third]),
        )
        .unwrap_err();
        assert!(error.contains("second is broken"), "{error}");
        assert!(!error.contains("third is broken"), "{error}");
        assert_eq!(catalog(e), original);
        unsafe { baka_engine_free(e) };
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

/// Canonical storage normalization without a plugin engine or SQLite writer.
/// # Safety
/// `input` must point to a null-terminated UTF-8 JSON command.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_entity_storage_codec(input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        let input = unsafe { read_str(input, "entity storage") }?;
        let value = serde_json::from_str(&input).map_err(|e| e.to_string())?;
        to_c_string(entity_storage::command(value)?.to_string())
    });
    match result {
        Ok(Ok(value)) => value,
        Ok(Err(error)) => {
            set_last_error(error);
            std::ptr::null_mut()
        }
        Err(_) => {
            set_last_error("Entity storage normalization panicked".into());
            std::ptr::null_mut()
        }
    }
}

/// Versioned backup serialization, independent of plugin/workspace lifetime.
/// # Safety
/// `input` must point to a null-terminated UTF-8 JSON command.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_backup_codec(input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        let input = unsafe { read_str(input, "backup codec") }?;
        let value = serde_json::from_str(&input).map_err(|e| e.to_string())?;
        to_c_string(baka_core::backup::command_encoded(&value)?)
    });
    match result {
        Ok(Ok(value)) => value,
        Ok(Err(error)) => {
            set_last_error(error);
            std::ptr::null_mut()
        }
        Err(_) => {
            set_last_error("Backup codec panicked".into());
            std::ptr::null_mut()
        }
    }
}
