//! Bounded successful reads; weak flights are owned only by their consumers.
use futures_util::{
    FutureExt,
    future::{BoxFuture, Shared, WeakShared},
};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

pub(super) type Work = BoxFuture<'static, Result<Value, String>>;
#[path = "read_store.rs"]
pub(super) mod store;
#[derive(Clone, Copy, Default, Debug, PartialEq, Eq)]
pub(super) enum Policy {
    #[default]
    PreferCache,
    Refresh,
}
impl Policy {
    pub(super) fn parse(value: Option<&Value>) -> Result<Self, String> {
        match value {
            None | Some(Value::Null) => Ok(Self::PreferCache),
            Some(Value::String(v)) if v == "preferCache" => Ok(Self::PreferCache),
            Some(Value::String(v)) if v == "refresh" => Ok(Self::Refresh),
            _ => Err("invalid cachePolicy".into()),
        }
    }
    pub(super) fn options(value: Option<&Value>) -> Result<Self, String> {
        match value {
            None | Some(Value::Null) => Ok(Self::PreferCache),
            Some(Value::Object(v)) => Self::parse(v.get("cachePolicy")),
            _ => Err("invalid read options".into()),
        }
    }
}
pub(super) const ENTITY_TTL: Duration = Duration::from_secs(300);
// Lyrics remain usable until an explicit refresh or context invalidation.
pub(super) const LYRIC_TTL: Duration = Duration::MAX;
pub(super) const DISCOVERY_TTL: Duration = Duration::from_secs(300);
pub(super) const SEARCH_TTL: Duration = Duration::from_secs(60);
pub(super) const COMMENT_TTL: Duration = Duration::from_secs(30);
pub(super) const SOURCE_TTL: Duration = Duration::from_secs(45);
const CAPACITY: usize = 96;
pub(super) const MAX_VALUE_BYTES: usize = 16 * 1024 * 1024;
const MAX_CACHE_BYTES: usize = 64 * 1024 * 1024;
fn json_bytes(value: &Value) -> usize {
    struct Counter(usize);
    impl std::io::Write for Counter {
        fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
            self.0 = self.0.saturating_add(bytes.len());
            Ok(bytes.len())
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }
    let mut counter = Counter(0);
    if serde_json::to_writer(&mut counter, value).is_err() {
        return usize::MAX;
    }
    counter.0
}
struct Completed {
    value: Value,
    bytes: usize,
    expires: Option<Instant>,
    persisted: bool,
}
struct Entry {
    generation: u64,
    touched: Instant,
    completed: Option<Completed>,
    retired: bool,
    ordinary: Option<WeakShared<Work>>,
    refresh: Option<WeakShared<Work>>,
}
#[derive(Default)]
struct State {
    sequence: u64,
    entries: HashMap<String, Entry>,
}
#[derive(Clone)]
pub(super) struct Cache(Arc<Mutex<State>>, usize, Arc<tokio::sync::Semaphore>);
impl Default for Cache {
    fn default() -> Self {
        Self::bounded(CAPACITY)
    }
}
fn pending(weak: &Option<WeakShared<Work>>) -> Option<Shared<Work>> {
    weak.as_ref()?
        .upgrade()
        .filter(|work| work.peek().is_none())
}
fn trim(state: &mut State, capacity: usize) {
    loop {
        let count = state
            .entries
            .values()
            .filter(|e| e.completed.is_some() || e.retired)
            .count();
        let bytes = state
            .entries
            .values()
            .filter_map(|e| e.completed.as_ref())
            .map(|v| v.bytes)
            .sum::<usize>();
        if count <= capacity && bytes <= MAX_CACHE_BYTES {
            break;
        }
        let oldest = state
            .entries
            .iter()
            .filter(|(_, e)| e.completed.is_some() || e.retired)
            .min_by_key(|(_, e)| e.touched)
            .map(|(key, _)| key.clone());
        let Some(oldest) = oldest else {
            break;
        };
        state.entries.get_mut(&oldest).unwrap().completed = None;
        state.entries.get_mut(&oldest).unwrap().retired = false;
    }
    state.entries.retain(|_, e| {
        e.completed.is_some()
            || e.retired
            || pending(&e.ordinary).is_some()
            || pending(&e.refresh).is_some()
    });
}

