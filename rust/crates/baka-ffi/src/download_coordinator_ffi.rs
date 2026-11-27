//! JSON boundary for the private, durable download coordinator.
use std::ffi::c_char;

/// # Safety
/// `input` must be a valid NUL-terminated UTF-8 envelope, or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_download_coordinator(input: *const c_char) -> *mut c_char {
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| unsafe {
        let text = crate::read_str(input, "input")?;
        let value = serde_json::from_str(&text).map_err(|_| "invalid_download_envelope")?;
        crate::download_coordinator::command(value)
            .and_then(|value| crate::to_c_string(value.to_string()))
    })) {
        Ok(Ok(output)) => output,
        Ok(Err(error)) => {
            crate::set_last_error(error);
            std::ptr::null_mut()
        }
        Err(_) => {
            crate::set_last_error("download_coordinator_panic".into());
            std::ptr::null_mut()
        }
    }
}
