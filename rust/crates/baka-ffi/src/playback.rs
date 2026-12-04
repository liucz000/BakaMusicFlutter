//! Playback source policy and request lifetime belong to Rust. The platform
//! player consumes only the resolved URL/headers and the final track identity.
mod installed;
use installed::PlatformPlayback;

use super::RegisteredPlugin;
use super::{BakaEngine, quality_request::ORDER};
use baka_core::workspace::{NetworkCapability, Permit};
use baka_plugin_host::workspace_transport::WorkspaceRequestGuard;
use serde::Serialize;
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    sync::{
        Arc, Mutex,
        atomic::{AtomicU64, Ordering},
    },
    time::{Duration, Instant},
};
use tokio::sync::watch;

use super::read_cache::SOURCE_TTL;
const MAX_CACHE: usize = 32;
const TOTAL_BUDGET: Duration = Duration::from_secs(30);
// Metadata hydration runs independently; media resolution caps each quality
// candidate separately so fallback can finish within the overall deadline.
const ATTEMPT_BUDGET: Duration = Duration::from_secs(8);
const MEDIA_BUDGET: Duration = Duration::from_secs(3);

// Match complete known diagnostics only. Arbitrary plugin/network text can
// contain signed URLs, headers or account data, even when it resembles a code.
fn resolution_error_code(error: &str) -> &'static str {
    match error {
        "media.resolve timed out" => "media_resolve_timeout",
        "media.prepare timed out" => "media_prepare_timeout",
        "plugin_failure:quality_unavailable" => "quality_unavailable",
        "provider is unavailable" | "bound resolver is unavailable" => "resolver_unavailable",
        "Playback request superseded" | "workspace_request_expired" => "request_expired",
        "PCM workers busy" => "pcm_workers_busy",
        "Failed to decrypt QMC ekey" | "Invalid QMC ekey" => "media_decryption_failed",
        "AV3A original read timed out" => "av3a_read_timeout",
        "AV3A original read failed" | "AV3A original unavailable" => "av3a_read_failed",
        "AV3A source changed length" | "AV3A source representation changed" => {
            "av3a_source_changed"
        }
        "AV3A object/HOA playback requires an explicit output mapping"
        | "Unsupported AV3A speaker layout" => "av3a_layout_unsupported",
        "AV3A MP4 edit lists unsupported"
        | "AV3A MP4 edit rate unsupported"
        | "Unsupported AV3A MP4 edit version" => "av3a_edits_unsupported",
        "Invalid AV3A MP4 edit list"
        | "Invalid AV3A MP4 edit count"
        | "Invalid AV3A MP4 edit media time"
        | "Invalid AV3A MP4 edit duration"
        | "Invalid AV3A MP4 edit timescale"
        | "AV3A MP4 edit exceeds coded samples"
        | "Empty AV3A MP4 edit presentation" => "av3a_edits_invalid",
        "no AV3A audio track" => "av3a_track_missing",
        "invalid AV3A packet/CRC" => "av3a_packet_invalid",
        "container/frame format mismatch" => "av3a_format_mismatch",
        "a bounded strong ASCII ETag is required" => "range_etag_required",
        "HTTP representation ETag changed" => "range_etag_changed",
        "HTTP range or body length mismatch" => "range_length_mismatch",
        "encoded range bodies are unsupported" => "range_encoding_unsupported",
        "range metadata byte limit" => "range_metadata_limit",
        "AV3A preparation worker failed" => "av3a_worker_failed",
        _ => "unclassified",
    }
}

fn resolution_timing(
    stage: &'static str,
    quality: &str,
    elapsed: Duration,
    error: Option<&str>,
) -> Value {
    let mut timing = json!({
        "stage":stage, "ms":elapsed.as_millis(), "ok":error.is_none(),
        "quality":if ORDER.contains(&quality) { quality } else { "custom" },
    });
    if let Some(error) = error {
        timing["errorCode"] = json!(resolution_error_code(error));
    }
    timing
}

#[derive(Serialize)]
// Match the original json! request's insertion order: it is part of the key
// while serde_json's preserve_order feature is enabled at the FFI boundary.
struct PrefetchKey<'a> {
    track: &'a Value,
    #[serde(rename = "providerId")]
    provider_id: &'a Value,
    preferred: &'a Value,
    token: Option<u64>,
    prefetch: bool,
    #[serde(rename = "softwareFlac")]
    software_flac: &'a Value,
}

