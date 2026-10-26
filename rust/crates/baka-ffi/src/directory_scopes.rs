//! Native-only NSURL handoff; bookmarks never pass through Dart/JSON.
use std::ffi::{CStr, c_char, c_void};

/// # Safety
/// Strings must be valid NUL-terminated UTF-8; on iOS `url` is a live NSURL
/// whose path equals `path`. No engine pointer or ownership is transferred.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_directory_scope_register(
    id: *const c_char,
    path: *const c_char,
    url: *const c_void,
) -> i32 {
    std::panic::catch_unwind(|| {
        if id.is_null() || path.is_null() || url.is_null() {
            return 0;
        }
        let (Ok(id), Ok(path)) = (
            unsafe { CStr::from_ptr(id) }.to_str(),
            unsafe { CStr::from_ptr(path) }.to_str(),
        ) else {
            return 0;
        };
        if id.len() != 36 || path.len() > 32768 {
            return 0;
        }
        i32::from(
            unsafe {
                baka_original_io::scope::register_native(id, std::path::Path::new(path), url)
            }
            .is_ok(),
        )
    })
    .unwrap_or(0)
}

/// # Safety
/// `id` is null or a valid NUL-terminated UTF-8 grant identifier.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_directory_scope_forget(id: *const c_char) {
    let _ = std::panic::catch_unwind(|| {
        if id.is_null() {
            return;
        }
        if let Ok(id) = unsafe { CStr::from_ptr(id) }.to_str() {
            baka_original_io::scope::forget(id);
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn null_native_scope_arguments_are_rejected_and_cleanup_is_idempotent() {
        unsafe {
            assert_eq!(
                baka_directory_scope_register(std::ptr::null(), std::ptr::null(), std::ptr::null()),
                0
            );
            baka_directory_scope_forget(std::ptr::null());
            baka_directory_scope_forget(c"00000000-0000-0000-0000-000000000001".as_ptr());
            baka_directory_scope_forget(c"00000000-0000-0000-0000-000000000001".as_ptr());
        }
    }
}
