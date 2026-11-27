use super::*;
use std::ffi::CString;

#[path = "../tests/support/requested_allocations.rs"]
mod allocations;

struct Engine(*mut BakaEngine);
impl Engine {
    fn new() -> Self {
        let input = CString::new("{}").unwrap();
        let ptr = unsafe { crate::baka_engine_new(input.as_ptr()) };
        assert!(!ptr.is_null());
        Self(ptr)
    }

    fn get(&self) -> &BakaEngine {
        unsafe { &*self.0 }
    }

    fn replace(&self, next: &Value) {
        self.get()
            .queue
            .lock()
            .unwrap()
            .command(&json!({"command":"replace","index":0,"tracks":[
                {"providerId":"test.fixture","kind":"music","id":1},next]}))
            .unwrap();
    }
}
impl Drop for Engine {
    fn drop(&mut self) {
        unsafe { crate::baka_engine_free(self.0) }
    }
}

// Frozen implementation before borrowed PrefetchKey encoding.
fn original_progress(engine: &BakaEngine, input: &Value) -> Value {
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
    let request = json!({"track":next,"providerId":next["providerId"],"preferred":input["preferred"],"token":token,"prefetch":true,"softwareFlac":input["softwareFlac"]});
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

fn compare_progress(original: &Engine, optimized: &Engine, input: &Value) -> Value {
    let expected = original_progress(original.get(), input);
    let actual = progress(optimized.get(), input);
    assert_eq!(actual.to_string(), expected.to_string());
    assert_eq!(
        *optimized.get().playback.prefetched.lock().unwrap(),
        *original.get().playback.prefetched.lock().unwrap()
    );
    actual
}

#[test]
fn prefetch_matches_original_for_timing_tokens_quality_identity_metadata_and_key_order() {
    let original = Engine::new();
    let optimized = Engine::new();
    let token = original.get().playback.begin();
    assert_eq!(optimized.get().playback.begin(), token);
    let mut next = json!({"providerId":"test.fixture","kind":"music","id":2,"metadata":{"second":2,"first":1}});
    original.replace(&next);
    optimized.replace(&next);
    let mut input = json!({"token":token,"positionMs":45000,"durationMs":60000,"playing":true,"preferred":"128k"});
    assert!(!compare_progress(&original, &optimized, &input).is_null());
    assert!(compare_progress(&original, &optimized, &input).is_null());
    for (position, playing) in [
        (39999, true),
        (40000, false),
        (40000, true),
        (59999, true),
        (60000, true),
    ] {
        input["positionMs"] = json!(position);
        input["playing"] = json!(playing);
        assert!(compare_progress(&original, &optimized, &input).is_null());
    }
    input["positionMs"] = json!(45000);
    for (preferred, software) in [
        (json!("flac"), Value::Null),
        (json!("flac"), json!(true)),
        (Value::Null, json!(false)),
    ] {
        input["preferred"] = preferred;
        input["softwareFlac"] = software;
        assert!(!compare_progress(&original, &optimized, &input).is_null());
        assert!(compare_progress(&original, &optimized, &input).is_null());
    }
    for changed in [
        json!({"providerId":"test.fixture","kind":"music","id":"2","metadata":{"second":2,"first":1}}),
        json!({"providerId":"test.fixture","kind":"music","id":"2","metadata":{"second":2,"first":3}}),
        json!({"providerId":"test.fixture","kind":"music","id":"2","metadata":{"first":3,"second":2}}),
        json!({"id":"2","kind":"music","providerId":"test.fixture","metadata":{"first":3,"second":2}}),
        json!({"providerId":"test.other","kind":"music","id":"2","metadata":{"first":3,"second":2}}),
    ] {
        next = changed;
        original.replace(&next);
        optimized.replace(&next);
        assert!(!compare_progress(&original, &optimized, &input).is_null());
        assert!(compare_progress(&original, &optimized, &input).is_null());
    }
    next = json!({"providerId":"__local_library__","kind":"music","id":"local","assetId":"asset"});
    original.replace(&next);
    optimized.replace(&next);
    assert!(compare_progress(&original, &optimized, &input).is_null());
    next = json!({"providerId":"test.fixture","kind":"music","id":2});
    original.replace(&next);
    optimized.replace(&next);
    let token = original.get().playback.begin();
    assert_eq!(optimized.get().playback.begin(), token);
    assert!(compare_progress(&original, &optimized, &input).is_null());
    input["token"] = json!(token);
    assert!(!compare_progress(&original, &optimized, &input).is_null());
    original.get().playback.invalidate();
    optimized.get().playback.invalidate();
    assert!(compare_progress(&original, &optimized, &input).is_null());
}

#[test]
fn repeated_prefetch_ticks_avoid_cloning_large_next_track_metadata() {
    let engine = Engine::new();
    let next = json!({"providerId":"test.fixture","kind":"music","id":2,"metadata":{"opaque":"x".repeat(4 * 1024 * 1024)}});
    engine.replace(&next);
    let token = engine.get().playback.begin();
    let input = json!({"token":token,"positionMs":45000,"durationMs":60000,"playing":true,"preferred":"flac"});
    assert!(!original_progress(engine.get(), &input).is_null());
    assert!(progress(engine.get(), &input).is_null());
    let (expected, reference_bytes) =
        allocations::measured(|| original_progress(engine.get(), &input));
    let (actual, optimized_bytes) = allocations::measured(|| progress(engine.get(), &input));
    assert_eq!(actual, expected);
    assert!(actual.is_null());
    assert!(
        reference_bytes >= optimized_bytes + 4 * 1024 * 1024,
        "original={reference_bytes}; borrowed={optimized_bytes}"
    );
    eprintln!(
        "duplicate prefetch requested bytes: original={reference_bytes}, borrowed={optimized_bytes}, saved={}",
        reference_bytes - optimized_bytes
    );
}