struct Cached {
    created: Instant,
    value: Value,
}
struct SourceGeneration {
    generation: u64,
    consumers: usize,
}
struct SourceFlight<'a> {
    cache: &'a Mutex<SourceCache>,
    key: String,
    generation: u64,
}
impl Drop for SourceFlight<'_> {
    fn drop(&mut self) {
        let mut cache = self.cache.lock().unwrap_or_else(|p| p.into_inner());
        if let Some(entry) = cache.generations.get_mut(&self.key) {
            entry.consumers -= 1;
            if entry.consumers == 0 {
                cache.generations.remove(&self.key);
            }
        }
    }
}
#[derive(Default)]
struct SourceCache {
    completed: HashMap<String, Cached>,
    generations: HashMap<String, SourceGeneration>,
    sequence: u64,
}
pub struct Playback {
    revision: AtomicU64,
    generation: watch::Sender<u64>,
    sources: Mutex<SourceCache>,
    prefetched: Mutex<Option<String>>,
    platform: Mutex<PlatformPlayback>,
    selection: Mutex<()>,
}
impl Default for Playback {
    fn default() -> Self {
        Self {
            revision: AtomicU64::new(0),
            generation: watch::channel(0).0,
            sources: Mutex::new(SourceCache::default()),
            prefetched: Mutex::new(None),
            platform: Mutex::new(PlatformPlayback::default()),
            selection: Mutex::new(()),
        }
    }
}
impl Playback {
    pub(super) async fn selected<T>(
        &self,
        token: u64,
        budget: Duration,
        timeout_message: &'static str,
        work: impl std::future::Future<Output = Result<T, String>>,
    ) -> Result<T, String> {
        let mut selection = self.subscribe();
        if token != *selection.borrow() {
            return Err("Playback request superseded".into());
        }
        let result = tokio::select! {
            biased;
            _ = selection.changed() => return Err("Playback request superseded".into()),
            result = tokio::time::timeout(budget, work) => result.map_err(|_| timeout_message.to_owned())?,
        };
        if token != *selection.borrow() {
            return Err("Playback request superseded".into());
        }
        result
    }
    pub(super) fn subscribe(&self) -> watch::Receiver<u64> {
        self.generation.subscribe()
    }
    pub fn begin(&self) -> u64 {
        let _selection = self.selection.lock().unwrap_or_else(|p| p.into_inner());
        let mut token = 0;
        self.generation.send_modify(|value| {
            *value += 1;
            token = *value;
        });
        *self.prefetched.lock().unwrap_or_else(|p| p.into_inner()) = None;
        // Never hold the platform registry lock while entering workspace policy.
        let old = {
            let mut platform = self.platform.lock().unwrap_or_else(|p| p.into_inner());
            platform.prepared = None;
            platform.installed.take()
        };
        if let Some(old) = old {
            let _ = old.guard.release_current_stream(&old.token.to_string());
        }
        token
    }
    pub fn invalidate(&self) {
        self.revision.fetch_add(1, Ordering::SeqCst);
        self.begin();
        self.sources
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .completed
            .clear();
    }
}

