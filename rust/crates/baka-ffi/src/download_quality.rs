use serde_json::Value;
use std::ffi::c_char;

// Desktop getQualityOrder: nearest quality first, then the other direction.
fn order(preferred: &str, policy: &str) -> Vec<String> {
    let mut result = vec![preferred.to_owned()];
    if policy == "skip" {
        return result;
    }
    let ladder = super::quality_request::ORDER;
    let Some(index) = ladder.iter().position(|q| *q == preferred) else {
        return result; // Custom qualities have no known relative rank.
    };
    let higher = ladder[..index].iter().rev().copied();
    let lower = ladder[index + 1..].iter().copied();
    if policy == "higher" {
        result.extend(higher.chain(lower).map(str::to_owned));
    } else {
        result.extend(lower.chain(higher).map(str::to_owned));
    }
    result
}

/// # Safety
/// `input` must be a NUL-terminated UTF-8 JSON string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_download_quality_order(input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        let raw = unsafe { super::read_str(input, "input")? };
        let value: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
        let preferred = value["preferred"]
            .as_str()
            .ok_or("missing preferred quality")?;
        let policy = value["policy"].as_str().unwrap_or("skip");
        if !["lower", "higher", "skip"].contains(&policy) {
            return Err("invalid policy".into());
        }
        super::to_c_string(serde_json::json!(order(preferred, policy)).to_string())
    });
    match result {
        Ok(Ok(ptr)) => ptr,
        other => {
            super::set_last_error(match other {
                Ok(Err(error)) => error,
                _ => "Download quality ordering panicked".into(),
            });
            std::ptr::null_mut()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn desktop_direction_order() {
        assert_eq!(
            &order("320k", "lower")[..5],
            ["320k", "192k", "128k", "96k", "flac"]
        );
        assert_eq!(
            &order("320k", "higher")[..4],
            ["320k", "flac", "flac24bit", "hires"]
        );
        assert_eq!(order("flac", "skip"), ["flac"]);
        assert_eq!(order("custom", "higher"), ["custom"]);
        assert_eq!(
            &order("atmos_ultra", "lower")[..4],
            ["atmos_ultra", "atmos_pro", "atmos_plus", "atmos"]
        );
        assert_eq!(
            &order("atmos_plus", "higher")[..4],
            ["atmos_plus", "atmos_pro", "atmos_ultra", "master"]
        );
        for quality in super::super::quality_request::ORDER {
            for policy in ["higher", "lower"] {
                let ordered = order(quality, policy);
                assert_eq!(ordered[0], quality);
                assert_eq!(ordered.len(), super::super::quality_request::ORDER.len());
                assert_eq!(
                    ordered
                        .iter()
                        .collect::<std::collections::HashSet<_>>()
                        .len(),
                    super::super::quality_request::ORDER.len()
                );
            }
        }
    }
}