fn transport_failure(error: &str) -> bool {
    let text = error.to_ascii_lowercase();
    if [
        "workspace",
        "account",
        "registry",
        "superseded",
        "retired",
        "cancel",
        "auth",
        "permission",
        "forbidden",
        "401",
        "403",
    ]
    .iter()
    .any(|word| text.contains(word))
    {
        return false;
    }
    [
        "offline",
        "network",
        "timeout",
        "timed out",
        "deadline",
        "connection",
        "socket",
        "dns",
        "unreachable",
        "transport",
        "fetch failed",
        "http 500",
        "http 502",
        "http 503",
        "http 504",
    ]
    .iter()
    .any(|word| text.contains(word))
}
impl Cache {
    /// Read and install a durable seed under the same publication fence. No
    /// previously read body can escape this lock and resurrect a retired row.
    pub(super) fn hydrate(
        &self,
        key: &str,
        ttl: Duration,
        accept: fn(&Value) -> bool,
        load: impl FnOnce() -> Option<(Value, Duration)>,
    ) {
        let mut state = self.0.lock().unwrap_or_else(|p| p.into_inner());
        if state.entries.get(key).is_some_and(|e| {
            e.completed.is_some()
                || e.retired
                || pending(&e.ordinary).is_some()
                || pending(&e.refresh).is_some()
        }) {
            return;
        }
        let Some((value, remaining)) = load().filter(|(v, _)| accept(v)) else {
            return;
        };
        let bytes = json_bytes(&value);
        if bytes > MAX_VALUE_BYTES {
            return;
        }
        let now = Instant::now();
        let entry = state
            .entries
            .entry(key.to_owned())
            .or_insert_with(|| Entry {
                generation: 0,
                touched: now,
                completed: None,
                retired: false,
                ordinary: None,
                refresh: None,
            });
        entry.touched = now;
        entry.completed = Some(Completed {
            value,
            bytes,
            persisted: true,
            expires: now.checked_add(remaining.min(ttl)),
        });
        trim(&mut state, self.1);
    }
    #[cfg(test)]
    fn join_seeded(
        &self,
        key: String,
        policy: Policy,
        ttl: Duration,
        accept: fn(&Value) -> bool,
        seed: Option<(Value, Duration)>,
        create: impl FnOnce() -> Result<Work, String>,
    ) -> Result<Shared<Work>, String> {
        self.hydrate(&key, ttl, accept, || seed);
        self.join(key, policy, ttl, accept, create)
    }
    #[cfg(test)]
    pub(super) fn needs_seed(&self, key: &str) -> bool {
        let state = self.0.lock().unwrap_or_else(|p| p.into_inner());
        state.entries.get(key).is_none_or(|e| {
            e.completed.is_none()
                && !e.retired
                && pending(&e.ordinary).is_none()
                && pending(&e.refresh).is_none()
        })
    }
    pub(super) fn publish_retired(&self, key: &str, publish: impl FnOnce() -> bool) {
        let mut state = self.0.lock().unwrap_or_else(|p| p.into_inner());
        if let Some(entry) = state.entries.get_mut(key) {
            if entry.retired && publish() {
                entry.retired = false;
            }
        }
    }
    pub(super) fn publish_fetched_value(
        &self,
        key: &str,
        value: &Value,
        publish: impl FnOnce(Duration) -> bool,
    ) {
        let mut state = self.0.lock().unwrap_or_else(|p| p.into_inner());
        if let Some(completed) = state
            .entries
            .get_mut(key)
            .and_then(|e| e.completed.as_mut())
        {
            if !completed.persisted && completed.value == *value {
                let remaining = completed
                    .expires
                    .map(|at| at.saturating_duration_since(Instant::now()))
                    .unwrap_or(Duration::MAX);
                completed.persisted = publish(remaining);
            }
        }
    }
    // Hold the publication fence through a durable write so an ordinary result
    // cannot overwrite a refresh which has already completed.
    pub(super) fn publish_value(&self, key: &str, value: &Value, publish: impl FnOnce()) {
        let state = self.0.lock().unwrap_or_else(|p| p.into_inner());
        if state
            .entries
            .get(key)
            .and_then(|e| e.completed.as_ref())
            .is_some_and(|completed| completed.value == *value)
        {
            publish();
        }
    }
    pub(super) fn bounded(capacity: usize) -> Self {
        Self(
            Arc::default(),
            capacity.max(1),
            Arc::new(tokio::sync::Semaphore::new(capacity.clamp(1, 16))),
        )
    }
    pub(super) fn join(
        &self,
        key: String,
        policy: Policy,
        ttl: Duration,
        accept: fn(&Value) -> bool,
        create: impl FnOnce() -> Result<Work, String>,
    ) -> Result<Shared<Work>, String> {
        let mut state = self.0.lock().unwrap_or_else(|p| p.into_inner());
        let now = Instant::now();
        state.entries.retain(|_, e| {
            e.completed.is_some()
                || e.retired
                || pending(&e.ordinary).is_some()
                || pending(&e.refresh).is_some()
        });
        if let Some(entry) = state.entries.get_mut(&key) {
            entry.touched = now;
            if let Some(work) = pending(&entry.refresh) {
                // The refresh owner observes its result/error; other readers
                // can keep using the prior body while that operation runs.
                if policy == Policy::PreferCache {
                    if let Some(value) = &entry.completed {
                        return Ok(futures_util::future::ready(Ok(value.value.clone()))
                            .boxed()
                            .shared());
                    }
                }
                return Ok(work);
            }
            if policy == Policy::PreferCache {
                if let Some(value) = entry
                    .completed
                    .as_ref()
                    .filter(|v| v.expires.is_none_or(|at| at > now))
                {
                    return Ok(futures_util::future::ready(Ok(value.value.clone()))
                        .boxed()
                        .shared());
                }
                if let Some(work) = pending(&entry.ordinary) {
                    return Ok(work);
                }
            }
        }
        // Callers pre-admit transport requests. This factory only constructs
        // the future and must not acquire a transport/registry/account lock.
        let work = create()?;
        state.sequence = state.sequence.wrapping_add(1);
        let generation = state.sequence;
        let cache = self.clone();
        let publication_key = key.clone();
        let permits = self.2.clone();
        let shared = async move {
            // Queue execution instead of failing ordinary browsing at the
            // retained-value limit. Last-consumer drop also drops this wait.
            let _permit = permits.acquire().await.map_err(|_| "remote_read_stopped")?;
            let result = work.await;
            let mut state = cache.0.lock().unwrap_or_else(|p| p.into_inner());
            if state
                .entries
                .get(&publication_key)
                .is_none_or(|entry| entry.generation != generation)
            {
                return Err("remote_read_superseded".into());
            }
            if let Ok(value) = &result {
                // Any successful replacement retires the prior value, even
                // when empty or too large to retain. Only failures preserve it.
                state.entries.get_mut(&publication_key).unwrap().completed = None;
                state.entries.get_mut(&publication_key).unwrap().retired = true;
                if accept(value) {
                    let bytes = json_bytes(value);
                    if bytes <= MAX_VALUE_BYTES {
                        let mut retained: usize = state
                            .entries
                            .values()
                            .filter_map(|entry| entry.completed.as_ref())
                            .map(|value| value.bytes)
                            .sum();
                        while retained.saturating_add(bytes) > MAX_CACHE_BYTES {
                            let oldest = state
                                .entries
                                .iter()
                                .filter(|(key, entry)| {
                                    **key != publication_key
                                        && entry.completed.is_some()
                                        && pending(&entry.ordinary).is_none()
                                        && pending(&entry.refresh).is_none()
                                })
                                .min_by_key(|(_, entry)| entry.touched)
                                .map(|(key, _)| key.clone());
                            let Some(oldest) = oldest else {
                                break;
                            };
                            retained = retained.saturating_sub(
                                state
                                    .entries
                                    .get_mut(&oldest)
                                    .unwrap()
                                    .completed
                                    .take()
                                    .unwrap()
                                    .bytes,
                            );
                        }
                        if retained.saturating_add(bytes) <= MAX_CACHE_BYTES {
                            let lifetime = value
                                .get("refreshAt")
                                .and_then(Value::as_f64)
                                .filter(|at| at.is_finite())
                                .map(|at| {
                                    let now = SystemTime::now()
                                        .duration_since(UNIX_EPOCH)
                                        .unwrap_or_default()
                                        .as_secs_f64()
                                        * 1000.;
                                    ttl.min(Duration::from_millis(
                                        (at - now).max(0.).min(u64::MAX as f64) as u64,
                                    ))
                                })
                                .unwrap_or(ttl);
                            state.entries.get_mut(&publication_key).unwrap().completed =
                                Some(Completed {
                                    value: value.clone(),
                                    bytes,
                                    expires: Instant::now().checked_add(lifetime),
                                    persisted: false,
                                });
                            state.entries.get_mut(&publication_key).unwrap().retired = false;
                        }
                    }
                }
            }
            let fallback = if policy == Policy::PreferCache
                && result.as_ref().err().is_some_and(|e| transport_failure(e))
            {
                state
                    .entries
                    .get(&publication_key)
                    .and_then(|e| e.completed.as_ref())
                    .map(|v| v.value.clone())
            } else {
                None
            };
            if let Some(entry) = state.entries.get_mut(&publication_key) {
                entry.touched = Instant::now();
                entry.ordinary = None;
                entry.refresh = None;
            }
            trim(&mut state, cache.1);
            fallback.map(Ok).unwrap_or(result)
        }
        .boxed()
        .shared();
        let entry = state.entries.entry(key).or_insert_with(|| Entry {
            generation,
            touched: now,
            completed: None,
            retired: false,
            ordinary: None,
            refresh: None,
        });
        entry.generation = generation;
        entry.touched = now;
        match policy {
            Policy::PreferCache => entry.ordinary = shared.downgrade(),
            Policy::Refresh => entry.refresh = shared.downgrade(),
        }
        Ok(shared)
    }
    #[cfg(test)]
    pub(super) fn waiters(&self) -> usize {
        self.0
            .lock()
            .unwrap()
            .entries
            .values()
            .flat_map(|e| [&e.ordinary, &e.refresh])
            .filter_map(pending)
            .filter_map(|work| work.strong_count().map(|n| n - 1))
            .sum()
    }
    #[cfg(test)]
    pub(super) fn completed_len(&self) -> usize {
        self.0
            .lock()
            .unwrap()
            .entries
            .values()
            .filter(|e| e.completed.is_some())
            .count()
    }
}

