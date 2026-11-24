//! Media3 owns packet I/O, timing and decoder-thread scheduling.
use crate::ac4_decoder::{MAX_PACKET, MAX_PCM, PcmDecoder};
use jni::{
    Env, EnvUnowned,
    objects::{JByteBuffer, JClass},
    sys::{jboolean, jint, jlong},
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
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAc4Decoder_nativeCreate(
    mut env: EnvUnowned,
    _: JClass,
) -> jlong {
    env.with_env(|env| -> jni::errors::Result<_> {
        let result = std::panic::catch_unwind(|| -> Result<i64, String> {
            let mut map = decoders().lock().map_err(|_| "AC-4 registry lock failed")?;
            if map.len() >= 32 {
                return Err("Too many AC-4 decoders".into());
            }
            let id = NEXT.fetch_add(1, Ordering::Relaxed);
            map.insert(id, Arc::new(Mutex::new(PcmDecoder::new()?)));
            Ok(id)
        });
        Ok(match result {
            Ok(Ok(id)) => id,
            Ok(Err(error)) => {
                fail(env, error);
                0
            }
            Err(_) => {
                fail(env, "AC-4 decoder creation failed");
                0
            }
        })
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAc4Decoder_nativeDecode(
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
                    return Err("Invalid AC-4 direct buffer range".into());
                }
                let input_base = env
                    .get_direct_buffer_address(&input)
                    .map_err(|e| e.to_string())?;
                let output_base = env
                    .get_direct_buffer_address(&output)
                    .map_err(|e| e.to_string())?;
                if input_base.is_null() || output_base.is_null() {
                    return Err("Null AC-4 direct buffer".into());
                }
                let begin = (input_base as usize)
                    .checked_add(offset as usize)
                    .ok_or("AC-4 pointer overflow")?;
                let end = begin
                    .checked_add(length as usize)
                    .ok_or("AC-4 pointer overflow")?;
                let output_end = (output_base as usize)
                    .checked_add(MAX_PCM)
                    .ok_or("AC-4 pointer overflow")?;
                if begin < output_end && (output_base as usize) < end {
                    return Err("Overlapping AC-4 buffers".into());
                }
                let decoder = decoders()
                    .lock()
                    .map_err(|_| "AC-4 registry lock failed")?
                    .get(&handle)
                    .cloned()
                    .ok_or("AC-4 decoder closed")?;
                let mut decoder = decoder.lock().map_err(|_| "AC-4 decoder lock failed")?;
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
                fail(env, "AC-4 decode failed");
                0
            }
        })
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAc4Decoder_nativeChannelMask(
    mut env: EnvUnowned,
    _: JClass,
    handle: jlong,
) -> jint {
    env.with_env(|env| -> jni::errors::Result<_> {
        let result = (|| -> Result<u32, String> {
            let decoder = decoders()
                .lock()
                .map_err(|_| "AC-4 registry lock failed")?
                .get(&handle)
                .cloned()
                .ok_or("AC-4 decoder closed")?;
            decoder
                .lock()
                .map_err(|_| "AC-4 decoder lock failed")?
                .android_channel_mask()
        })();
        Ok(match result {
            Ok(mask) => mask as jint,
            Err(error) => {
                fail(env, error);
                0
            }
        })
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAc4Decoder_nativeRelease(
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
