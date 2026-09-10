use baka_plugin_host::PluginHost;
use serde_json::{Value, json};

fn field<'a>(value: &'a Value, keys: &[&str]) -> &'a Value {
    keys.iter()
        .map(|k| &value[*k])
        .find(|v| !v.is_null())
        .unwrap_or(&Value::Null)
}

fn text(value: &Value) -> String {
    match value {
        Value::String(s) => s.clone(),
        Value::Number(n) => n.to_string(),
        _ => String::new(),
    }
}

fn integer(value: &Value) -> Option<i64> {
    value.as_i64().or_else(|| value.as_str()?.parse().ok())
}

fn normalize_item(raw: &Value, depth: usize) -> Option<Value> {
    if !raw.is_object() {
        return None;
    }
    let content = text(field(raw, &["comment", "content", "text"]));
    if content.trim().is_empty() {
        return None;
    }
    let time = integer(field(raw, &["createAt", "createdAt", "timestamp", "time"]))
        .filter(|t| *t > 0)
        .map(|t| if t < 100_000_000_000 { t * 1000 } else { t })
        .filter(|t| *t <= 8_640_000_000_000_000);
    let replies: Vec<Value> = if depth < 8 {
        [
            "replies",
            "replyList",
            "subComments",
            "children",
            "replys",
            "sub_comment",
            "reply_list",
        ]
        .iter()
        .filter_map(|key| raw[*key].as_array())
        .find(|a| !a.is_empty())
        .into_iter()
        .flatten()
        .filter_map(|v| normalize_item(v, depth + 1))
        .collect()
    } else {
        Vec::new()
    };
    Some(json!({
        "id": text(field(raw, &["id", "commentId", "comment_id"])),
        "nickName": text(field(raw, &["nickName", "nickname", "userName", "name"])),
        "avatar": text(field(raw, &["avatar", "userAvatar", "headPic"])),
        "comment": content,
        "like": integer(field(raw, &["like", "likeCount", "likes", "like_count"])),
        "createAt": time,
        "location": text(field(raw, &["location", "address"])),
        "replies": replies,
    }))
}

fn normalize_page(raw: Value) -> Result<Value, String> {
    if raw["isEnd"] == true && field(&raw, &["data", "comments", "items"]).is_null() {
        return Ok(json!({"items": [], "isEnd": true}));
    }
    let list = raw
        .as_array()
        .or_else(|| field(&raw, &["data", "comments", "items"]).as_array())
        .ok_or("Invalid plugin comment response")?;
    let items: Vec<_> = list.iter().filter_map(|v| normalize_item(v, 0)).collect();
    let is_end = list.is_empty()
        || raw["isEnd"]
            .as_bool()
            .or_else(|| raw["hasMore"].as_bool().map(|v| !v))
            .unwrap_or(true);
    Ok(json!({"items": items, "isEnd": is_end}))
}

pub async fn resolve(host: &PluginHost, args: &[Value]) -> Result<Value, String> {
    let mut track = args
        .first()
        .filter(|v| v.is_object())
        .cloned()
        .ok_or("Missing comment track")?;
    let page = args
        .get(1)
        .and_then(Value::as_u64)
        .filter(|p| *p > 0)
        .ok_or("Invalid comment page")?;
    if let Ok(Value::Object(info)) = host.call_entry("getMusicInfo", &[track.clone()]).await {
        for (key, value) in info {
            if key != "id" && key != "platform" && !value.is_null() {
                track[&key] = value;
            }
        }
    }
    let result = host
        .call_entry("getMusicComments", &[track, json!(page)])
        .await
        .map_err(|e| e.to_string())?;
    normalize_page(result)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn aliases_replies_and_pagination() {
        let page = normalize_page(json!({"data": [{"commentId": 42, "content": "Hello", "time": 1700000000, "likeCount": "12", "replyList": [{"text": "Reply"}]}, null], "isEnd": false})).unwrap();
        assert_eq!(page["items"][0]["id"], "42");
        assert_eq!(page["items"][0]["createAt"], 1700000000000_i64);
        assert_eq!(page["items"][0]["like"], 12);
        assert_eq!(page["items"][0]["replies"][0]["comment"], "Reply");
        assert_eq!(page["isEnd"], false);
        assert_eq!(
            normalize_page(json!({"data": [], "isEnd": false})).unwrap()["isEnd"],
            true
        );
        assert!(normalize_page(json!({"error": "offline"})).is_err());
        assert_eq!(
            normalize_page(json!({"isEnd": true})).unwrap()["items"],
            json!([])
        );
    }

    #[test]
    fn plugin_receives_original_identity_and_page() {
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            let host = PluginHost::new("comments").await.unwrap();
            host.load_script("module.exports={getMusicInfo:async()=>({id:'wrong',platform:'wrong',songmid:'MID',token:null}),getMusicComments:async(t,p)=>({data:[{comment:JSON.stringify([t,p])}],isEnd:true})}").await.unwrap();
            let result = resolve(&host, &[json!({"id":42,"platform":"original","token":"private"}), json!(2)]).await.unwrap();
            let received: Value = serde_json::from_str(result["items"][0]["comment"].as_str().unwrap()).unwrap();
            assert_eq!(received, json!([{"id":42,"platform":"original","token":"private","songmid":"MID"},2]));
        });
    }
}