pub fn progress(engine: &BakaEngine, input: &Value) -> Value {
    if !engine.plugin_network.workspace.allowed() {
        return Value::Null;
    }
    let remaining =
        input["durationMs"].as_i64().unwrap_or(0) - input["positionMs"].as_i64().unwrap_or(0);
    if input["playing"] != true || !(1..=20000).contains(&remaining) {
        return Value::Null;
    }
    let token = input["token"].as_u64();
    if token != Some(*engine.playback.generation.borrow()) {
        return Value::Null;
    }
    let queue = engine.queue.lock().unwrap_or_else(|p| p.into_inner());
    let Some(next) = queue.next_track() else {
        return Value::Null;
    };
    if next["providerId"] == "__local_library__" {
        return Value::Null;
    }
    let key = serde_json::to_string(&PrefetchKey {
        track: next,
        provider_id: &next["providerId"],
        preferred: &input["preferred"],
        token,
        prefetch: true,
        software_flac: &input["softwareFlac"],
    })
    .expect("a serde_json::Value prefetch key is always serializable");
    let mut previous = engine
        .playback
        .prefetched
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    if previous.as_ref() == Some(&key) {
        return Value::Null;
    }
    *previous = Some(key);
    drop(previous);
    json!({"track":next,"providerId":next["providerId"],"preferred":input["preferred"],"token":token,"prefetch":true,"softwareFlac":input["softwareFlac"]})
}
fn cached(cache: &Mutex<SourceCache>, key: &str, ttl: Duration) -> Option<Value> {
    let mut cache = cache.lock().unwrap_or_else(|p| p.into_inner());
    cache
        .completed
        .retain(|_, entry| entry.created.elapsed() < ttl);
    cache.completed.get(key).map(|entry| entry.value.clone())
}
fn begin_source<'a>(
    cache: &'a Mutex<SourceCache>,
    key: &str,
    fresh: bool,
) -> Result<SourceFlight<'a>, String> {
    let mut state = cache.lock().unwrap_or_else(|p| p.into_inner());
    if !state.generations.contains_key(key) && state.generations.len() >= 96 {
        return Err("remote_read_capacity".into());
    }
    let generation = if !fresh {
        state.generations.get(key).map(|entry| entry.generation)
    } else {
        None
    };
    let generation = generation.unwrap_or_else(|| {
        state.sequence = state.sequence.wrapping_add(1);
        state.sequence
    });
    let entry = state
        .generations
        .entry(key.to_owned())
        .or_insert(SourceGeneration {
            generation,
            consumers: 0,
        });
    entry.generation = generation;
    entry.consumers += 1;
    if fresh {
        state.completed.remove(key);
    }
    Ok(SourceFlight {
        cache,
        key: key.to_owned(),
        generation,
    })
}