/// JSON object ordering is presentation; scalar ID types and opaque values are semantic.
pub(super) fn key(value: &Value) -> String {
    fn ordered(value: &Value) -> Value {
        match value {
            Value::Object(map) => {
                let mut pairs: Vec<_> = map.iter().collect();
                pairs.sort_by_key(|(key, _)| *key);
                Value::Object(
                    pairs
                        .into_iter()
                        .map(|(key, value)| (key.clone(), ordered(value)))
                        .collect(),
                )
            }
            Value::Array(values) => Value::Array(values.iter().map(ordered).collect()),
            _ => value.clone(),
        }
    }
    Sha256::digest(ordered(value).to_string().as_bytes())
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}
#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn hydration_cannot_publish_an_old_disk_body_after_refresh_retires_it() {
        let cache = Cache::default();
        let (loaded_tx, loaded_rx) = std::sync::mpsc::channel();
        let (resume_tx, resume_rx) = std::sync::mpsc::channel();
        let reader_cache = cache.clone();
        let reader = std::thread::spawn(move || {
            reader_cache.hydrate("x", ENTITY_TTL, Value::is_object, || {
                loaded_tx.send(()).unwrap();
                resume_rx.recv_timeout(Duration::from_secs(3)).unwrap();
                Some((json!({"old":true}), ENTITY_TTL))
            })
        });
        loaded_rx.recv_timeout(Duration::from_secs(3)).unwrap();
        assert!(
            cache.0.try_lock().is_err(),
            "publication is fenced while seed is read/installed"
        );
        let refresh_cache = cache.clone();
        let refresh = std::thread::spawn(move || {
            let rt = tokio::runtime::Runtime::new().unwrap();
            rt.block_on(
                refresh_cache
                    .join(
                        "x".into(),
                        Policy::Refresh,
                        ENTITY_TTL,
                        Value::is_object,
                        || Ok(futures_util::future::ready(Ok(Value::Null)).boxed()),
                    )
                    .unwrap(),
            )
            .unwrap();
            refresh_cache.publish_retired("x", || true);
        });
        resume_tx.send(()).unwrap();
        reader.join().unwrap();
        refresh.join().unwrap();
        cache.hydrate("x", ENTITY_TTL, Value::is_object, || None); // durable predecessor deleted
        let rt = tokio::runtime::Runtime::new().unwrap();
        let result = rt
            .block_on(
                cache
                    .join(
                        "x".into(),
                        Policy::PreferCache,
                        ENTITY_TTL,
                        Value::is_object,
                        || Ok(futures_util::future::ready(Ok(json!({"new":true}))).boxed()),
                    )
                    .unwrap(),
            )
            .unwrap();
        assert_eq!(result, json!({"new":true}));
    }

    #[tokio::test]
    async fn successful_uncacheable_refresh_retires_disk_and_expired_replacements_are_saved() {
        let cache = Cache::default();
        cache
            .join_seeded(
                "x".into(),
                Policy::PreferCache,
                ENTITY_TTL,
                Value::is_object,
                Some((json!({"old":true}), ENTITY_TTL)),
                || panic!("seeded"),
            )
            .unwrap()
            .await
            .unwrap();
        cache
            .join(
                "x".into(),
                Policy::Refresh,
                ENTITY_TTL,
                Value::is_object,
                || Ok(futures_util::future::ready(Ok(Value::Null)).boxed()),
            )
            .unwrap()
            .await
            .unwrap();
        assert!(
            !cache.needs_seed("x"),
            "retired row cannot be rehydrated before deletion"
        );
        let mut deletes = 0;
        cache.publish_retired("x", || {
            deletes += 1;
            true
        });
        assert_eq!(deletes, 1);
        assert!(cache.needs_seed("x"));
        let expired = json!({"refreshAt":1,"new":true});
        cache
            .join(
                "x".into(),
                Policy::Refresh,
                ENTITY_TTL,
                Value::is_object,
                || Ok(futures_util::future::ready(Ok(expired.clone())).boxed()),
            )
            .unwrap()
            .await
            .unwrap();
        let mut writes = 0;
        cache.publish_fetched_value("x", &expired, |remaining| {
            assert!(remaining.is_zero());
            writes += 1;
            false
        });
        cache.publish_fetched_value("x", &expired, |remaining| {
            assert!(remaining.is_zero());
            writes += 1;
            true
        });
        cache.publish_fetched_value("x", &expired, |_| panic!("already persisted"));
        assert_eq!(
            writes, 2,
            "failed durable write can retry without renewing freshness"
        );
    }

    #[tokio::test]
    async fn expired_seed_falls_back_only_for_transport_failures_and_never_renews_disk() {
        let cache = Cache::default();
        let old = json!({"title":"saved"});
        let offline = cache
            .join_seeded(
                "saved".into(),
                Policy::PreferCache,
                ENTITY_TTL,
                Value::is_object,
                Some((old.clone(), Duration::ZERO)),
                || Ok(futures_util::future::ready(Err("connection offline".into())).boxed()),
            )
            .unwrap()
            .await
            .unwrap();
        assert_eq!(offline, old);
        cache.publish_fetched_value("saved", &old, |_| {
            panic!("stale data must retain its deadline")
        });
        for error in [
            "plugin_account_changed",
            "workspace_request_expired",
            "auth offline",
            "HTTP 401",
            "invalid provider response",
        ] {
            assert_eq!(
                cache
                    .join(
                        "saved".into(),
                        Policy::PreferCache,
                        ENTITY_TTL,
                        Value::is_object,
                        || Ok(futures_util::future::ready(Err(error.into())).boxed())
                    )
                    .unwrap()
                    .await
                    .unwrap_err(),
                error
            );
        }
        assert_eq!(
            cache
                .join(
                    "saved".into(),
                    Policy::Refresh,
                    ENTITY_TTL,
                    Value::is_object,
                    || Ok(futures_util::future::ready(Err("offline".into())).boxed())
                )
                .unwrap()
                .await
                .unwrap_err(),
            "offline"
        );
        assert_eq!(cache.completed_len(), 1);
    }

    #[tokio::test]
    async fn readers_use_old_body_during_refresh_and_only_new_fetch_is_persisted_once() {
        let cache = Cache::default();
        cache
            .join_seeded(
                "x".into(),
                Policy::PreferCache,
                ENTITY_TTL,
                |_| true,
                Some((json!(1), ENTITY_TTL)),
                || panic!("fresh disk hit"),
            )
            .unwrap()
            .await
            .unwrap();
        cache.publish_fetched_value("x", &json!(1), |_| panic!("disk hit must not slide TTL"));
        let (tx, rx) = tokio::sync::oneshot::channel();
        let refresh = cache
            .join(
                "x".into(),
                Policy::Refresh,
                ENTITY_TTL,
                |_| true,
                || Ok(async move { rx.await.map_err(|e| e.to_string()) }.boxed()),
            )
            .unwrap();
        assert_eq!(
            cache
                .join(
                    "x".into(),
                    Policy::PreferCache,
                    ENTITY_TTL,
                    |_| true,
                    || panic!("read must return old body immediately")
                )
                .unwrap()
                .await
                .unwrap(),
            1
        );
        tx.send(json!(2)).unwrap();
        assert_eq!(refresh.await.unwrap(), 2);
        let mut writes = 0;
        cache.publish_fetched_value("x", &json!(2), |_| {
            writes += 1;
            true
        });
        cache.publish_fetched_value("x", &json!(2), |_| {
            writes += 1;
            true
        });
        assert_eq!(writes, 1);
    }

    #[tokio::test]
    async fn execution_is_bounded_and_dropping_a_consumer_unblocks_queued_work() {
        use std::sync::atomic::{AtomicUsize, Ordering};
        let cache = Cache::bounded(2);
        let started = Arc::new(AtomicUsize::new(0));
        let mut held = Vec::new();
        for key in ["a", "b"] {
            let started = started.clone();
            let mut future = cache
                .join(
                    key.into(),
                    Policy::PreferCache,
                    ENTITY_TTL,
                    |_| true,
                    || {
                        Ok(async move {
                            started.fetch_add(1, Ordering::SeqCst);
                            futures_util::future::pending().await
                        }
                        .boxed())
                    },
                )
                .unwrap();
            assert!(futures_util::poll!(&mut future).is_pending());
            held.push(future);
        }
        let count = started.clone();
        let mut queued = cache
            .join(
                "c".into(),
                Policy::PreferCache,
                ENTITY_TTL,
                |_| true,
                || {
                    Ok(async move {
                        count.fetch_add(1, Ordering::SeqCst);
                        Ok(json!(3))
                    }
                    .boxed())
                },
            )
            .unwrap();
        assert!(futures_util::poll!(&mut queued).is_pending());
        assert_eq!(started.load(Ordering::SeqCst), 2);
        held.pop();
        assert_eq!(queued.await.unwrap(), 3);
        assert_eq!(started.load(Ordering::SeqCst), 3);
    }
    #[tokio::test]
    async fn large_lyrics_have_no_expiry_and_durable_publication_rejects_old_values() {
        let cache = Cache::default();
        let large = json!({"rawLrc":"x".repeat(1024 * 1024)});
        cache
            .join(
                "lyrics".into(),
                Policy::PreferCache,
                LYRIC_TTL,
                |_| true,
                || Ok(futures_util::future::ready(Ok(large.clone())).boxed()),
            )
            .unwrap()
            .await
            .unwrap();
        assert!(
            cache.0.lock().unwrap().entries["lyrics"]
                .completed
                .as_ref()
                .unwrap()
                .expires
                .is_none()
        );
        assert_eq!(
            cache
                .join(
                    "lyrics".into(),
                    Policy::PreferCache,
                    LYRIC_TTL,
                    |_| true,
                    || panic!("saved lyrics do not expire")
                )
                .unwrap()
                .await
                .unwrap(),
            large
        );
        cache
            .join(
                "lyrics".into(),
                Policy::Refresh,
                LYRIC_TTL,
                |_| true,
                || Ok(futures_util::future::ready(Ok(json!({"rawLrc":"replacement"}))).boxed()),
            )
            .unwrap()
            .await
            .unwrap();
        cache.publish_value("lyrics", &large, || {
            panic!("old value must not overwrite disk")
        });
        let mut published = false;
        cache.publish_value("lyrics", &json!({"rawLrc":"replacement"}), || {
            published = true
        });
        assert!(published);
    }
    #[tokio::test]
    async fn success_expiry_failure_and_typed_keys() {
        let cache = Cache::default();
        let read = |value| Ok(futures_util::future::ready(value).boxed());
        assert_eq!(
            cache
                .join(
                    "a".into(),
                    Policy::PreferCache,
                    Duration::from_millis(10),
                    |_| true,
                    || read(Ok(json!(1)))
                )
                .unwrap()
                .await
                .unwrap(),
            1
        );
        assert_eq!(
            cache
                .join(
                    "a".into(),
                    Policy::PreferCache,
                    ENTITY_TTL,
                    |_| true,
                    || panic!("cached")
                )
                .unwrap()
                .await
                .unwrap(),
            1
        );
        cache
            .0
            .lock()
            .unwrap()
            .entries
            .get_mut("a")
            .unwrap()
            .completed
            .as_mut()
            .unwrap()
            .expires = Some(Instant::now() - Duration::from_secs(1));
        assert_eq!(
            cache
                .join(
                    "a".into(),
                    Policy::PreferCache,
                    ENTITY_TTL,
                    |_| true,
                    || read(Err("offline".into()))
                )
                .unwrap()
                .await
                .unwrap(),
            1
        );
        assert_eq!(
            cache
                .join(
                    "a".into(),
                    Policy::PreferCache,
                    ENTITY_TTL,
                    |_| true,
                    || read(Ok(json!(2)))
                )
                .unwrap()
                .await
                .unwrap(),
            2
        );
        assert_ne!(key(&json!([1])), key(&json!(["1"])));
        assert_eq!(key(&json!({"b":2,"a":1})), key(&json!({"a":1,"b":2})));
    }
    #[tokio::test]
    async fn failed_refresh_preserves_prior_success_and_daily_respects_refresh_boundary() {
        let cache = Cache::default();
        cache
            .join(
                "a".into(),
                Policy::PreferCache,
                ENTITY_TTL,
                |_| true,
                || Ok(futures_util::future::ready(Ok(json!(1))).boxed()),
            )
            .unwrap()
            .await
            .unwrap();
        assert_eq!(
            cache
                .join(
                    "a".into(),
                    Policy::Refresh,
                    ENTITY_TTL,
                    |_| true,
                    || Ok(futures_util::future::ready(Err("offline".into())).boxed())
                )
                .unwrap()
                .await
                .unwrap_err(),
            "offline"
        );
        assert_eq!(
            cache
                .join(
                    "a".into(),
                    Policy::PreferCache,
                    ENTITY_TTL,
                    |_| true,
                    || panic!("keep usable success")
                )
                .unwrap()
                .await
                .unwrap(),
            1
        );
        cache
            .join(
                "daily".into(),
                Policy::PreferCache,
                DISCOVERY_TTL,
                |_| true,
                || Ok(futures_util::future::ready(Ok(json!({"refreshAt":1}))).boxed()),
            )
            .unwrap()
            .await
            .unwrap();
        assert_eq!(
            cache
                .join(
                    "daily".into(),
                    Policy::PreferCache,
                    DISCOVERY_TTL,
                    |_| true,
                    || Ok(futures_util::future::ready(Ok(json!(2))).boxed())
                )
                .unwrap()
                .await
                .unwrap(),
            2
        );
    }
    #[tokio::test]
    async fn refresh_coalesces_and_fences_ordinary_completion() {
        let cache = Cache::default();
        let (tx, rx) = tokio::sync::oneshot::channel();
        let old = cache
            .join(
                "x".into(),
                Policy::PreferCache,
                ENTITY_TTL,
                |_| true,
                || Ok(async move { rx.await.map_err(|e| e.to_string()) }.boxed()),
            )
            .unwrap();
        let (tx2, rx2) = tokio::sync::oneshot::channel();
        let refresh = cache
            .join(
                "x".into(),
                Policy::Refresh,
                ENTITY_TTL,
                |_| true,
                || Ok(async move { rx2.await.map_err(|e| e.to_string()) }.boxed()),
            )
            .unwrap();
        let coalesced = cache
            .join(
                "x".into(),
                Policy::Refresh,
                ENTITY_TTL,
                |_| true,
                || panic!("refresh shared"),
            )
            .unwrap();
        tx2.send(json!(2)).unwrap();
        assert_eq!(refresh.await.unwrap(), 2);
        assert_eq!(coalesced.await.unwrap(), 2);
        tx.send(json!(1)).unwrap();
        assert_eq!(old.await.unwrap_err(), "remote_read_superseded");
        assert_eq!(
            cache
                .join(
                    "x".into(),
                    Policy::PreferCache,
                    ENTITY_TTL,
                    |_| true,
                    || panic!("fresh cache")
                )
                .unwrap()
                .await
                .unwrap(),
            2
        );
    }
    #[tokio::test]
    async fn capacity_queues_new_admission_without_retiring_live_consumers() {
        let cache = Cache::bounded(2);
        let (a_tx, a_rx) = tokio::sync::oneshot::channel();
        let a = cache
            .join(
                "a".into(),
                Policy::PreferCache,
                ENTITY_TTL,
                |_| true,
                || Ok(async move { a_rx.await.map_err(|e| e.to_string()) }.boxed()),
            )
            .unwrap();
        let (b_tx, b_rx) = tokio::sync::oneshot::channel();
        let b = cache
            .join(
                "b".into(),
                Policy::PreferCache,
                ENTITY_TTL,
                |_| true,
                || Ok(async move { b_rx.await.map_err(|e| e.to_string()) }.boxed()),
            )
            .unwrap();
        let c = cache
            .join(
                "c".into(),
                Policy::PreferCache,
                ENTITY_TTL,
                |_| true,
                || Ok(futures_util::future::ready(Ok(json!(3))).boxed()),
            )
            .unwrap();
        a_tx.send(json!(1)).unwrap();
        b_tx.send(json!(2)).unwrap();
        assert_eq!(a.await.unwrap(), 1);
        assert_eq!(b.await.unwrap(), 2);
        assert_eq!(c.await.unwrap(), 3);
        assert_eq!(cache.completed_len(), 2);
    }
    #[tokio::test]
    async fn unaccepted_success_retires_the_prior_value_and_remains_retryable() {
        let cache = Cache::default();
        cache
            .join(
                "lyrics".into(),
                Policy::PreferCache,
                LYRIC_TTL,
                Value::is_object,
                || Ok(futures_util::future::ready(Ok(json!({"lines":[1]}))).boxed()),
            )
            .unwrap()
            .await
            .unwrap();
        assert_eq!(
            cache
                .join(
                    "lyrics".into(),
                    Policy::Refresh,
                    LYRIC_TTL,
                    Value::is_object,
                    || Ok(futures_util::future::ready(Ok(json!(""))).boxed())
                )
                .unwrap()
                .await
                .unwrap(),
            ""
        );
        assert_eq!(cache.completed_len(), 0);
        assert_eq!(
            cache
                .join(
                    "lyrics".into(),
                    Policy::PreferCache,
                    LYRIC_TTL,
                    Value::is_object,
                    || Ok(futures_util::future::ready(Ok(json!({"lines":[2]}))).boxed())
                )
                .unwrap()
                .await
                .unwrap()["lines"][0],
            2
        );
    }
    #[tokio::test]
    async fn oversized_success_returns_uncached_and_settled_bytes_stay_bounded() {
        let cache = Cache::default();
        let large = json!("x".repeat(MAX_VALUE_BYTES));
        assert_eq!(
            cache
                .join(
                    "large".into(),
                    Policy::PreferCache,
                    ENTITY_TTL,
                    |_| true,
                    || Ok(futures_util::future::ready(Ok(large.clone())).boxed())
                )
                .unwrap()
                .await
                .unwrap(),
            large
        );
        assert_eq!(cache.completed_len(), 0);
        let small = json!("x".repeat(MAX_VALUE_BYTES - 16));
        for i in 0..12 {
            cache
                .join(
                    i.to_string(),
                    Policy::PreferCache,
                    ENTITY_TTL,
                    |_| true,
                    || Ok(futures_util::future::ready(Ok(small.clone())).boxed()),
                )
                .unwrap()
                .await
                .unwrap();
        }
        let retained: usize = cache
            .0
            .lock()
            .unwrap()
            .entries
            .values()
            .filter_map(|entry| entry.completed.as_ref())
            .map(|value| value.bytes)
            .sum();
        assert!(retained <= MAX_CACHE_BYTES);
        assert!(cache.completed_len() < 12);
        assert_eq!(
            key(&json!({"largeOpaqueSeed":"x".repeat(100_000)})).len(),
            64
        );
    }
    #[tokio::test]
    async fn dropped_consumers_drop_work_and_completed_storage_is_bounded() {
        let cache = Cache::default();
        let flag = Arc::new(std::sync::atomic::AtomicBool::new(false));
        struct DropFlag(Arc<std::sync::atomic::AtomicBool>);
        impl Drop for DropFlag {
            fn drop(&mut self) {
                self.0.store(true, std::sync::atomic::Ordering::SeqCst);
            }
        }
        let drop_flag = DropFlag(flag.clone());
        let work = cache
            .join(
                "pending".into(),
                Policy::PreferCache,
                ENTITY_TTL,
                |_| true,
                || {
                    Ok(async move {
                        let _guard = drop_flag;
                        futures_util::future::pending().await
                    }
                    .boxed())
                },
            )
            .unwrap();
        drop(work);
        assert!(flag.load(std::sync::atomic::Ordering::SeqCst));
        for i in 0..CAPACITY + 10 {
            cache
                .join(
                    i.to_string(),
                    Policy::PreferCache,
                    ENTITY_TTL,
                    |_| true,
                    || Ok(futures_util::future::ready(Ok(json!(i))).boxed()),
                )
                .unwrap()
                .await
                .unwrap();
        }
        assert_eq!(cache.completed_len(), CAPACITY);
    }
}
