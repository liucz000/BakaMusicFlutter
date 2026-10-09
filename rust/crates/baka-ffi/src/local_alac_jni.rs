//! Android Media3 reads bounded PCM chunks from an OS-authorized original FD.
use baka_proxy::local_alac::AlacReader;
use jni::{
    JNIEnv,
    objects::{JByteArray, JClass},
    sys::{jint, jlong},
};
use std::{
    collections::HashMap,
    fs::File,
    io::Seek,
    os::fd::FromRawFd,
    sync::{
        Mutex, OnceLock,
        atomic::{AtomicI64, Ordering},
    },
};
static READERS: OnceLock<Mutex<HashMap<i64, AlacReader>>> = OnceLock::new();
static NEXT: AtomicI64 = AtomicI64::new(1);
fn readers() -> &'static Mutex<HashMap<i64, AlacReader>> {
    READERS.get_or_init(Default::default)
}
fn fail(env: &mut JNIEnv, error: impl std::fmt::Display) {
    let _ = env.throw_new("java/io/IOException", error.to_string());
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAlacDataSource_nativeOpen(
    mut env: JNIEnv,
    _: JClass,
    fd: jint,
    offset: jlong,
    length: jlong,
) -> jlong {
    let result = std::panic::catch_unwind(|| -> Result<i64, String> {
        if fd < 0 || offset < 0 || length < -1 {
            return Err("Invalid original audio descriptor".into());
        }
        // SAFETY: duplicate the authorized FD; File owns only the new handle.
        let duplicate = unsafe { libc::fcntl(fd, libc::F_DUPFD_CLOEXEC, 3) };
        if duplicate < 0 {
            return Err("Original audio source is unavailable".into());
        }
        let mut file = unsafe { File::from_raw_fd(duplicate) };
        // Preserve the platform stream path for non-seekable providers. ALAC
        // itself requires seeking; no music-copy fallback is introduced.
        if file.stream_position().is_err() {
            return Ok(0);
        }
        let Some(reader) =
            AlacReader::open(file, offset as u64, (length >= 0).then_some(length as u64))
                .map_err(|e| e.to_string())?
        else {
            return Ok(0);
        };
        let mut map = readers().lock().map_err(|_| "ALAC reader lock failed")?;
        if map.len() >= 32 {
            return Err("Too many open ALAC sources".into());
        }
        let id = NEXT.fetch_add(1, Ordering::Relaxed);
        map.insert(id, reader);
        Ok(id)
    });
    match result {
        Ok(Ok(id)) => id,
        Ok(Err(e)) => {
            fail(&mut env, e);
            0
        }
        Err(_) => {
            fail(&mut env, "ALAC open failed");
            0
        }
    }
}
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAlacDataSource_nativeLength(
    mut env: JNIEnv,
    _: JClass,
    handle: jlong,
) -> jlong {
    match readers()
        .lock()
        .ok()
        .and_then(|map| map.get(&handle).map(|r| r.len() as i64))
    {
        Some(length) => length,
        None => {
            fail(&mut env, "ALAC source closed");
            0
        }
    }
}
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAlacDataSource_nativeRead(
    mut env: JNIEnv,
    _: JClass,
    handle: jlong,
    position: jlong,
    output: JByteArray,
    offset: jint,
    length: jint,
) -> jint {
    let result =
        std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| -> Result<i32, String> {
            let array_len = env.get_array_length(&output).map_err(|e| e.to_string())?;
            if position < 0
                || offset < 0
                || length < 0
                || offset.checked_add(length).is_none_or(|end| end > array_len)
            {
                return Err("Invalid ALAC read range".into());
            }
            let mut bytes = vec![0u8; (length as usize).min(256 * 1024)];
            let mut map = readers().lock().map_err(|_| "ALAC reader lock failed")?;
            let count = map
                .get_mut(&handle)
                .ok_or("ALAC source closed")?
                .read_at(position as u64, &mut bytes)
                .map_err(|e| e.to_string())?;
            drop(map);
            let signed: Vec<i8> = bytes[..count].iter().map(|b| *b as i8).collect();
            env.set_byte_array_region(&output, offset, &signed)
                .map_err(|e| e.to_string())?;
            Ok(count as i32)
        }));
    match result {
        Ok(Ok(n)) => n,
        Ok(Err(e)) => {
            fail(&mut env, e);
            -1
        }
        Err(_) => {
            fail(&mut env, "ALAC decode failed");
            -1
        }
    }
}
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_ryanheise_just_1audio_BakaAlacDataSource_nativeClose(
    _: JNIEnv,
    _: JClass,
    handle: jlong,
) {
    if let Ok(mut map) = readers().lock() {
        map.remove(&handle);
    }
}