fn remember(
    cache: &Mutex<SourceCache>,
    key: String,
    generation: u64,
    value: Value,
) -> Result<(), String> {
    let mut cache = cache.lock().unwrap_or_else(|p| p.into_inner());
    if cache.generations.get(&key).map(|entry| entry.generation) != Some(generation) {
        return Err("remote_read_superseded".into());
    }
    if cache.completed.len() >= MAX_CACHE {
        if let Some(oldest) = cache
            .completed
            .iter()
            .min_by_key(|(_, entry)| entry.created)
            .map(|(key, _)| key.clone())
        {
            cache.completed.remove(&oldest);
        }
    }
    cache.completed.insert(
        key,
        Cached {
            created: Instant::now(),
            value,
        },
    );
    Ok(())
}
fn plugin<'a>(catalog: &'a [Value], id: &str) -> Option<&'a Value> {
    catalog.iter().find(|p| p["id"] == id)
}
fn strings(value: &Value) -> Vec<String> {
    value
        .as_array()
        .map(|a| {
            a.iter()
                .filter_map(Value::as_str)
                .map(str::to_owned)
                .collect()
        })
        .unwrap_or_default()
}
fn ladder(preferred: &str) -> Vec<String> {
    match ORDER.iter().position(|q| *q == preferred) {
        Some(i) => ORDER[i..].iter().map(|q| q.to_string()).collect(),
        None => std::iter::once(preferred.to_owned())
            .chain(ORDER.iter().map(|q| q.to_string()))
            .collect(),
    }
}
fn qualities(track: &Value, provider: &Value, preferred: &str) -> Vec<String> {
    let supported = strings(&provider["supportedQualities"]);
    let mut available: Vec<_> = track["qualities"]
        .as_object()
        .filter(|map| !map.is_empty())
        .map(|map| map.keys().cloned().collect())
        .unwrap_or_default();
    if available.is_empty()
        && let Some(map) = track["source"].as_object()
    {
        available = map
            .iter()
            .filter(|(_, v)| !v["url"].is_null() || !v["size"].is_null())
            .map(|(k, _)| k.clone())
            .collect();
    }
    if !available.is_empty() {
        if supported.iter().any(|quality| quality == preferred)
            && !available.iter().any(|quality| quality == preferred)
        {
            available.push(preferred.to_owned());
        }
        return available;
    }
    supported
}
struct Request<'a> {
    engine: &'a BakaEngine,
    hosts: HashMap<String, Arc<RegisteredPlugin>>,
    catalog: Vec<Value>,
    bindings: Vec<baka_core::plugin_contract::ResolverBinding>,
    preferred: String,
    software_flac: bool,
    fresh: bool,
    guard: WorkspaceRequestGuard,
    token: Option<u64>,
    prefetch: bool,
    started: Instant,
    timings: Vec<Value>,
}
impl Request<'_> {
    fn record_timing(
        &mut self,
        stage: &'static str,
        quality: &str,
        elapsed: Duration,
        error: Option<&str>,
    ) {
        // The same bounded fields enter returned timings and release logs.
        let timing = resolution_timing(stage, quality, elapsed, error);
        let mut diagnostic = timing.clone();
        diagnostic["request"] = json!(self.token);
        diagnostic["prefetch"] = json!(self.prefetch);
        baka_logging::record(
            "INFO",
            "playback",
            "Resolver",
            "Playback resolution stage finished",
            &diagnostic.to_string(),
        );
        self.timings.push(timing);
    }

    async fn try_track(&mut self, provider: &Value, raw: &Value) -> Result<Value, String> {
        // Start details alongside URL work, never ahead of lyrics or as a
        // prerequisite for a playable search result. Some providers need a
        // hydrated hash/token; retry with details only after the direct attempt.
        let host = provider["id"]
            .as_str()
            .and_then(|id| self.hosts.get(id))
            .cloned();
        let input = raw.clone();
        let rt = self.engine.rt.clone();
        let guard = self.guard.clone();
        let policy = if self.fresh {
            super::read_cache::Policy::Refresh
        } else {
            super::read_cache::Policy::PreferCache
        };
        // Separate tasks retain independent wakeups when a URL timeout cancels
        // its QuickJS promise. Abort the metadata task on every exit path.
        struct PendingInfo(tokio::task::JoinHandle<Option<Value>>);
        impl Drop for PendingInfo {
            fn drop(&mut self) {
                self.0.abort();
            }
        }
        let mut info = PendingInfo(tokio::spawn(async move {
            let slot = host?;
            tokio::time::timeout(
                ATTEMPT_BUDGET,
                super::metadata_request::get_policy(&slot, rt, &input, policy, &guard),
            )
            .await
            .ok()?
            .ok()
        }));
        let original = self.try_track_raw(provider, raw).await;
        if let Ok(mut result) = original {
            // Use enrichment already available, without waiting for slow
            // metadata after a playable source has completed.
            if info.0.is_finished() {
                if let Some(delta) = (&mut info.0).await.ok().flatten() {
                    super::quality_request::merge_metadata(&mut result["track"], delta);
                }
            }
            return Ok(result);
        }
        let info = (&mut info.0).await.ok().flatten();
        if let Some(Value::Object(fields)) = info {
            let mut enriched = raw.clone();
            super::quality_request::merge_metadata(&mut enriched, Value::Object(fields));
            if enriched != *raw {
                return self.try_track_raw(provider, &enriched).await;
            }
        }
        original
    }
    async fn try_track_raw(&mut self, provider: &Value, raw: &Value) -> Result<Value, String> {
        // Metadata is fetched independently by the playback UI. URL providers,
        // including LX routes, receive the original track without waiting for it.
        let track = raw.clone();
        let allowed = qualities(&track, provider, &self.preferred);
        let mut last = "no supported quality at or below preference".to_owned();
        for quality in ladder(&self.preferred)
            .into_iter()
            .filter(|q| allowed.is_empty() || allowed.contains(q))
        {
            let request = json!({"entity":track,"quality":quality});
            let started = Instant::now();
            let result = super::plugin_media::resolve_media(
                self.engine,
                &self.hosts,
                &self.bindings,
                provider["id"].as_str().ok_or("missing provider id")?,
                &request,
                MEDIA_BUDGET,
                &self.guard,
            )
            .await;
            self.record_timing(
                "media.resolve",
                &quality,
                started.elapsed(),
                result.as_ref().err().map(String::as_str),
            );
            match result {
                Ok((source, target, args)) => {
                    let source = if baka_proxy::apple::is_source(&source) {
                        let slot = target.clone();
                        match super::apple_playback::resolve(
                            self.engine,
                            slot,
                            source,
                            &[args],
                            &self.guard,
                        )
                        .await
                        {
                            Ok(source) => source,
                            Err(error) => {
                                last = error;
                                continue;
                            }
                        }
                    } else {
                        source
                    };
                    let valid = source["url"]
                        .as_str()
                        .and_then(|url| reqwest::Url::parse(url).ok())
                        .is_some_and(|u| {
                            matches!(u.scheme(), "http" | "https") && u.host_str().is_some()
                        });
                    if !valid {
                        last = "plugin returned no playable URL".into();
                        continue;
                    }
                    let started = Instant::now();
                    let prepared = match self
                        .engine
                        .media_proxy
                        .get_or_try_init(baka_proxy::MediaProxy::start)
                        .await
                    {
                        Ok(proxy) => match proxy.resolve(source).await {
                            Ok(mut source) => {
                                // Requested quality remains a discovery hint; shared native
                                // preparation validates the actual container and codec.
                                if source.get("quality").is_none() {
                                    source["quality"] = json!(quality);
                                }
                                proxy
                                    .prepare_playback_with_policy(source, self.software_flac)
                                    .await
                            }
                            other => other,
                        },
                        Err(e) => Err(e),
                    };
                    self.record_timing(
                        "prepareSource",
                        &quality,
                        started.elapsed(),
                        prepared.as_ref().err().map(String::as_str),
                    );
                    match prepared {
                        Ok(mut source) => {
                            // Providers can fulfill a request at a lower quality
                            // (e.g. a preview/SEO URL). Preserve their result rather
                            // than labelling the stream with the requested format.
                            let actual_quality = source["quality"]
                                .as_str()
                                .filter(|q| !q.trim().is_empty())
                                .unwrap_or(&quality)
                                .to_owned();
                            if let Some(proxy) = self.engine.media_proxy.get() {
                                if !self.guard.cache_scope().is_null() {
                                    source = proxy.protect_playback(source, &self.guard)?;
                                } else {
                                    proxy.bind_playback_policy(&source, &self.guard)?;
                                }
                            }
                            return Ok(
                                json!({"source":source,"quality":actual_quality,"requestedQuality":quality,
                                    "providerKind":target.metadata["kind"],
                                    "track":track,"providerId":provider["id"]}),
                            );
                        }
                        Err(e) => last = e,
                    }
                }
                Err(e) => last = e,
            }
        }
        Err(last)
    }
    async fn run(
        &mut self,
        platform: &str,
        track: &Value,
        _fallback: bool,
    ) -> Result<Value, String> {
        let provider = plugin(&self.catalog, platform)
            .cloned()
            .ok_or("provider is unavailable")?;
        self.try_track(&provider, track).await
    }
}

