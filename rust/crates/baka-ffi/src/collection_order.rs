use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::HashSet;
use std::ffi::c_char;

fn strings(input: &Value, key: &str) -> Result<Vec<String>, String> {
    serde_json::from_value(input[key].clone()).map_err(|e| format!("{key}: {e}"))
}

fn string_refs<'a>(input: &'a Value, key: &str) -> Result<Vec<&'a str>, String> {
    // Borrow validated strings from the parsed request. On malformed input,
    // retain the original owned deserializer's exact diagnostics.
    Vec::deserialize(&input[key]).map_err(|_| strings(input, key).unwrap_err())
}

fn resolve(input: &Value) -> Result<Value, String> {
    if let Some(items) = input.get("catalogItems") {
        return baka_local_library::catalog_sort::catalog_order(items, &input["sort"])
            .map_err(|error| error.to_string());
    }
    if !input["labels"].is_null() {
        let labels = strings(input, "labels")?;
        if labels.len() > 50_000
            || labels.iter().any(|s| s.len() > 16384)
            || labels.iter().map(String::len).sum::<usize>() > 8 * 1024 * 1024
        {
            return Err("Alphabetic index too large".into());
        }
        return Ok(baka_local_library::alphabetic::order(&labels));
    }
    let saved = string_refs(input, "saved")?;
    let loaded = string_refs(input, "loaded")?;
    let mut seen = HashSet::new();
    // Retain unloaded IDs so pagination and refresh cannot erase their positions.
    let mut order: Vec<_> = saved
        .into_iter()
        .chain(loaded.iter().copied())
        .filter(|id| seen.insert(*id))
        .collect();
    if !input["oldIndex"].is_null() {
        let visible = string_refs(input, "visible")?;
        let visible_set: HashSet<_> = visible.iter().collect();
        let slots: Vec<_> = order
            .iter()
            .enumerate()
            .filter_map(|(i, id)| visible_set.contains(id).then_some(i))
            .collect();
        let old = input["oldIndex"].as_u64().ok_or("Invalid old index")? as usize;
        let new = input["newIndex"].as_u64().ok_or("Invalid new index")? as usize;
        if slots.len() != visible.len() || old >= visible.len() || new > visible.len() {
            return Err("Invalid collection reorder".into());
        }
        let mut moved = visible;
        let item = moved.remove(old);
        moved.insert(if new > old { new - 1 } else { new }, item);
        // Filtered-out songs keep their slots in the complete custom order.
        for (slot, id) in slots.into_iter().zip(moved) {
            order[slot] = id;
        }
    }
    let positions: std::collections::HashMap<_, _> =
        loaded.iter().enumerate().map(|(i, &id)| (id, i)).collect();
    let indices: Vec<_> = order
        .iter()
        .filter_map(|id| positions.get(id).copied())
        .collect();
    Ok(json!({"order": order, "indices": indices}))
}

/// Pure in-memory ordering; no engine, plugin calls, locks or I/O.
///
/// # Safety
/// `input` must point to a NUL-terminated UTF-8 JSON string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_collection_order(input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        let raw = unsafe { super::read_str(input, "input")? };
        let value: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
        super::to_c_string(resolve(&value)?.to_string())
    });
    match result {
        Ok(Ok(ptr)) => ptr,
        other => {
            super::set_last_error(match other {
                Ok(Err(error)) => error,
                _ => "Collection ordering panicked".into(),
            });
            std::ptr::null_mut()
        }
    }
}

#[cfg(test)]
#[path = "collection_order_regression.rs"]
mod regression;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn catalog_request_is_distinct_from_labels_and_saved_order() {
        let input = json!({"catalogItems":[
            {"title":"Zebra","trackCount":2},
            {"title":"Alpha","trackCount":1},
            {"title":"alpha","trackCount":2}
        ], "sort":"countDesc"});
        assert_eq!(resolve(&input).unwrap()["indices"], json!([0, 2, 1]));
        let mut invalid = input;
        invalid["sort"] = json!("duration");
        assert!(resolve(&invalid).is_err());
        assert!(resolve(&json!({"catalogItems":null,"sort":"title"})).is_err());
        assert_eq!(
            resolve(&json!({"labels":["Zebra","Alpha"]})).unwrap()["indices"],
            json!([1, 0])
        );
    }

    #[test]
    fn pagination_and_filtered_moves_preserve_hidden_slots() {
        let result = resolve(&json!({
            "saved": ["a", "hidden", "b", "unloaded", "a"],
            "loaded": ["a", "hidden", "b", "new"],
            "visible": ["a", "b"], "oldIndex": 0, "newIndex": 2
        }))
        .unwrap();
        assert_eq!(
            result["order"],
            json!(["b", "hidden", "a", "unloaded", "new"])
        );
        assert_eq!(result["indices"], json!([2, 1, 0, 3]));
        let restored = resolve(&json!({
            "saved": result["order"], "loaded": ["new", "unloaded", "b", "a"]
        }))
        .unwrap();
        assert_eq!(restored["indices"], json!([2, 3, 1, 0]));
    }

    #[test]
    fn upward_move_and_invalid_indices() {
        let mut input = json!({"saved": [], "loaded": ["a", "b", "c"],
            "visible": ["a", "b", "c"], "oldIndex": 2, "newIndex": 0});
        assert_eq!(resolve(&input).unwrap()["order"], json!(["c", "a", "b"]));
        input["newIndex"] = json!(4);
        assert!(resolve(&input).is_err());
    }
}
