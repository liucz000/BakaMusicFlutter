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
}
struct Entry {
    generation: u64,
    touched: Instant,
    completed: Option<Completed>,
    ordinary: Option<WeakShared<Work>>,
    refresh: Option<WeakShared<Work>>,
}
#[derive(Default)]
struct State {
    sequence: u64,
    entries: HashMap<String, Entry>,
}
#[derive(Clone)]
pub(super) struct Cache(Arc<Mutex<State>>, usize);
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
impl Cache {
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
        Self(Arc::default(), capacity)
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
            e.completed
                .as_ref()
                .is_some_and(|v| v.expires.is_none_or(|at| at > now))
                || pending(&e.ordinary).is_some()
                || pending(&e.refresh).is_some()
        });
        if let Some(entry) = state.entries.get_mut(&key) {
            entry.touched = now;
            // Once refresh starts, new ordinary callers join it rather than
            // republishing a prior value while the replacement is pending.
            if let Some(work) = pending(&entry.refresh) {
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
        // Never evict a live publication fence. At capacity, evict only
        // settled entries or reject the new admission explicitly.
        if !state.entries.contains_key(&key) && state.entries.len() >= self.1 {
            let oldest = state
                .entries
                .iter()
                .filter(|(_, entry)| {
                    pending(&entry.ordinary).is_none() && pending(&entry.refresh).is_none()
                })
                .min_by_key(|(_, entry)| entry.touched)
                .map(|(key, _)| key.clone());
            if let Some(oldest) = oldest {
                state.entries.remove(&oldest);
            } else {
                return Err("remote_read_capacity".into());
            }
        }
        let work = create()?;
        state.sequence = state.sequence.wrapping_add(1);
        let generation = state.sequence;
        let cache = self.clone();
        let publication_key = key.clone();
        let shared = async move {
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
                                });
                        }
                    }
                }
            }
            result
        }
        .boxed()
        .shared();
        let entry = state.entries.entry(key).or_insert_with(|| Entry {
            generation,
            touched: now,
            completed: None,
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
        assert!(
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
                .is_err()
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
    async fn capacity_rejects_new_admission_without_retiring_live_consumers() {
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
        assert_eq!(
            cache
                .join(
                    "c".into(),
                    Policy::PreferCache,
                    ENTITY_TTL,
                    |_| true,
                    || panic!("must not start rejected work")
                )
                .err()
                .unwrap(),
            "remote_read_capacity"
        );
        a_tx.send(json!(1)).unwrap();
        b_tx.send(json!(2)).unwrap();
        assert_eq!(a.await.unwrap(), 1);
        assert_eq!(b.await.unwrap(), 2);
        cache
            .join(
                "c".into(),
                Policy::PreferCache,
                ENTITY_TTL,
                |_| true,
                || Ok(futures_util::future::ready(Ok(json!(3))).boxed()),
            )
            .unwrap()
            .await
            .unwrap();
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
