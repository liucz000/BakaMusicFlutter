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

fn normalize_page(mut raw: Value) -> Result<Value, String> {
    let list = raw["items"]
        .as_array()
        .ok_or("Invalid plugin comment response")?;
    if !matches!(
        raw.get("nextCursor"),
        Some(Value::Null) | Some(Value::String(_))
    ) {
        return Err("Invalid comment cursor".into());
    }
    let items: Vec<_> = list.iter().filter_map(|v| normalize_item(v, 0)).collect();
    raw["items"] = json!(items);
    Ok(raw)
}
pub async fn resolve(host: &PluginHost, args: &[Value]) -> Result<Value, String> {
    if args.len() != 1 {
        return Err("comments require one named request".into());
    }
    let mut request = args[0].clone();
    let mut track = request["entity"]
        .as_object()
        .cloned()
        .map(Value::Object)
        .ok_or("Missing comment entity")?;
    if !matches!(
        request.get("cursor"),
        None | Some(Value::Null) | Some(Value::String(_))
    ) {
        return Err("Invalid comment cursor".into());
    }
    let limit = request.get("limit").and_then(Value::as_u64).unwrap_or(30);
    if !(1..=100).contains(&limit) {
        return Err("Invalid comment limit".into());
    }
    request["limit"] = json!(limit);
    if let Ok(info) = host
        .call_entry("entities.get", &[json!({"entity":track})])
        .await
    {
        super::quality_request::merge_metadata(&mut track, info);
    }
    request["entity"] = track;
    let result = host
        .call_entry("comments.list", &[request])
        .await
        .map_err(|e| e.to_string())?;
    normalize_page(result)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn aliases_replies_and_pagination() {
        let page = normalize_page(json!({"items": [{"commentId": 42, "content": "Hello", "time": 1700000000, "likeCount": "12", "replyList": [{"text": "Reply"}]}, null], "nextCursor": "more"})).unwrap();
        assert_eq!(page["items"][0]["id"], "42");
        assert_eq!(page["items"][0]["createAt"], 1700000000000_i64);
        assert_eq!(page["items"][0]["like"], 12);
        assert_eq!(page["items"][0]["replies"][0]["comment"], "Reply");
        assert_eq!(page["nextCursor"], "more");
        assert_eq!(
            normalize_page(json!({"items": [], "nextCursor": "more"})).unwrap()["nextCursor"],
            "more"
        );
        assert!(normalize_page(json!({"error": "offline"})).is_err());
        assert_eq!(
            normalize_page(json!({"items":[],"nextCursor":null})).unwrap()["items"],
            json!([])
        );
    }

    #[test]
    fn plugin_receives_original_identity_and_page() {
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            let host = PluginHost::new("test.fixture").await.unwrap();
            host.load_v2_script("// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"entities.get\", \"comments.list\"]},handlers:{entities:{get:async()=>({id:'wrong',platform:'wrong',songmid:'MID',token:null})},comments:{list:async({entity:t,cursor:p}) =>({items:[{comment:JSON.stringify([t,p])}],nextCursor:null})}}}").await.unwrap();
            let result = resolve(&host, &[json!({"entity":{"id":42,"platform":"original","token":"private"},"cursor":"second","limit":30})]).await.unwrap();
            let received: Value = serde_json::from_str(result["items"][0]["comment"].as_str().unwrap()).unwrap();
            assert_eq!(received, json!([{"id":42,"platform":"original","token":"private","songmid":"MID","qualities":null,"source":null},"second"]));
        });
    }
}
