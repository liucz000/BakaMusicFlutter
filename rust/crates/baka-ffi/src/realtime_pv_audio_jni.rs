use jni::{
    EnvUnowned,
    objects::{JByteBuffer, JClass},
    sys::{jint, jlong},
};

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaPvAudioSink_nativeFeed(
    mut env: EnvUnowned,
    _: JClass,
    buffer: JByteBuffer,
    offset: jint,
    length: jint,
    rate: jint,
    channels: jint,
    encoding: jint,
    time: jlong,
) {
    env.with_env(|env| -> jni::errors::Result<()> {
        let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            let Ok(capacity) = env.get_direct_buffer_capacity(&buffer) else {
                return;
            };
            if offset < 0
                || length <= 0
                || length > 4 * 1024 * 1024
                || (offset as usize)
                    .checked_add(length as usize)
                    .is_none_or(|end| end > capacity)
            {
                return;
            }
            let Ok(base) = env.get_direct_buffer_address(&buffer) else {
                return;
            };
            if base.is_null() {
                return;
            }
            let bytes =
                unsafe { std::slice::from_raw_parts(base.add(offset as usize), length as usize) };
            crate::realtime_pv_audio::feed(
                bytes,
                rate.max(0) as usize,
                channels.max(0) as usize,
                encoding,
                time as f64,
            );
        }));
        Ok(())
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>();
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaPvAudioSink_nativeReset(
    _: EnvUnowned,
    _: JClass,
) {
    crate::realtime_pv_audio::reset();
}
