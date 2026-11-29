use baka_plugin_host::PluginHost;
use serde_json::{Value, json};
use std::sync::LazyLock;

// Newline spelling varies across providers. References are protected before
// handling legacy slash-n/escaped breaks so /news and C:\new remain literal.
fn normalize_content(content: String) -> String {
    static URL: LazyLock<regex::Regex> =
        LazyLock::new(|| regex::Regex::new(r"(?i)(?:[a-z][a-z0-9+.-]*://|www\.)[^\s<>]+").unwrap());
    static BREAK: LazyLock<regex::Regex> =
        LazyLock::new(|| regex::Regex::new(r"(?i)<br\s*/?>").unwrap());
    let content = BREAK.replace_all(&content, "\n");
    fn prose(text: &str, output: &mut String) {
        for token in text.split_inclusive(char::is_whitespace) {
            let word = token.trim_end_matches(char::is_whitespace);
            let bytes = word.as_bytes();
            let drive = bytes.len() >= 3
                && bytes[0].is_ascii_alphabetic()
                && bytes[1] == b':'
                && matches!(bytes[2], b'/' | b'\\');
            let relative_file = word.rsplit_once('/').is_some_and(|(_, name)| {
                name.rsplit_once('.').is_some_and(|(_, extension)| {
                    !extension.is_empty()
                        && extension.len() <= 8
                        && extension.chars().all(|c| c.is_ascii_alphanumeric())
                })
            });
            let path = drive
                || word.starts_with("\\\\")
                || word.starts_with("./")
                || word.starts_with("../")
                || word.starts_with("~/")
                || (word.starts_with('/') && word != "/n")
                || relative_file
                || word
                    .match_indices('/')
                    .any(|(i, _)| !word[i..].starts_with("/n"));
            if path {
                output.push_str(token);
            } else {
                output.push_str(
                    &token
                        .replace("\\r\\n", "\n")
                        .replace("\\n", "\n")
                        .replace("\\r", "\n")
                        .replace("/n", "\n"),
                );
            }
        }
    }
    let mut output = String::with_capacity(content.len());
    let mut start = 0;
    for url in URL.find_iter(&content) {
        prose(&content[start..url.start()], &mut output);
        output.push_str(url.as_str());
        start = url.end();
    }
    prose(&content[start..], &mut output);
    output
        .replace("\r\n", "\n")
        .replace(['\r', '\u{2028}', '\u{2029}'], "\n")
}

fn valid_reply_context(value: &Value) -> bool {
    fn bounded(value: &Value, depth: usize) -> bool {
        depth <= 16
            && match value {
                Value::Array(items) => items.iter().all(|v| bounded(v, depth + 1)),
                Value::Object(items) => items.values().all(|v| bounded(v, depth + 1)),
                _ => true,
            }
    }
    value.is_object() && bounded(value, 0) && value.to_string().len() <= 16_384
}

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

fn image_url(value: &Value) -> Option<String> {
    let value = value.as_str()?.trim();
    let url = reqwest::Url::parse(value).ok()?;
    (matches!(url.scheme(), "http" | "https")
        && url.host_str().is_some()
        && url.username().is_empty()
        && url.password().is_none())
    .then(|| value.to_owned())
}

// Providers own service-specific image fields. The shared contract accepts
// images as URL strings or descriptors, retaining original order and metadata.
fn normalize_images(raw: &Value) -> Vec<Value> {
    let mut seen = std::collections::HashSet::new();
    raw["images"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|image| {
            let url = image_url(if image.is_string() {
                image
            } else {
                &image["url"]
            })?;
            if !seen.insert(url.clone()) {
                return None;
            }
            let mut descriptor = json!({"url":url});
            if let Some(thumbnail) = image_url(&image["thumbnailUrl"]) {
                descriptor["thumbnailUrl"] = json!(thumbnail);
            }
            for dimension in ["width", "height"] {
                if let Some(value) = integer(&image[dimension]).filter(|v| *v > 0) {
                    descriptor[dimension] = json!(value);
                }
            }
            Some(descriptor)
        })
        .collect()
}

