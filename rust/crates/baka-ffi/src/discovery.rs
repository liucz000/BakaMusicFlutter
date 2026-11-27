use serde_json::{Value, json};

fn tags(value: &Value) -> Vec<Value> {
    value
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|item| {
            let id = Value::from(
                baka_core::plugin_contract::EntityId::try_from(item["id"].clone()).ok()?,
            );
            let mut tag = item.clone();
            tag["id"] = id.clone();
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
    fn extend_unique(target: &mut Vec<Value>, items: impl IntoIterator<Item = Value>) {
        for item in items {
            if !target.iter().any(|old| old["id"] == item["id"]) {
                target.push(item);
            }
        }
    }
    let mut pinned = tags(&source["pinned"]);
    let mut flat = Vec::new();
    let mut groups = Vec::<Value>::new();
    let items = if source.is_array() {
        source.as_array()
    } else {
        source["data"].as_array()
    };
    for item in items.into_iter().flatten() {
        extend_unique(&mut pinned, tags(&item["pinned"]));
        if item["pinned"] == true {
            extend_unique(&mut pinned, tags(&json!([item])));
        }
        let children = tags(&item["data"]);
        if children.is_empty() {
            extend_unique(&mut flat, tags(&json!([item])));
            continue;
        }
        if item["pinned"] == true {
            extend_unique(&mut pinned, children.clone());
        }
        let title = item["title"].as_str().unwrap_or("");
        if let Some(group) = groups.iter_mut().find(|g| g["title"] == title) {
            let mut entries = group["data"].as_array().unwrap().clone();
            extend_unique(&mut entries, children);
            group["data"] = json!(entries);
        } else {
            let mut group = item.clone();
            let mut entries = Vec::new();
            extend_unique(&mut entries, children);
            group["title"] = json!(title);
            group["data"] = json!(entries);
            groups.push(group);
        }
    }
    let mut unique = pinned.clone();
    extend_unique(&mut unique, flat);
    for group in &groups {
        extend_unique(&mut unique, tags(&group["data"]));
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
    #[test]
    fn v2_array_groups_merge_page_fragments_without_losing_typed_ids_or_pins() {
        let result=normalize(&json!({"tags":[
            {"id":"flat","name":"Flat","pinned":true},
            {"title":"Mood","custom":"keep","data":[{"id":42,"title":"Numeric"},{"id":"42","title":"String"},{"id":42,"title":"Duplicate"}]},
            {"title":"Mood","data":[{"id":"quiet","title":"Quiet","extra":true},{"id":42,"title":"Again"}]},
            {"title":"Style","pinned":true,"data":[{"id":"jazz","title":"Jazz"}]},
            {"pinned":[{"id":"ambient","title":"Ambient"}]},
            {"id":42.0,"title":"Another numeric"}
        ]})).unwrap();
        assert_eq!(result["groups"].as_array().unwrap().len(), 2);
        assert_eq!(result["groups"][0]["custom"], "keep");
        assert_eq!(result["groups"][0]["data"].as_array().unwrap().len(), 3);
        assert_eq!(result["groups"][0]["data"][0]["id"], 42);
        assert_eq!(result["groups"][0]["data"][1]["id"], "42");
        assert_eq!(result["groups"][0]["data"][2]["extra"], true);
        assert_eq!(result["pinned"].as_array().unwrap().len(), 3);
        assert_eq!(result["all"].as_array().unwrap().len(), 6);
    }
}