pub async fn resolve(engine: &BakaEngine, args: &[Value]) -> Result<Value, String> {
    let input = args.first().ok_or("missing playback request")?;
    if input.get("platform").is_some() {
        return Err("playback_legacy_provider_alias".into());
    }
    if input["providerId"] == "__local_library__" {
        return Err("local_playback_requires_library_resolver".into());
    }
    let permit: Option<Permit> = input
        .get("permit")
        .map(|value| serde_json::from_value(value.clone()))
        .transpose()
        .map_err(|_| "playback_invalid_permit")?;
    let admission = engine
        .plugin_network
        .workspace
        .admit_platform(NetworkCapability::Stream, permit.as_ref())?;
    let guard = admission.guard();
    let result = admission
        .run(resolve_admitted(engine, args, &guard))
        .await?;
    engine
        .playback
        .prepare_installation(engine, input, &result, &guard)?;
    Ok(result)
}

async fn resolve_admitted(
    engine: &BakaEngine,
    args: &[Value],
    guard: &WorkspaceRequestGuard,
) -> Result<Value, String> {
    let input = args.first().ok_or("missing playback request")?;
    let track =
        baka_core::entity_snapshot::canonicalize(input.get("track").ok_or("missing track")?)?;
    let track = &track;
    let platform = input["providerId"].as_str().ok_or("missing providerId")?;
    if track["providerId"] != platform {
        return Err("playback_provider_identity_mismatch".into());
    }
    if platform == "__local_library__" {
        return Err("local_playback_requires_library_resolver".into());
    }
    let preferred = input["preferred"].as_str().unwrap_or("master");
    let token = input["token"].as_u64();
    let (hosts, catalog, bindings, revision) = {
        // Registry replacement is atomic; never hold this guard across I/O.
        let _registry = engine.operation.lock().unwrap_or_else(|p| p.into_inner());
        (
            engine
                .hosts
                .lock()
                .unwrap_or_else(|p| p.into_inner())
                .clone(),
            engine
                .catalog
                .lock()
                .unwrap_or_else(|p| p.into_inner())
                .clone(),
            engine
                .bindings
                .lock()
                .unwrap_or_else(|p| p.into_inner())
                .clone(),
            engine.playback.revision.load(Ordering::SeqCst),
        )
    };
    let mut cancellation = engine.playback.generation.subscribe();
    if token.is_some_and(|t| t != *cancellation.borrow()) {
        return Err("Playback request superseded".into());
    }
    let mut accounts: Vec<_> = hosts
        .iter()
        .map(|(id, slot)| (id.clone(), slot.account_revision.load(Ordering::Acquire)))
        .collect();
    accounts.sort_by(|a, b| a.0.cmp(&b.0));
    let key = json!([
        guard.cache_scope(),
        accounts,
        revision,
        platform,
        track,
        preferred,
        input["fallback"] != false,
        input["softwareFlac"]
    ])
    .to_string();
    if input["fresh"] != true
        && let Some(mut result) = cached(&engine.playback.sources, &key, SOURCE_TTL)
    {
        for (id, revision) in &accounts {
            hosts[id].publish_account(*revision, || Ok(()))?;
        }
        result["cacheHit"] = json!(true);
        result["elapsedMs"] = json!(0);
        result["timings"] = json!([]);
        return Ok(result);
    }
    let source_generation = begin_source(&engine.playback.sources, &key, input["fresh"] == true)?;
    let mut request = Request {
        engine,
        hosts,
        catalog,
        bindings,
        preferred: preferred.to_owned(),
        software_flac: input["softwareFlac"] == true,
        fresh: input["fresh"] == true,
        guard: guard.clone(),
        token,
        prefetch: input["prefetch"] == true,
        started: Instant::now(),
        timings: Vec::new(),
    };
    let fallback = input["fallback"] != false && input["prefetch"] != true;
    let result = tokio::select! {
        result = tokio::time::timeout(TOTAL_BUDGET, request.run(platform, track, fallback)) => result.map_err(|_| "Playback resolution exceeded 30 seconds".to_owned())?,
        _ = cancellation.changed(), if token.is_some() => return Err("Playback request superseded".into()),
    };
    let mut result = result?;
    if token.is_some_and(|t| t != *cancellation.borrow()) {
        return Err("Playback request superseded".into());
    }
    result["cacheHit"] = json!(false);
    result["elapsedMs"] = json!(request.started.elapsed().as_millis());
    result["timings"] = json!(request.timings);
    for (id, revision) in &accounts {
        request.hosts[id].publish_account(*revision, || Ok(()))?;
    }
    guard.publish(|| {
        remember(
            &engine.playback.sources,
            key,
            source_generation.generation,
            result.clone(),
        )
    })?;
    Ok(result)
}

