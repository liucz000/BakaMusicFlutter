use serde_json::{Value, json};

fn tags(value: &Value) -> Vec<Value> {
    value
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|item| {
            let id = &item["id"];
            if !(id.is_string() || id.is_number()) || id == "" {
                return None;
            }
            let mut tag = item.clone();
            let title = item["title"]
                .as_str()
                .or_else(|| item["name"].as_str())
                .filter(|title| !title.trim().is_empty())
                .map(str::to_owned)
                .unwrap_or_else(|| {
                    id.as_str()
                        .map(str::to_owned)
                        .unwrap_or_else(|| id.to_string())
                });
            tag["title"] = Value::String(title);
            Some(tag)
        })
        .collect()
}

pub fn normalize(input: &Value) -> Result<Value, String> {
    let source = &input["tags"];
    let pinned = tags(&source["pinned"]);
    let mut groups = Vec::new();
    if let Some(items) = source["data"].as_array() {
        for group in items {
            let children = tags(&group["data"]);
            if !children.is_empty() {
                groups.push(json!({"title":group["title"].as_str().unwrap_or(""),"data":children}));
            }
        }
    }
    let mut candidates = pinned.clone();
    candidates.extend(tags(if source.is_array() {
        source
    } else {
        &source["data"]
    }));
    for group in &groups {
        candidates.extend(tags(&group["data"]));
    }
    let mut unique = Vec::<Value>::new();
    for candidate in candidates {
        if !unique.iter().any(|item| item["id"] == candidate["id"]) {
            unique.push(candidate);
        }
    }
    let previous = &input["previous"];
    let available: Vec<_> = unique
        .iter()
        .filter(|item| unique.len() == 1 || item["id"] != *previous)
        .collect();
    let selected = if available.is_empty() {
        json!({"id":"","title":""})
    } else {
        let mut bytes = [0; 8];
        getrandom::fill(&mut bytes).map_err(|error| error.to_string())?;
        available[(u64::from_ne_bytes(bytes) % available.len() as u64) as usize].clone()
    };
    Ok(json!({"pinned":pinned,"groups":groups,"all":unique,"selected":selected}))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn merges_grouped_tags_preserving_opaque_ids_and_metadata() {
        let result = normalize(&json!({"previous":42,"tags":{
            "pinned":[{"id":42,"title":"Pinned"}],
            "data":[{"title":"Mood","data":[
                {"id":42,"title":"Duplicate"},
                {"id":"007","title":"Quiet","extra":true},
                {"title":"Invalid"},{"id":"","title":"Default"}
            ]}]
        }}))
        .unwrap();
        assert_eq!(result["all"].as_array().unwrap().len(), 2);
        assert_eq!(result["groups"][0]["title"], "Mood");
        assert_eq!(result["selected"]["id"], "007");
        assert_eq!(result["selected"]["extra"], true);
    }

    #[test]
    fn empty_single_and_flat_tags_have_valid_selections() {
        assert_eq!(normalize(&json!({})).unwrap()["selected"]["id"], "");
        let input = json!({"previous":0,"tags":[{"id":0,"title":"Zero"}]});
        assert_eq!(normalize(&input).unwrap()["selected"]["id"], 0);
        let input = json!({"tags":{"data":[{"id":"flat","title":"Flat"}]}});
        assert_eq!(normalize(&input).unwrap()["all"][0]["id"], "flat");
    }
}