fn normalize_item(raw: &Value, depth: usize) -> Result<Option<Value>, String> {
    if !raw.is_object() {
        return Ok(None);
    }
    let content = normalize_content(text(field(raw, &["comment", "content", "text"])));
    let images = normalize_images(raw);
    if content.trim().is_empty() && images.is_empty() {
        return Ok(None);
    }
    let context = raw.get("replyContext").filter(|value| !value.is_null());
    if context.is_some_and(|value| !valid_reply_context(value)) {
        return Err("Invalid comment reply context".into());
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
        .map(|v| normalize_item(v, depth + 1))
        .collect::<Result<Vec<_>, _>>()?
        .into_iter()
        .flatten()
        .collect()
    } else {
        Vec::new()
    };
    let quote = if depth < 8 {
        normalize_item(&raw["quote"], depth + 1)?
    } else {
        None
    };
    Ok(Some(json!({
        "id": text(field(raw, &["id", "commentId", "comment_id"])),
        "nickName": text(field(raw, &["nickName", "nickname", "userName", "name"])),
        "avatar": text(field(raw, &["avatar", "userAvatar", "headPic"])),
        "comment": content,
        "images": images,
        "like": integer(field(raw, &["like", "likeCount", "likes", "like_count"])),
        "createAt": time,
        "location": text(field(raw, &["location", "address"])),
        "replies": replies,
        "replyCount": integer(field(raw, &["replyCount", "replyNum"]))
            .filter(|count| *count >= 0),
        "replyContext": context,
        "quote": quote,
    })))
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
    let items: Vec<_> = list
        .iter()
        .map(|v| normalize_item(v, 0))
        .collect::<Result<Vec<_>, _>>()?
        .into_iter()
        .flatten()
        .collect();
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
    let sort = match request.get("sort") {
        None | Some(Value::Null) => "hot",
        Some(Value::String(sort)) if matches!(sort.as_str(), "hot" | "latest") => sort,
        _ => return Err("Invalid comment sort".into()),
    };
    request["sort"] = json!(sort);
    if request
        .get("replyContext")
        .filter(|value| !value.is_null())
        .is_some_and(|value| !valid_reply_context(value))
    {
        return Err("Invalid comment reply context".into());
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
    fn images_survive_without_text_in_comments_replies_and_quotes() {
        let page = normalize_page(json!({"items":[{
            "id":"image-only", "comment":"",
            "images":[{"url":"https://images.example/full.png?token=original", "thumbnailUrl":"https://images.example/thumb.png", "width":"800", "height":600},
                "https://images.example/second.gif", "https://images.example/second.gif",
                {"url":"https://user:password@images.example/private.png"},
                {"url":"file:///private.png"}, {"url":"data:image/png;base64,AA"}, null],
            "replies":[{"id":"reply","images":[{"url":"https://images.example/reply.webp"}]}],
            "quote":{"id":"quote","images":["https://images.example/quote.jpg"]}
        },{"id":"invalid-image-only","images":["javascript:alert(1)"]},
          {"id":"plain","comment":"plain text","images":{"url":"https://images.example/not-an-array"}}], "nextCursor":"next"})).unwrap();
        let items = page["items"].as_array().unwrap();
        assert_eq!(items.len(), 2);
        assert_eq!(items[0]["comment"], "");
        assert_eq!(
            items[0]["images"],
            json!([
                {"url":"https://images.example/full.png?token=original", "thumbnailUrl":"https://images.example/thumb.png", "width":800,"height":600},
                {"url":"https://images.example/second.gif"}
            ])
        );
        assert_eq!(
            items[0]["replies"][0]["images"][0]["url"],
            "https://images.example/reply.webp"
        );
        assert_eq!(
            items[0]["quote"]["images"][0]["url"],
            "https://images.example/quote.jpg"
        );
        assert_eq!(items[1]["images"], json!([]));
        assert_eq!(page["nextCursor"], "next");
    }

    #[test]
    fn plugin_image_only_response_survives_actual_native_dispatch() {
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            let host = PluginHost::new("test.fixture").await.unwrap();
            host.load_v2_script("// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:['comments.list']},handlers:{comments:{list:async()=>({items:[{id:'picture',images:[{url:'https://images.example/comment.jpg',width:400,height:300}],replies:[{images:['https://images.example/reply.jpg']}]}],nextCursor:null})}}}").await.unwrap();
            let result = resolve(&host, &[json!({"entity":{"id":42},"limit":30})]).await.unwrap();
            assert_eq!(result["items"][0]["id"], "picture");
            assert_eq!(result["items"][0]["images"][0]["width"], 400);
            assert_eq!(result["items"][0]["replies"][0]["images"][0]["url"], "https://images.example/reply.jpg");
        });
    }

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
            host.load_v2_script("// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"entities.get\", \"comments.list\"]},handlers:{entities:{get:async()=>({id:'wrong',platform:'wrong',songmid:'MID',token:null})},comments:{list:async({entity:t,cursor:p,sort,replyContext}) =>({items:[{comment:JSON.stringify([t,p,sort,replyContext??null])}],nextCursor:null})}}}").await.unwrap();
            let result = resolve(&host, &[json!({"entity":{"id":42,"platform":"original","token":"private"},"cursor":"second","limit":30})]).await.unwrap();
            let received: Value = serde_json::from_str(result["items"][0]["comment"].as_str().unwrap()).unwrap();
            assert_eq!(received, json!([{"id":42,"platform":"original","token":"private","songmid":"MID","qualities":null,"source":null},"second","hot",null]));
            for sort in ["hot", "latest"] {
                let context = json!({"thread":"original-thread","token":[1,"opaque"]});
                let result = resolve(&host, &[json!({"entity":{"id":42},"cursor":"thread-page","sort":sort,"replyContext":context})]).await.unwrap();
                let received: Value = serde_json::from_str(result["items"][0]["comment"].as_str().unwrap()).unwrap();
                assert_eq!(received[1], "thread-page");
                assert_eq!(received[2], sort);
                assert_eq!(received[3], context);
            }
            for request in [json!({"sort":"newest"}), json!({"sort":1}), json!({"replyContext":[]})] {
                let mut request = request;
                request["entity"] = json!({"id":42});
                assert!(resolve(&host, &[request]).await.is_err());
            }
        });
    }

    #[test]
    fn newline_spellings_preserve_references_and_replies() {
        let page = normalize_page(json!({"items":[{
            "comment":"One/nTwo\\nThree\\r\\nFour\r\nFive\rSix\u{2028}Seven<BR />Eight",
            "replies":[
                {"id":"a","nickName":"First","avatar":"https://avatar.example/new.png","comment":"A/nB"},
                {"id":"b","nickName":"Second","avatar":"https://avatar.example/next.png","comment":"C\\nD"}
            ],
            "replyCount":12,
            "replyContext":{"thread":"opaque","path":"/notes/song"},
            "quote":{"id":"parent","nickName":"Parent","comment":"Quoted/ntext"}
        }],"nextCursor":null})).unwrap();
        let item = &page["items"][0];
        assert_eq!(
            item["comment"],
            "One\nTwo\nThree\nFour\nFive\nSix\nSeven\nEight"
        );
        assert_eq!(item["replies"].as_array().unwrap().len(), 2);
        assert_eq!(item["replies"][0]["nickName"], "First");
        assert_eq!(
            item["replies"][1]["avatar"],
            "https://avatar.example/next.png"
        );
        assert_eq!(item["replies"][0]["comment"], "A\nB");
        assert_eq!(item["quote"]["comment"], "Quoted\ntext");
        assert_eq!(item["replyCount"], 12);
        assert_eq!(item["replyContext"]["path"], "/notes/song");
        let references = r"https://example.test/news/next?name=new www.example.test/news C:/new/music C:\new\rock /notes/song notes/new.txt a/names/file";
        assert_eq!(normalize_content(references.into()), references);
        assert_eq!(
            normalize_content("前文/n后文 /n next/nline".into()),
            "前文\n后文 \n next\nline"
        );
    }

    #[test]
    fn reply_contexts_and_quote_depth_are_bounded() {
        assert!(!valid_reply_context(&json!([])));
        assert!(!valid_reply_context(&json!({"tooBig":"x".repeat(16_384)})));
        let mut nested = json!({"key":1});
        for _ in 0..18 {
            nested = json!({"nested":nested});
        }
        assert!(!valid_reply_context(&nested));
        assert!(
            normalize_page(json!({"items":[{"comment":"x","replyContext":[]}],"nextCursor":null}))
                .is_err()
        );
        let mut nested = json!({"comment":"leaf"});
        for _ in 0..10 {
            nested = json!({"comment":"parent","quote":nested.clone(),"replies":[nested]});
        }
        let page = normalize_page(json!({"items":[nested],"nextCursor":null})).unwrap();
        let mut item = &page["items"][0];
        for _ in 0..8 {
            item = &item["replies"][0];
        }
        assert_eq!(item["replies"], json!([]));
        assert!(item["quote"].is_null());
    }
}
