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

fn available_order(preferred: &str, policy: &str, track: &Value) -> Vec<String> {
    order(preferred, policy)
        .into_iter()
        .filter(|quality| {
            super::quality_request::ensure_available(track, quality, &Value::Null).is_ok()
        })
        .collect()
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
        super::to_c_string(
            serde_json::json!(available_order(preferred, policy, &value["track"])).to_string(),
        )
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
    fn download_candidates_respect_known_song_qualities_without_running_provider() {
        let track = serde_json::json!({"qualities":{"flac":{},"128k":{"size":1024}}});
        assert_eq!(available_order("hires", "lower", &track), ["flac", "128k"]);
        assert_eq!(available_order("320k", "higher", &track), ["flac", "128k"]);
        assert!(available_order("hires", "skip", &track).is_empty());
        assert_eq!(available_order("flac", "skip", &track), ["flac"]);
        assert_eq!(
            available_order("custom", "higher", &Value::Null),
            ["custom"]
        );
        assert_eq!(
            available_order("hires", "lower", &serde_json::json!({})),
            order("hires", "lower")
        );
    }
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
            &order("atmos_pro", "lower")[..3],
            ["atmos_pro", "atmos_plus", "atmos"]
        );
        assert_eq!(
            &order("atmos_plus", "higher")[..4],
            ["atmos_plus", "atmos_pro", "master", "atmos"]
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
