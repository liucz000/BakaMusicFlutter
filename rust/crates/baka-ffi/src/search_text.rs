use serde::Deserialize;
use std::ffi::c_char;

#[derive(Deserialize)]
struct Input {
    text: String,
    lowercase: bool,
}

/// # Safety
/// Input must be a NUL-terminated UTF-8 JSON string; free the result with baka_string_free.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_search_text(input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        let raw = unsafe { super::read_str(input, "input")? };
        if raw.len() > 1024 * 1024 {
            return Err("Search text too large".to_owned());
        }
        let input: Input = serde_json::from_str(&raw).map_err(|error| error.to_string())?;
        let output = if input.lowercase {
            baka_core::search_text::fold(&input.text)
        } else {
            baka_core::search_text::simplified(&input.text)
        };
        super::to_c_string(serde_json::to_string(&output).map_err(|error| error.to_string())?)
    });
    match result {
        Ok(Ok(output)) => output,
        other => {
            super::set_last_error(match other {
                Ok(Err(error)) => error,
                _ => "Search normalization panicked".into(),
            });
            std::ptr::null_mut()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::{CStr, CString};

    #[test]
    fn abi_returns_owned_json_and_rejects_invalid_input() {
        for lowercase in [false, true] {
            let input = CString::new(
                serde_json::json!({"text":"愛樂 LIVE", "lowercase":lowercase}).to_string(),
            )
            .unwrap();
            let output = unsafe { baka_search_text(input.as_ptr()) };
            assert!(!output.is_null());
            let actual: String =
                serde_json::from_str(unsafe { CStr::from_ptr(output) }.to_str().unwrap()).unwrap();
            assert_eq!(
                actual,
                if lowercase {
                    "爱乐 live"
                } else {
                    "爱乐 LIVE"
                }
            );
            unsafe { crate::baka_string_free(output) };
        }
        let invalid = CString::new("{}").unwrap();
        assert!(unsafe { baka_search_text(invalid.as_ptr()) }.is_null());
        assert!(unsafe { baka_search_text(std::ptr::null()) }.is_null());
    }
}
