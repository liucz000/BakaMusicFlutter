//! Playback source policy and request lifetime belong to Rust. The platform
//! player consumes only the resolved URL/headers and the final track identity.
mod installed;
use installed::PlatformPlayback;

use super::RegisteredPlugin;
use super::{BakaEngine, quality_request::ORDER};
use baka_core::workspace::{NetworkCapability, Permit};
use baka_plugin_host::workspace_transport::WorkspaceRequestGuard;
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

const SOURCE_TTL: Duration = Duration::from_secs(45);
const MAX_CACHE: usize = 32;
const TOTAL_BUDGET: Duration = Duration::from_secs(30);
const ATTEMPT_BUDGET: Duration = Duration::from_secs(8);
const MEDIA_BUDGET: Duration = Duration::from_secs(3);

struct Cached {
    created: Instant,
    value: Value,
}
pub struct Playback {
    revision: AtomicU64,
    generation: watch::Sender<u64>,
    sources: Mutex<HashMap<String, Cached>>,
    prefetched: Mutex<Option<String>>,
    platform: Mutex<PlatformPlayback>,
    selection: Mutex<()>,
}
impl Default for Playback {
    fn default() -> Self {
        Self {
            revision: AtomicU64::new(0),
            generation: watch::channel(0).0,
            sources: Mutex::new(HashMap::new()),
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
            .clear();
    }
}

pub fn progress(engine: &BakaEngine, input: &Value) -> Value {
    if !engine.lx_network.workspace.allowed() {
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
    if next["platform"] == "__local_library__" {
        return Value::Null;
    }
    let request = json!({"track":next["raw"],"platform":next["platform"],"preferred":input["preferred"],"lx":input["lx"],"token":token,"prefetch":true,"fallback":true,"softwareFlac":input["softwareFlac"]});
    let key = request.to_string();
    let mut previous = engine
        .playback
        .prefetched
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    if previous.as_ref() == Some(&key) {
        return Value::Null;
    }
    *previous = Some(key);
    request
}
fn cached(cache: &Mutex<HashMap<String, Cached>>, key: &str, ttl: Duration) -> Option<Value> {
    let mut cache = cache.lock().unwrap_or_else(|p| p.into_inner());
    cache.retain(|_, entry| entry.created.elapsed() < ttl);
    cache.get(key).map(|entry| entry.value.clone())
}
fn remember(cache: &Mutex<HashMap<String, Cached>>, key: String, value: Value) {
    let mut cache = cache.lock().unwrap_or_else(|p| p.into_inner());
    if cache.len() >= MAX_CACHE
        && let Some(oldest) = cache
            .iter()
            .min_by_key(|(_, entry)| entry.created)
            .map(|(key, _)| key.clone())
    {
        cache.remove(&oldest);
    }
    cache.insert(
        key,
        Cached {
            created: Instant::now(),
            value,
        },
    );
}
fn text(value: &Value) -> String {
    value.as_str().map(str::to_owned).unwrap_or_else(|| {
        if value.is_null() {
            String::new()
        } else {
            value.to_string()
        }
    })
}
fn source_code(name: &str) -> Option<&'static str> {
    match name.trim().to_lowercase().as_str() {
        "qq音乐" => Some("tx"),
        "网易云音乐" => Some("wy"),
        "酷狗音乐" => Some("kg"),
        "酷我音乐" => Some("kw"),
        "咪咕音乐" => Some("mg"),
        _ => None,
    }
}
fn plugin<'a>(catalog: &'a [Value], platform: &str) -> Option<&'a Value> {
    catalog
        .iter()
        .find(|p| p["id"] == platform || p["platform"] == platform)
        .or_else(|| {
            catalog.iter().find(|p| {
                p["kind"] != "lx"
                    && source_code(platform).is_some()
                    && source_code(platform) == source_code(p["platform"].as_str().unwrap_or(""))
            })
        })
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
fn qualities(
    track: &Value,
    provider: &Value,
    lx: Option<(&Value, &str)>,
    preferred: &str,
) -> Vec<String> {
    if let Some((lx, source)) = lx {
        return strings(&lx["sources"][source]["qualities"]);
    }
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
fn duration(track: &Value) -> Option<f64> {
    baka_core::duration_ms_from_metadata(track).map(|milliseconds| milliseconds as f64)
}
fn same_song(a: &Value, b: &Value) -> bool {
    match (duration(a), duration(b)) {
        (Some(a), Some(b)) => (a - b).abs() <= 10000.,
        _ => true,
    }
}
fn artist_name(v: &Value) -> String {
    if let Some(a) = v.as_array() {
        return a.first().map(artist_name).unwrap_or_default();
    }
    if v.is_object() {
        return text(
            v.get("name")
                .or_else(|| v.get("artistName"))
                .or_else(|| v.get("singerName"))
                .unwrap_or(&Value::Null),
        );
    }
    text(v)
}
fn keyword(track: &Value) -> String {
    let title = text(
        track
            .get("title")
            .or_else(|| track.get("name"))
            .unwrap_or(&Value::Null),
    );
    let artist = ["artists", "singerList", "artist"]
        .iter()
        .map(|key| artist_name(&track[*key]))
        .find(|s| !s.is_empty())
        .unwrap_or_default();
    format!("{title} {artist}").trim().to_owned()
}

struct Request<'a> {
    engine: &'a BakaEngine,
    hosts: HashMap<String, Arc<RegisteredPlugin>>,
    catalog: Vec<Value>,
    lx: Option<String>,
    preferred: String,
    software_flac: bool,
    guard: WorkspaceRequestGuard,
    token: Option<u64>,
    prefetch: bool,
    started: Instant,
    timings: Vec<Value>,
}
impl Request<'_> {
    fn record_timing(&mut self, timing: Value) {
        // Only native stage names, numbers and flags enter release diagnostics.
        // Provider metadata, media URLs, headers and errors may contain secrets.
        baka_logging::record(
            "INFO",
            "playback",
            "Resolver",
            "Playback resolution stage finished",
            &json!({
                "request": self.token,
                "prefetch": self.prefetch,
                "stage": timing["stage"],
                "ms": timing["ms"],
                "ok": timing["ok"],
            })
            .to_string(),
        );
        self.timings.push(timing);
    }

    async fn call(
        &mut self,
        provider: &Value,
        entry: &str,
        args: &[Value],
        budget: Duration,
    ) -> Result<Value, String> {
        let id = provider["id"].as_str().ok_or("missing provider ID")?;
        let host = self.hosts.get(id).ok_or("provider was removed")?;
        let started = Instant::now();
        let result = async {
            let host = tokio::time::timeout(budget, host.get(self.engine.rt.clone()))
                .await
                .map_err(|_| format!("{entry} initialization timed out"))??;
            if entry == "getMediaSource" && provider["kind"] == "lx" {
                return host
                    .resolve_lx_media_with_source_budget(args, budget)
                    .await
                    .map_err(|e| e.to_string());
            }
            tokio::time::timeout(
                budget.saturating_sub(started.elapsed()),
                host.call_entry(entry, args),
            )
            .await
            .map_err(|_| format!("{entry} timed out"))?
            .map_err(|e| e.to_string())
        }
        .await;
        self.record_timing(json!({"stage":entry,"provider":id,"ms":started.elapsed().as_millis(),"ok":result.is_ok()}));
        result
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
                super::metadata_request::get(&slot, rt, &[input], &guard),
            )
            .await
            .ok()?
            .ok()
        }));
        let original = self.try_track_raw(provider, raw).await;
        if original.is_ok() {
            return original;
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
        let lx = self
            .lx
            .as_deref()
            .and_then(|id| plugin(&self.catalog, id))
            .cloned();
        let code = source_code(provider["platform"].as_str().unwrap_or(""));
        let route = lx
            .as_ref()
            .zip(code)
            .filter(|(lx, code)| lx["kind"] == "lx" && lx["sources"][*code].is_object());
        let allowed = qualities(&track, provider, route, &self.preferred);
        let mut last = "no supported quality at or below preference".to_owned();
        for quality in ladder(&self.preferred)
            .into_iter()
            .filter(|q| allowed.is_empty() || allowed.contains(q))
        {
            let mut args = vec![track.clone(), json!(quality)];
            let target = if let Some((lx, code)) = route {
                args.push(json!(code));
                lx
            } else {
                provider
            };
            match self
                .call(target, "getMediaSource", &args, MEDIA_BUDGET)
                .await
            {
                Ok(source) => {
                    let source = if baka_proxy::apple::is_source(&source) {
                        let Some(slot) = target["id"]
                            .as_str()
                            .and_then(|id| self.hosts.get(id))
                            .cloned()
                        else {
                            last = "Apple Music provider is unavailable".into();
                            continue;
                        };
                        match super::apple_playback::resolve(
                            self.engine,
                            slot,
                            source,
                            &args,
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
                    let dtsx = source["quality"].as_str().unwrap_or(&quality) == "dts";
                    let prepared = if dtsx
                        || self.software_flac
                        || baka_proxy::MediaProxy::needs_proxy(&source)
                        || !self.guard.cache_scope().is_null()
                    {
                        match self
                            .engine
                            .media_proxy
                            .get_or_try_init(baka_proxy::MediaProxy::start)
                            .await
                        {
                            Ok(proxy) => match proxy.resolve(source).await {
                                Ok(source) if dtsx => proxy.prepare_dtsx_playback(source).await,
                                Ok(source) if self.software_flac => {
                                    proxy.prepare_playback(source).await
                                }
                                other => other,
                            },
                            Err(e) => Err(e),
                        }
                    } else {
                        Ok(source)
                    };
                    self.record_timing(json!({"stage":"prepareSource","ms":started.elapsed().as_millis(),"ok":prepared.is_ok()}));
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
                                    "providerKind":if route.is_some() { "lx" } else { "native" },
                                    "track":track,"platform":provider["platform"]}),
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
        fallback: bool,
    ) -> Result<Value, String> {
        let provider = plugin(&self.catalog, platform).cloned().unwrap_or_else(|| {
            // Imported tracks may outlive their original plugin. A selected LX
            // source or another search provider can still make them playable.
            json!({"id":platform,"platform":platform,"methods":[],"supportedQualities":[]})
        });
        let first_error = match self.try_track(&provider, track).await {
            Ok(result) => return Ok(result),
            Err(e) => e,
        };
        if !fallback {
            return Err(first_error);
        }
        let query = keyword(track);
        if query.is_empty() {
            return Err(first_error);
        }
        let candidates: Vec<_> = self
            .catalog
            .iter()
            .filter(|p| {
                p["id"] != provider["id"]
                    && p["kind"] != "lx"
                    && strings(&p["methods"]).iter().any(|m| m == "search")
            })
            .cloned()
            .collect();
        for other in candidates {
            let Ok(result) = self
                .call(
                    &other,
                    "search",
                    &[json!(query), json!(1), json!("music")],
                    ATTEMPT_BUDGET,
                )
                .await
            else {
                continue;
            };
            if let Some(tracks) = result["data"].as_array() {
                for candidate in tracks
                    .iter()
                    .filter(|v| v.is_object())
                    .take(3)
                    .filter(|v| same_song(track, v))
                {
                    if let Ok(result) = self.try_track(&other, candidate).await {
                        return Ok(result);
                    }
                }
            }
        }
        Err(format!("All playback sources failed: {first_error}"))
    }
}

pub async fn resolve(engine: &BakaEngine, args: &[Value]) -> Result<Value, String> {
    let input = args.first().ok_or("missing playback request")?;
    if input["platform"] == "__local_library__" {
        return Err("local_playback_requires_library_resolver".into());
    }
    let permit: Option<Permit> = input
        .get("permit")
        .map(|value| serde_json::from_value(value.clone()))
        .transpose()
        .map_err(|_| "playback_invalid_permit")?;
    let admission = engine
        .lx_network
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
    let track = input
        .get("track")
        .filter(|v| v.is_object())
        .ok_or("missing track")?;
    let platform = input["platform"].as_str().ok_or("missing platform")?;
    if platform == "__local_library__" {
        return Err("local_playback_requires_library_resolver".into());
    }
    let preferred = input["preferred"].as_str().unwrap_or("master");
    let token = input["token"].as_u64();
    let (hosts, catalog, revision) = {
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
            engine.playback.revision.load(Ordering::SeqCst),
        )
    };
    let mut cancellation = engine.playback.generation.subscribe();
    if token.is_some_and(|t| t != *cancellation.borrow()) {
        return Err("Playback request superseded".into());
    }
    let key = json!([
        guard.cache_scope(),
        revision,
        platform,
        track,
        preferred,
        input["lx"],
        input["fallback"],
        input["softwareFlac"]
    ])
    .to_string();
    if input["fresh"] == true {
        engine
            .playback
            .sources
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .remove(&key);
    }
    if input["fresh"] != true
        && let Some(mut result) = cached(&engine.playback.sources, &key, SOURCE_TTL)
    {
        result["cacheHit"] = json!(true);
        result["elapsedMs"] = json!(0);
        result["timings"] = json!([]);
        return Ok(result);
    }
    let mut request = Request {
        engine,
        hosts,
        catalog,
        lx: input["lx"].as_str().map(str::to_owned),
        preferred: preferred.to_owned(),
        software_flac: input["softwareFlac"] == true,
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
    guard.publish(|| {
        remember(&engine.playback.sources, key, result.clone());
        Ok(())
    })?;
    Ok(result)
}

#[cfg(test)]
mod tests {
    use super::*;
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
        assert!(same_song(
            &json!({"duration":240}),
            &json!({"durationMs":250000})
        ));
        assert!(!same_song(
            &json!({"duration":240}),
            &json!({"duration_ms":250001})
        ));
        assert!(same_song(&json!({}), &json!({"duration":800})));
        assert!(same_song(
            &json!({"duration":"04:00"}),
            &json!({"interval":240})
        ));
        assert!(!same_song(
            &json!({"duration":"04:00"}),
            &json!({"interval":300})
        ));
        assert!(same_song(
            &json!({"duration":10800}),
            &json!({"duration_ms":10800000})
        ));
        assert_eq!(
            keyword(&json!({"name":"Song","artists":[{"name":"Singer"}]})),
            "Song Singer"
        );
    }
    #[test]
    fn lx_routing_and_quality_metadata() {
        let p = json!({"id":"native-id","platform":"QQ音乐","supportedQualities":["flac","128k"]});
        assert_eq!(plugin(std::slice::from_ref(&p), "QQ音乐"), Some(&p));
        assert_eq!(plugin(std::slice::from_ref(&p), "qq音乐"), Some(&p));
        assert_eq!(plugin(std::slice::from_ref(&p), "qq"), None);
        assert_eq!(source_code("QQ音乐"), Some("tx"));
        assert_eq!(source_code("网易云音乐"), Some("wy"));
        assert_eq!(source_code("酷狗音乐"), Some("kg"));
        assert_eq!(source_code("酷我音乐"), Some("kw"));
        assert_eq!(source_code("咪咕音乐"), Some("mg"));
        assert_eq!(source_code("qq"), None);
        assert_eq!(source_code("网易云"), None);
        assert_eq!(source_code("酷狗"), None);
        assert_eq!(source_code("卍-QQ"), None);
        let lx = json!({"sources":{"tx":{"qualities":["320k"]}}});
        assert_eq!(
            qualities(
                &json!({"qualities":{"master":{}}}),
                &p,
                Some((&lx, "tx")),
                "master"
            ),
            ["320k"]
        );
        assert_eq!(
            qualities(&json!({"source":{"hires":{"size":42}}}), &p, None, "hires"),
            ["hires"]
        );
        assert_eq!(
            qualities(
                &json!({"source":{"128k":{"url":"https://example.test/audio"}}}),
                &p,
                None,
                "flac"
            ),
            ["128k", "flac"]
        );
    }
}
