use super::{dsp, pcm, snapshot};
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
struct Session {
    dsp: dsp::Session,
    channels: usize,
    encoding: i32,
    scratch: Vec<f32>,
}
static NEXT: AtomicI64 = AtomicI64::new(1);
static SESSIONS: LazyLock<Mutex<HashMap<i64, Session>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaEffectsAudioSink_nativeEnabled(
    _: EnvUnowned,
    _: JClass,
) -> jboolean {
    snapshot().enabled()
}
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaEffectsAudioSink_nativeCreate(
    _: EnvUnowned,
    _: JClass,
    rate: jint,
    channels: jint,
    encoding: jint,
) -> jlong {
    std::panic::catch_unwind(|| {
        if pcm::sample_bytes(encoding).is_none() {
            return -1;
        }
        let Ok(dsp) = dsp::Session::new(rate as u32, channels as usize, (*snapshot()).clone())
        else {
            return -1;
        };
        let mut sessions = SESSIONS.lock().unwrap_or_else(|e| e.into_inner());
        if sessions.len() >= 8 {
            return -1;
        }
        let id = NEXT.fetch_add(1, Ordering::Relaxed);
        if id <= 0 {
            return -1;
        }
        sessions.insert(
            id,
            Session {
                dsp,
                channels: channels as usize,
                encoding,
                scratch: vec![0.; 1024 * channels as usize],
            },
        );
        id
    })
    .unwrap_or(-1)
}
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaEffectsAudioSink_nativeRelease(
    _: EnvUnowned,
    _: JClass,
    id: jlong,
) {
    SESSIONS
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .remove(&id);
}
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaEffectsAudioSink_nativeProcess(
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
            if offset < 0 || length <= 0 || (offset as usize).checked_add(length as usize)? > inc {
                return None;
            }
            let src = env.get_direct_buffer_address(&input).ok()?;
            let dst = env.get_direct_buffer_address(&output).ok()?;
            if src.is_null() || dst.is_null() {
                return None;
            }
            let mut sessions = SESSIONS.lock().ok()?;
            let s = sessions.get_mut(&id)?;
            let n = pcm::sample_bytes(s.encoding)?;
            if length as usize % (n * s.channels) != 0 {
                return None;
            }
            let count = length as usize / n;
            if count > s.scratch.len() || outc < count * 4 {
                return None;
            }
            let start = (src as usize).checked_add(offset as usize)?;
            let end = start.checked_add(length as usize)?;
            if start < (dst as usize).checked_add(count * 4)? && (dst as usize) < end {
                return None;
            }
            // Direct buffers are exclusively borrowed synchronously; capacity/alias checks precede slices.
            let source =
                unsafe { std::slice::from_raw_parts(src.add(offset as usize), length as usize) };
            let output = unsafe { std::slice::from_raw_parts_mut(dst, count * 4) };
            pcm::normalize(source, &mut s.scratch[..count], s.encoding).ok()?;
            s.dsp.process(&mut s.scratch[..count], &snapshot());
            for (v, b) in s.scratch[..count].iter().zip(output.chunks_exact_mut(4)) {
                b.copy_from_slice(&v.to_le_bytes())
            }
            Some((count * 4) as i32)
        }))
        .ok()
        .flatten()
        .unwrap_or(-1))
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}
