//! Media3 owns packet I/O, timing and decoder-thread scheduling.
use crate::av3a_decoder::{MAX_PACKET, MAX_PCM, PcmDecoder};
use jni::{
    Env, EnvUnowned,
    objects::{JByteArray, JByteBuffer, JClass},
    sys::{jboolean, jint, jlong, jlongArray},
};
use std::collections::HashMap;
use std::sync::{
    Arc, Mutex, OnceLock,
    atomic::{AtomicI64, Ordering},
};

type Decoder = Arc<Mutex<PcmDecoder>>;
static DECODERS: OnceLock<Mutex<HashMap<i64, Decoder>>> = OnceLock::new();
static NEXT: AtomicI64 = AtomicI64::new(1);

fn decoders() -> &'static Mutex<HashMap<i64, Decoder>> {
    DECODERS.get_or_init(Default::default)
}
fn fail(env: &mut Env, error: impl std::fmt::Display) {
    let _ = env.throw_new(
        jni::jni_str!("java/io/IOException"),
        jni::strings::JNIString::from(error.to_string()),
    );
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAv3aDecoder_nativeCreate(
    mut env: EnvUnowned,
    _: JClass,
    model: JByteArray,
    lsf: JByteArray,
) -> jlong {
    env.with_env(|env| -> jni::errors::Result<_> {
        let result = std::panic::catch_unwind(|| -> Result<i64, String> {
            let assets = ASSETS
                .get_or_init(|| {
                    let model = bounded_array(env, &model, 32 * 1024 * 1024)?;
                    let lsf = bounded_array(env, &lsf, 64 * 1024)?;
                    super::av3a_decoder::Assets::parse(&model, &lsf)
                })
                .as_ref()
                .map_err(Clone::clone)?;
            let mut map = decoders().lock().map_err(|_| "AV3A registry lock failed")?;
            if map.len() >= 32 {
                return Err("Too many AV3A decoders".into());
            }
            let id = NEXT.fetch_add(1, Ordering::Relaxed);
            map.insert(id, Arc::new(Mutex::new(PcmDecoder::new(assets))));
            Ok(id)
        });
        Ok(match result {
            Ok(Ok(id)) => id,
            Ok(Err(error)) => {
                fail(env, error);
                0
            }
            Err(_) => {
                fail(env, "AV3A decoder creation failed");
                0
            }
        })
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAv3aDecoder_nativeDecode(
    mut env: EnvUnowned,
    _: JClass,
    handle: jlong,
    input: JByteBuffer,
    offset: jint,
    length: jint,
    output: JByteBuffer,
    reset: jboolean,
) -> jlong {
    env.with_env(|env| -> jni::errors::Result<_> {
        let result =
            std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| -> Result<i64, String> {
                let input_capacity = env
                    .get_direct_buffer_capacity(&input)
                    .map_err(|e| e.to_string())?;
                let output_capacity = env
                    .get_direct_buffer_capacity(&output)
                    .map_err(|e| e.to_string())?;
                if offset < 0
                    || length < 0
                    || length as usize > MAX_PACKET
                    || output_capacity < MAX_PCM
                    || (offset as usize)
                        .checked_add(length as usize)
                        .is_none_or(|n| n > input_capacity)
                {
                    return Err("Invalid AV3A direct buffer range".into());
                }
                let input_base = env
                    .get_direct_buffer_address(&input)
                    .map_err(|e| e.to_string())?;
                let output_base = env
                    .get_direct_buffer_address(&output)
                    .map_err(|e| e.to_string())?;
                if input_base.is_null() || output_base.is_null() {
                    return Err("Null AV3A direct buffer".into());
                }
                let begin = (input_base as usize)
                    .checked_add(offset as usize)
                    .ok_or("AV3A pointer overflow")?;
                let end = begin
                    .checked_add(length as usize)
                    .ok_or("AV3A pointer overflow")?;
                let output_end = (output_base as usize)
                    .checked_add(MAX_PCM)
                    .ok_or("AV3A pointer overflow")?;
                if begin < output_end && (output_base as usize) < end {
                    return Err("Overlapping AV3A buffers".into());
                }
                let decoder = decoders()
                    .lock()
                    .map_err(|_| "AV3A registry lock failed")?
                    .get(&handle)
                    .cloned()
                    .ok_or("AV3A decoder closed")?;
                let mut decoder = decoder.lock().map_err(|_| "AV3A decoder lock failed")?;
                // SAFETY: JVM-owned direct buffers remain live for this native call;
                // checked non-null bounds and disjointness above. Media3 gives this
                // decoder exclusive access until the synchronous decode returns.
                let packet =
                    unsafe { std::slice::from_raw_parts(begin as *const u8, length as usize) };
                let pcm = unsafe { std::slice::from_raw_parts_mut(output_base, MAX_PCM) };
                let count = decoder.decode(packet, pcm, reset)?;
                if count == 0 {
                    return Ok(0);
                }
                Ok(
                    ((decoder.rate as i64) << 32)
                        | ((decoder.channels as i64) << 24)
                        | count as i64,
                )
            }));
        Ok(match result {
            Ok(Ok(result)) => result,
            Ok(Err(error)) => {
                fail(env, error);
                0
            }
            Err(_) => {
                fail(env, "AV3A decode failed");
                0
            }
        })
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAv3aDecoder_nativeRelease(
    mut env: EnvUnowned,
    _: JClass,
    handle: jlong,
) {
    env.with_env(|_| -> jni::errors::Result<_> {
        if let Ok(mut map) = decoders().lock() {
            map.remove(&handle);
        }
        Ok(())
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

static ASSETS: OnceLock<Result<super::av3a_decoder::Assets, String>> = OnceLock::new();

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAv3aExtractor_nativeChannelMask(
    mut env: EnvUnowned,
    _: JClass,
    bytes: JByteArray,
) -> jint {
    env.with_env(|env| -> jni::errors::Result<_> {
        Ok(guarded(env, |env| {
            let packet = bounded_array(env, &bytes, MAX_PACKET)?;
            super::av3a_decoder::channel_mask(&packet)
        })
        .unwrap_or(0))
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}
static DEMUXERS: OnceLock<Mutex<HashMap<i64, super::av3a_demux::Demux>>> = OnceLock::new();
fn demuxers() -> &'static Mutex<HashMap<i64, super::av3a_demux::Demux>> {
    DEMUXERS.get_or_init(Default::default)
}
fn bounded_array(env: &Env, array: &JByteArray, limit: usize) -> Result<Vec<u8>, String> {
    if array.len(env).map_err(|e| e.to_string())? > limit {
        return Err("AV3A byte array limit".into());
    }
    env.convert_byte_array(array).map_err(|e| e.to_string())
}
fn guarded<T>(env: &mut Env, f: impl FnOnce(&mut Env) -> Result<T, String>) -> Option<T> {
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| f(env))) {
        Ok(Ok(value)) => Some(value),
        Ok(Err(error)) => {
            fail(env, error);
            None
        }
        Err(_) => {
            fail(env, "AV3A demux operation failed");
            None
        }
    }
}
fn long_array(env: &mut Env, values: Option<Vec<i64>>) -> jni::errors::Result<jlongArray> {
    let Some(values) = values else {
        return Ok(std::ptr::null_mut());
    };
    let array = env.new_long_array(values.len())?;
    array.set_region(env, 0, &values)?;
    Ok(array.into_raw())
}
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAv3aExtractor_nativeCreate(
    mut env: EnvUnowned,
    _: JClass,
    length: jlong,
) -> jlong {
    env.with_env(|env| -> jni::errors::Result<_> {
        Ok(guarded(env, |_| {
            let mut map = demuxers().lock().map_err(|_| "AV3A demux lock failed")?;
            if map.len() >= 32 {
                return Err("Too many AV3A demuxers".into());
            }
            let demux = super::av3a_demux::Demux::new(length)?;
            let id = NEXT.fetch_add(1, Ordering::Relaxed);
            map.insert(id, demux);
            Ok(id)
        })
        .unwrap_or(0))
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAv3aExtractor_nativeRequest(
    mut env: EnvUnowned,
    _: JClass,
    handle: jlong,
) -> jlongArray {
    env.with_env(|env| -> jni::errors::Result<_> {
        let values = guarded(env, |_| {
            let mut map = demuxers().lock().map_err(|_| "AV3A demux lock failed")?;
            let demux = map.get_mut(&handle).ok_or("AV3A demuxer closed")?;
            demux.request()
        });
        long_array(env, values)
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAv3aExtractor_nativeInfo(
    mut env: EnvUnowned,
    _: JClass,
    handle: jlong,
) -> jlongArray {
    env.with_env(|env| -> jni::errors::Result<_> {
        let values = guarded(env, |_| {
            let mut map = demuxers().lock().map_err(|_| "AV3A demux lock failed")?;
            let demux = map.get_mut(&handle).ok_or("AV3A demuxer closed")?;
            demux.info()
        });
        long_array(env, values)
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAv3aExtractor_nativeRange(
    mut env: EnvUnowned,
    _: JClass,
    handle: jlong,
    index: jint,
) -> jlongArray {
    env.with_env(|env| -> jni::errors::Result<_> {
        let values = guarded(env, |_| {
            let mut map = demuxers().lock().map_err(|_| "AV3A demux lock failed")?;
            let demux = map.get_mut(&handle).ok_or("AV3A demuxer closed")?;
            demux.range(index)
        });
        long_array(env, values)
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAv3aExtractor_nativeAccept(
    mut env: EnvUnowned,
    _: JClass,
    handle: jlong,
    bytes: JByteArray,
) {
    env.with_env(|env| -> jni::errors::Result<_> {
        guarded(env, |env| {
            let bytes = bounded_array(env, &bytes, 8 * 1024 * 1024)?;
            demuxers()
                .lock()
                .map_err(|_| "AV3A demux lock failed")?
                .get_mut(&handle)
                .ok_or("AV3A demuxer closed")?
                .accept(&bytes)
        });
        Ok(())
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAv3aExtractor_nativeTime(
    mut env: EnvUnowned,
    _: JClass,
    handle: jlong,
    index: jint,
    bytes: JByteArray,
) -> jlong {
    env.with_env(|env| -> jni::errors::Result<_> {
        Ok(guarded(env, |env| {
            let bytes = bounded_array(env, &bytes, MAX_PACKET)?;
            demuxers()
                .lock()
                .map_err(|_| "AV3A demux lock failed")?
                .get(&handle)
                .ok_or("AV3A demuxer closed")?
                .time(index, &bytes)
        })
        .unwrap_or(0))
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAv3aExtractor_nativeRelease(
    mut env: EnvUnowned,
    _: JClass,
    handle: jlong,
) {
    env.with_env(|_| -> jni::errors::Result<_> {
        if let Ok(mut map) = demuxers().lock() {
            map.remove(&handle);
        }
        Ok(())
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}