#[cfg(test)]
#[path = "playback_performance_tests.rs"]
mod performance_tests;

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn source_refresh_fences_prior_publication_and_capacity_preserves_live_sources() {
        let cache = Mutex::new(SourceCache::default());
        let old = begin_source(&cache, "same", false).unwrap();
        let refresh = begin_source(&cache, "same", true).unwrap();
        assert_eq!(
            remember(&cache, "same".into(), old.generation, json!(1)).unwrap_err(),
            "remote_read_superseded"
        );
        remember(&cache, "same".into(), refresh.generation, json!(2)).unwrap();
        assert_eq!(cached(&cache, "same", SOURCE_TTL).unwrap(), 2);
        drop(old);
        drop(refresh);
        assert!(cache.lock().unwrap().generations.is_empty());
        let flights: Vec<_> = (0..96)
            .map(|i| begin_source(&cache, &i.to_string(), false).unwrap())
            .collect();
        assert_eq!(
            begin_source(&cache, "overflow", false).err().unwrap(),
            "remote_read_capacity"
        );
        remember(&cache, "0".into(), flights[0].generation, json!("usable")).unwrap();
        drop(flights);
        assert!(cache.lock().unwrap().generations.is_empty());
    }
    #[test]
    fn borrowed_prefetch_key_matches_the_original_owned_request_encoding() {
        let track = json!({
            "providerId":"org.example.music",
            "kind":"music",
            "id":7,
            "title":"Track",
            "metadata":{"providerId":"opaque","nested":[1,"two"]}
        });
        let input = json!({
            "preferred":"flac",
            "softwareFlac":true
        });
        let token = Some(41);
        let borrowed = serde_json::to_string(&PrefetchKey {
            track: &track,
            provider_id: &track["providerId"],
            preferred: &input["preferred"],
            token,
            prefetch: true,
            software_flac: &input["softwareFlac"],
        })
        .unwrap();
        let original = json!({
            "track":track,
            "providerId":track["providerId"],
            "preferred":input["preferred"],
            "token":token,
            "prefetch":true,
            "softwareFlac":input["softwareFlac"]
        })
        .to_string();
        assert_eq!(borrowed, original);
        assert_eq!(
            borrowed,
            r#"{"track":{"providerId":"org.example.music","kind":"music","id":7,"title":"Track","metadata":{"providerId":"opaque","nested":[1,"two"]}},"providerId":"org.example.music","preferred":"flac","token":41,"prefetch":true,"softwareFlac":true}"#
        );
    }

    #[test]
    fn resolution_diagnostics_allowlist_codes_and_redact_provider_content() {
        for (error, expected) in [
            ("media.resolve timed out", "media_resolve_timeout"),
            ("media.prepare timed out", "media_prepare_timeout"),
            (
                "AV3A object/HOA playback requires an explicit output mapping",
                "av3a_layout_unsupported",
            ),
            (
                "a bounded strong ASCII ETag is required",
                "range_etag_required",
            ),
            ("invalid AV3A packet/CRC", "av3a_packet_invalid"),
            ("AV3A MP4 edit rate unsupported", "av3a_edits_unsupported"),
            ("Invalid AV3A MP4 edit timescale", "av3a_edits_invalid"),
            ("AV3A MP4 edit exceeds coded samples", "av3a_edits_invalid"),
        ] {
            let timing = resolution_timing(
                "prepareSource",
                "atmos_pro",
                Duration::from_millis(37),
                Some(error),
            );
            assert_eq!(
                timing,
                json!({"stage":"prepareSource", "quality":"atmos_pro", "ms":37,
                "ok":false, "errorCode":expected})
            );
        }
        let secret =
            "https://private.test/audio?token=secret Authorization: bearer secret".repeat(10000);
        for error in [
            secret.as_str(),
            "media.resolve timed out https://private.test/?token=secret",
            "plugin_failure:quality_unavailable token=secret",
        ] {
            let timing = resolution_timing("prepareSource", &secret, Duration::ZERO, Some(error));
            assert_eq!(timing["quality"], "custom");
            assert_eq!(timing["errorCode"], "unclassified");
            assert!(timing.to_string().len() < 150);
            assert!(!timing.to_string().contains("secret"));
        }
        let success = resolution_timing("media.resolve", "atmos_plus", Duration::ZERO, None);
        assert_eq!(success["quality"], "atmos_plus");
        assert_eq!(success["ok"], true);
        assert!(success.get("errorCode").is_none());
    }

    #[test]
    fn policy_preserves_quality_order_and_duration_contract() {
        assert_eq!(ladder("320k"), ["320k", "192k", "128k", "96k"]);
        assert_eq!(ladder("custom").len(), ORDER.len() + 1);
        assert_eq!(ladder("dolby")[..3], ["dolby", "dts", "vinyl"]);
        assert_eq!(
            ladder("master")[..4],
            ["master", "atmos_pro", "atmos_plus", "atmos"]
        );
        assert_eq!(
            ladder("atmos_pro")[..3],
            ["atmos_pro", "atmos_plus", "atmos"]
        );
    }
    #[test]
    fn exact_routing_and_quality_metadata() {
        let p = json!({"id":"org.bakamusic.qq","displayName":"QQ音乐","supportedQualities":["flac","128k"]});
        assert_eq!(
            plugin(std::slice::from_ref(&p), "org.bakamusic.qq"),
            Some(&p)
        );
        for unrelated in [
            "QQ音乐",
            "qq音乐",
            "qq",
            "网易云音乐",
            "酷狗音乐",
            "酷我音乐",
            "咪咕音乐",
            "卍-QQ",
        ] {
            assert_eq!(plugin(std::slice::from_ref(&p), unrelated), None);
        }
        assert_eq!(
            qualities(&json!({"source":{"hires":{"size":42}}}), &p, "hires"),
            ["hires"]
        );
        assert_eq!(
            qualities(
                &json!({"source":{"128k":{"url":"https://example.test/audio"}}}),
                &p,
                "flac"
            ),
            ["128k", "flac"]
        );
    }
}
