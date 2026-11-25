use super::*;

// Frozen original resolver, including owned strings and validation errors.
fn original(input: &Value) -> Result<Value, String> {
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
    let saved = strings(input, "saved")?;
    let loaded = strings(input, "loaded")?;
    let mut seen = HashSet::new();
    // Retain unloaded IDs so pagination and refresh cannot erase their positions.
    let mut order: Vec<_> = saved
        .into_iter()
        .chain(loaded.iter().cloned())
        .filter(|id| seen.insert(id.clone()))
        .collect();
    if !input["oldIndex"].is_null() {
        let visible = strings(input, "visible")?;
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
        loaded.iter().enumerate().map(|(i, id)| (id, i)).collect();
    let indices: Vec<_> = order
        .iter()
        .filter_map(|id| positions.get(id).copied())
        .collect();
    Ok(json!({"order": order, "indices": indices}))
}

#[test]
fn borrowed_strings_reference_the_original_request_and_results_own_their_data() {
    let input = json!({"loaded": ["[\"qq\",7]", "[\"qq\",\"7\"]", "escaped\0中文", ""]});
    let refs = string_refs(&input, "loaded").unwrap();
    for (value, original) in refs.iter().zip(input["loaded"].as_array().unwrap()) {
        let original = original.as_str().unwrap();
        assert_eq!(*value, original);
        assert_eq!(value.as_ptr(), original.as_ptr());
    }
    let result = {
        let input = json!({"saved":["hidden", "a"], "loaded":["a", "a", "b"]});
        resolve(&input).unwrap()
    };
    assert_eq!(
        result,
        json!({"order":["hidden", "a", "b"],"indices":[1,2]})
    );
}

#[test]
fn borrowed_resolution_matches_original_moves_duplicates_and_errors() {
    let mut state = 1947u64;
    let mut next = || {
        state = state.wrapping_mul(6364136223846793005).wrapping_add(1);
        (state >> 32) as usize
    };
    for count in [0, 1, 5, 100] {
        for _ in 0..100 {
            let loaded: Vec<_> = (0..count)
                .map(|_| format!("[\"source\",{}]", next() % (count + 1)))
                .collect();
            let saved: Vec<_> = (0..count)
                .map(|_| format!("[\"source\",{}]", next() % (count * 2 + 1)))
                .collect();
            let mut input = json!({"saved":saved, "loaded":loaded});
            assert_eq!(resolve(&input), original(&input));
            let baseline = original(&input).unwrap();
            let mut visible: Vec<_> = baseline["order"]
                .as_array()
                .unwrap()
                .iter()
                .filter(|_| next() % 2 == 0)
                .cloned()
                .collect();
            if next() % 2 == 0 {
                visible.reverse();
            }
            input["visible"] = json!(visible);
            input["oldIndex"] = json!(next() % (visible.len() + 1));
            input["newIndex"] = json!(next() % (visible.len() + 2));
            assert_eq!(resolve(&input), original(&input), "input={input}");
        }
    }
    for key in ["saved", "loaded", "visible", "oldIndex", "newIndex"] {
        for value in [
            Value::Null,
            json!(false),
            json!(3),
            json!(-1),
            json!(1.5),
            json!("x"),
            json!({}),
            json!(["a", 1]),
            json!(["a", "a"]),
        ] {
            let mut input = json!({"saved":[],"loaded":["a","b"],"visible":["a","b"],"oldIndex":0,"newIndex":2});
            input[key] = value;
            assert_eq!(resolve(&input), original(&input), "input={input}");
        }
    }
    for input in [
        json!({}),
        json!({"labels":["A","中"],"saved":false}),
        json!({"labels":[1]}),
        json!({"saved":["","\0","中文","\""],"loaded":["\"","\0",""]}),
    ] {
        assert_eq!(resolve(&input), original(&input));
    }
}

#[test]
#[ignore = "manual host timing, not device frame-rate evidence"]
fn custom_order_measurement() {
    use std::{hint::black_box, time::Instant};
    for count in [1000, 10000, 50000] {
        let loaded: Vec<_> = (0..count)
            .map(|i| format!("[\"provider\",\"track-{i}\"]"))
            .collect();
        let saved: Vec<_> = loaded.iter().rev().cloned().collect();
        let input = json!({"saved":saved,"loaded":loaded});
        let expected = original(&input).unwrap();
        let mut before = Vec::new();
        let mut after = Vec::new();
        let measure = |operation: fn(&Value) -> Result<Value, String>| {
            let start = Instant::now();
            let value = operation(black_box(&input)).unwrap();
            let elapsed = start.elapsed().as_micros();
            assert_eq!(value, expected);
            elapsed
        };
        for round in 0..10 {
            let (a, b) = if round % 2 == 0 {
                (measure(original), measure(resolve))
            } else {
                let b = measure(resolve);
                (measure(original), b)
            };
            if round >= 3 {
                before.push(a);
                after.push(b);
            }
        }
        before.sort();
        after.sort();
        println!(
            "custom order {count}: owned={} us borrowed={} us (median of seven)",
            before[3], after[3]
        );
    }
}
