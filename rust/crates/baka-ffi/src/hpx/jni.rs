use super::{models, pcm, preferences};
use jni::{
    EnvUnowned,
    objects::{JByteBuffer, JClass},
    sys::{jboolean, jint, jlong},
};
use std::{
    collections::HashMap,
    sync::{
        LazyLock, Mutex,
        atomic::{AtomicI64, Ordering},
    },
};
static NEXT: AtomicI64 = AtomicI64::new(1);
static SESSIONS: LazyLock<Mutex<HashMap<i64, pcm::Session>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaHpxAudioSink_nativeEnabled(
    _: EnvUnowned,
    _: JClass,
) -> jboolean {
    preferences().enabled
}
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaHpxAudioSink_nativeCreate(
    _: EnvUnowned,
    _: JClass,
    rate: jint,
    channels: jint,
    encoding: jint,
) -> jlong {
    std::panic::catch_unwind(|| {
        let prefs = preferences();
        if !prefs.enabled
            || !models::supported(rate as u32, channels as usize)
            || pcm::sample_bytes(encoding).is_none()
        {
            return 0;
        }
        let session = std::thread::Builder::new()
            .name("hpx-prepare".into())
            .stack_size(8 * 1024 * 1024)
            .spawn(move || pcm::Session::new(rate as u32, channels as usize, encoding, prefs))
            .ok()
            .and_then(|thread| thread.join().ok())
            .and_then(Result::ok);
        let Some(session) = session else {
            return -1;
        };
        let id = NEXT.fetch_add(1, Ordering::Relaxed);
        if id <= 0 {
            return -1;
        }
        let mut sessions = SESSIONS.lock().unwrap_or_else(|p| p.into_inner());
        if sessions.len() >= 8 {
            return -1;
        }
        sessions.insert(id, session);
        id
    })
    .unwrap_or(-1)
}
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaHpxAudioSink_nativeRelease(
    _: EnvUnowned,
    _: JClass,
    id: jlong,
) {
    let removed = SESSIONS
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .remove(&id);
    drop(removed);
}
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaHpxAudioSink_nativeProcess(
    mut env: EnvUnowned,
    _: JClass,
    id: jlong,
    input: JByteBuffer,
    offset: jint,
    length: jint,
    output: JByteBuffer,
) -> jint {
    env.with_env(|env| -> jni::errors::Result<jint> {
        Ok(std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            let inc = env.get_direct_buffer_capacity(&input).ok()?;
            let outc = env.get_direct_buffer_capacity(&output).ok()?;
            if offset < 0
                || length <= 0
                || length > 40960
                || (offset as usize).checked_add(length as usize)? > inc
                || outc < 8192
            {
                return None;
            }
            let src = env.get_direct_buffer_address(&input).ok()?;
            let dst = env.get_direct_buffer_address(&output).ok()?;
            if src.is_null() || dst.is_null() {
                return None;
            }
            let start = (src as usize).checked_add(offset as usize)?;
            let end = start.checked_add(length as usize)?;
            let outend = (dst as usize).checked_add(8192)?;
            if start < outend && (dst as usize) < end {
                return None;
            }
            // Both buffers are borrowed for this synchronous call. Bounds and
            // non-aliasing are checked before constructing the Rust slices.
            let src =
                unsafe { std::slice::from_raw_parts(src.add(offset as usize), length as usize) };
            let dst = unsafe { std::slice::from_raw_parts_mut(dst, 8192) };
            SESSIONS
                .lock()
                .ok()?
                .get_mut(&id)?
                .process(src, dst)
                .ok()
                .map(|n| n as i32)
        }))
        .ok()
        .flatten()
        .unwrap_or(-1))
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaHpxAudioSink_nativeDrain(
    mut env: EnvUnowned,
    _: JClass,
    id: jlong,
    output: JByteBuffer,
) -> jint {
    env.with_env(|env| -> jni::errors::Result<jint> {
        Ok(std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            if env.get_direct_buffer_capacity(&output).ok()? < 8192 {
                return None;
            }
            let ptr = env.get_direct_buffer_address(&output).ok()?;
            if ptr.is_null() {
                return None;
            }
            let dst = unsafe { std::slice::from_raw_parts_mut(ptr, 8192) };
            SESSIONS
                .lock()
                .ok()?
                .get_mut(&id)?
                .drain(dst)
                .ok()
                .map(|n| n as i32)
        }))
        .ok()
        .flatten()
        .unwrap_or(-1))
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}
