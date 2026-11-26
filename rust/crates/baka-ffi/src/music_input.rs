use baka_plugin_host::PluginHost;
use serde_json::{Value, json};

pub fn normalize_hints(value: &Value) -> Value {
    let mut result = serde_json::Map::new();
    if let Some(methods) = value.as_object() {
        for (method, hints) in methods {
            let candidates = match hints {
                Value::Array(items) => items.clone(),
                Value::String(_) => vec![hints.clone()],
                _ => continue,
            };
            let mut lines = Vec::new();
            for hint in candidates {
                if let Some(line) = hint.as_str().map(str::trim).filter(|s| !s.is_empty()) {
                    let line = json!(line);
                    if !lines.contains(&line) {
                        lines.push(line);
                    }
                }
            }
            result.insert(method.clone(), json!(lines));
        }
    }
    Value::Object(result)
}

fn text(value: &Value) -> Option<String> {
    match value {
        Value::String(s) => Some(s.trim().to_owned()).filter(|s| !s.is_empty()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

fn input(args: &[Value], limit: usize) -> Result<String, String> {
    let value = args.first().and_then(Value::as_str).unwrap_or("").trim();
    if value.is_empty() || value.chars().count() > limit {
        return Err(format!("Input must contain 1..{limit} characters"));
    }
    Ok(value.to_owned())
}

pub async fn import(host: &PluginHost, platform: &str, args: &[Value]) -> Result<Value, String> {
    let input = input(args, 1000)?;
    let (result, v2) = tokio::time::timeout(
        std::time::Duration::from_secs(120),
        import_result(host, &input),
    )
    .await
    .map_err(|_| "Playlist import timed out".to_owned())??;
    let syncing = args.get(1).is_some_and(|options| options["sync"] == true);
    if syncing {
        let tracks = result
            .as_array()
            .or_else(|| result["musicList"].as_array())
            .ok_or("Invalid sync response")?;
        // worksNum is display metadata, not a completeness contract: providers
        // may count unavailable slots and plugins may deduplicate the snapshot.
        // Pagination failures belong to the plugin; honor explicit end markers.
        if result["hasMore"] == true
            || result["isEnd"] == false
            || tracks
                .iter()
                .any(|t| !t.is_object() || text(&t["id"]).is_none())
        {
            return Err("Incomplete or invalid playlist snapshot".into());
        }
    }
    normalize_sheet_impl(result, platform, &input, syncing, v2)
}

async fn import_result(host: &PluginHost, input: &str) -> Result<(Value, bool), String> {
    let v2 = host
        .eval_json("module.exports.manifest?.apiVersion === 2")
        .await
        .map_err(|e| e.to_string())?;
    if v2 != true {
        return host
            .call_entry("importMusicSheet", &[json!(input)])
            .await
            .map(|value| (value, false))
            .map_err(|e| e.to_string());
    }
    let mut entity = host
        .call_entry("v2:links.resolve", &[json!({"url":input})])
        .await
        .map_err(|e| e.to_string())?;
    if !entity.is_object()
        || text(&entity["id"]).is_none()
        || matches!(entity["type"].as_str(), Some("music" | "track"))
    {
        return Err("V2 link did not resolve to a collection".into());
    }
    // Only an explicit import/refresh enumerates a collection. Ordinary
    // collection browsing retains the provider's lazy cursor pages.
    let mut cursor = Value::Null;
    let mut cursors = std::collections::HashSet::new();
    let mut identities = std::collections::HashSet::new();
    let mut tracks = Vec::new();
    let mut received = 0usize;
    let mut total = None;
    let mut revisions = serde_json::Map::new();
    for field in ["revision", "accountRevision", "sourceRevision"] {
        if let Some(value) = entity.get(field) {
            revisions.insert(field.into(), value.clone());
        }
    }
    for _ in 0..1000 {
        let page = host
            .call_entry(
                "v2:collections.members",
                &[json!({
                    "entity":entity,"kind":"music","cursor":cursor,"limit":100
                })],
            )
            .await
            .map_err(|e| e.to_string())?;
        if let Some(value) = page.get("total").and_then(Value::as_u64) {
            if total.is_some_and(|previous| previous != value) {
                return Err("V2 collection total changed during import".into());
            }
            total = Some(value);
        }
        for field in ["revision", "accountRevision", "sourceRevision"] {
            if let Some(value) = page.get(field) {
                if revisions
                    .get(field)
                    .is_some_and(|previous| previous != value)
                {
                    return Err("V2 collection revision changed during import".into());
                }
                revisions.insert(field.into(), value.clone());
            }
        }
        let items = page["items"]
            .as_array()
            .ok_or("Invalid V2 collection page")?;
        received = received.saturating_add(items.len());
        if received > 100_000 {
            return Err("V2 playlist import exceeds 100000 items".into());
        }
        let before = identities.len();
        for item in items {
            let id = track_identity(item, true).ok_or("Invalid V2 collection member")?;
            if identities.insert(id) {
                tracks.push(item.clone());
            }
        }
        match page.get("nextCursor") {
            Some(Value::Null) => {
                if total.is_some_and(|expected| expected != tracks.len() as u64) {
                    return Err("Incomplete V2 collection snapshot".into());
                }
                entity["musicList"] = json!(tracks);
                entity["isEnd"] = json!(true);
                return Ok((entity, true));
            }
            Some(Value::String(next)) if !next.is_empty() => {
                if identities.len() == before || !cursors.insert(next.clone()) {
                    return Err("V2 collection pagination made no progress".into());
                }
                cursor = json!(next);
            }
            _ => return Err("Invalid V2 collection cursor".into()),
        }
    }
    Err("V2 playlist import exceeds 1000 pages".into())
}

#[cfg(test)]
fn normalize_sheet(result: Value, platform: &str, input: &str) -> Result<Value, String> {
    normalize_sheet_impl(result, platform, input, false, false)
}

fn track_identity(item: &Value, typed: bool) -> Option<String> {
    if !item.is_object() || text(&item["id"]).is_none() {
        return None;
    }
    if typed {
        Some(json!([item.get("source"), item["id"]]).to_string())
    } else {
        text(&item["id"])
    }
}

fn normalize_sheet_impl(
    result: Value,
    platform: &str,
    input: &str,
    allow_empty: bool,
    typed_ids: bool,
) -> Result<Value, String> {
    let mut sheet = result.as_object().cloned().unwrap_or_default();
    let list = result
        .as_array()
        .or_else(|| result.get("musicList").and_then(Value::as_array))
        .ok_or("The plugin did not return a playlist")?;
    let mut seen = std::collections::HashSet::new();
    let mut tracks = Vec::new();
    for item in list {
        let Some(id) = track_identity(item, typed_ids) else {
            continue;
        };
        if !item.is_object() || !seen.insert(id) {
            continue;
        }
        let mut item = item.clone();
        item["platform"] = json!(platform);
        if text(&item["artwork"]).is_none()
            && let Some(cover) = text(&item["coverImg"])
        {
            item["artwork"] = json!(cover);
        }
        tracks.push(item);
    }
    if tracks.is_empty() && !allow_empty {
        return Err("歌单为空或没有有效歌曲".into());
    }
    let identity = format!("{platform}\0{input}");
    let hash = identity.encode_utf16().fold(2166136261u32, |hash, ch| {
        (hash ^ u32::from(ch)).wrapping_mul(16777619)
    });
    if text(&sheet.get("id").cloned().unwrap_or_default()).is_none() {
        sheet.insert("id".into(), json!(format!("import-{hash:x}")));
    }
    let title = sheet
        .get("title")
        .and_then(text)
        .unwrap_or_else(|| "导入的歌单".into());
    let cover = [sheet.get("artwork"), sheet.get("coverImg")]
        .into_iter()
        .flatten()
        .find_map(text)
        .or_else(|| tracks.iter().find_map(|t| text(&t["artwork"])));
    sheet.insert("title".into(), json!(title));
    sheet.insert("artwork".into(), json!(cover));
    sheet.insert("platform".into(), json!(platform));
    // The plugin owns fetching/pagination. Do not overwrite its source total
    // with the number of valid, unique tracks returned by normalization.
    let total = sheet
        .get("worksNum")
        .and_then(text)
        .and_then(|n| n.parse::<usize>().ok())
        .unwrap_or(tracks.len())
        .max(tracks.len());
    sheet.insert("worksNum".into(), json!(total));
    sheet.insert("importedCount".into(), json!(tracks.len()));
    sheet.insert("isImported".into(), json!(true));
    // Trusted provenance comes from the invocation, never the plugin response.
    sheet.remove("importOwnership");
    sheet.insert(
        "importSources".into(),
        json!([{
            "pluginHash": platform, "platform": platform, "input": input
        }]),
    );
    sheet.insert("musicList".into(), json!(tracks));
    Ok(Value::Object(sheet))
}

pub async fn resolve_id(
    host: &PluginHost,
    platform: &str,
    args: &[Value],
) -> Result<Value, String> {
    let input = input(args, 200)?;
    let keys = ["id", "songid", "songmid", "mid", "hash", "copyrightId"];
    if let Some(queue) = args.get(1).and_then(Value::as_array) {
        for (index, track) in queue.iter().enumerate() {
            if track["platform"] == platform
                && keys
                    .iter()
                    .any(|key| text(&track[key]).as_deref() == Some(&input))
            {
                return Ok(json!({"queueIndex": index, "track": track}));
            }
        }
    }
    let mut track = json!({"platform": platform});
    for key in keys {
        track[key] = json!(input);
    }
    if let Ok(Value::Object(info)) = host.call_entry("getMusicInfo", &[track.clone()]).await {
        track.as_object_mut().unwrap().extend(info);
    }
    for key in keys {
        if text(&track[key]).is_none() {
            track[key] = json!(input);
        }
    }
    track["platform"] = json!(platform);
    track["title"] = json!(text(&track["title"]).unwrap_or(input));
    if track["artist"].is_null() {
        track["artist"] = json!("");
    }
    Ok(json!({"track": track}))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn imports_legacy_and_full_sheets_without_losing_metadata() {
        let list = json!([{ "id": 42, "coverImg": "cover", "token": "secret" }, {"id": "42"}, {"title":"invalid"}]);
        let old = normalize_sheet(list.clone(), "plugin", "url").unwrap();
        assert_eq!(old["musicList"].as_array().unwrap().len(), 1);
        assert_eq!(old["musicList"][0]["id"], 42);
        assert_eq!(old["musicList"][0]["token"], "secret");
        assert_eq!(old["artwork"], "cover");
        let full = normalize_sheet(
            json!({"id":7,"title":" title ","description":"desc","musicList":list}),
            "plugin",
            "url",
        )
        .unwrap();
        assert_eq!(full["title"], "title");
        assert_eq!(full["description"], "desc");
        assert!(normalize_sheet(json!([]), "p", "url").is_err());
    }

    #[test]
    fn large_imports_preserve_source_total_and_all_unique_tracks() {
        let mut tracks: Vec<Value> = (0..1928).map(|id| json!({"id": id})).collect();
        tracks.push(json!({"id": "42"}));
        let sheet = normalize_sheet(
            json!({"id": "2784566436", "worksNum": "1930", "musicList": tracks}),
            "fixture",
            "2784566436",
        )
        .unwrap();
        assert_eq!(sheet["worksNum"], 1930);
        assert_eq!(sheet["importedCount"], 1928);
        assert_eq!(sheet["musicList"].as_array().unwrap().len(), 1928);
        assert_eq!(sheet["musicList"][1927]["id"], 1927);
    }

    #[test]
    #[ignore = "Live provider smoke test; set BAKA_QQ_PLUGIN to the updated plugin path"]
    fn live_qq_large_import_uses_plugin_only() {
        let source = std::fs::read_to_string(std::env::var("BAKA_QQ_PLUGIN").unwrap()).unwrap();
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            let host = PluginHost::new("qq-import-smoke").await.unwrap();
            host.load_script(&format!("const UPDATE_URL = '';\n{source}"))
                .await
                .unwrap();
            let sheet = import(
                &host,
                "qq-fixture",
                &[json!("2784566436"), json!({"sync":true})],
            )
            .await
            .unwrap();
            let tracks = sheet["musicList"].as_array().unwrap();
            println!(
                "QQ playlist: title={}, sourceTotal={}, imported={}, first={}, last={}",
                sheet["title"],
                sheet["worksNum"],
                tracks.len(),
                tracks[0]["id"],
                tracks.last().unwrap()["id"]
            );
            assert!(tracks.len() > 1000);
            assert_eq!(sheet["title"], "我喜欢");
            assert!(tracks.iter().all(|track| track["platform"] == "qq-fixture"));
        });
    }

    #[test]
    fn id_resolution_preserves_aliases_and_reuses_queue() {
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            let host = PluginHost::new("input-test").await.unwrap();
            host.load_script("module.exports={getMusicInfo:async t=>({id:42,songmid:'MID',hash:null,title:'Song',platform:'wrong',token:'private'})}").await.unwrap();
            let result = resolve_id(&host,"p", &[json!(" MID ")]).await.unwrap();
            assert_eq!(result["track"]["id"],42);
            assert_eq!(result["track"]["hash"],"MID");
            assert_eq!(result["track"]["platform"],"p");
            assert_eq!(resolve_id(&host,"p", &[json!("MID"),json!([result["track"]])]).await.unwrap()["queueIndex"],0);
            host.load_script("module.exports={getMusicInfo:async()=>{throw Error('offline')}}").await.unwrap();
            assert_eq!(resolve_id(&host,"p", &[json!("001")]).await.unwrap()["track"]["songmid"],"001");
            assert!(resolve_id(&host,"p", &[json!(" ")]).await.is_err());
        });
    }
    #[test]
    fn sync_accepts_empty_but_rejects_partial_or_invalid_snapshots() {
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            let host = PluginHost::new("sync-validation").await.unwrap();
            host.load_script(
                r#"module.exports={importMusicSheet:async input=> {
                if(input==='empty') return [];
                if(input==='partial') return {hasMore:true,musicList:[{id:1}]};
                if(input==='total') return {worksNum:2,musicList:[{id:1}]};
                return [{title:'missing id'}];
            }}"#,
            )
            .await
            .unwrap();
            let result = import(&host, "p", &[json!("empty"), json!({"sync":true})])
                .await
                .unwrap();
            assert_eq!(result["musicList"], json!([]));
            assert_eq!(result["importSources"][0]["input"], "empty");
            let total = import(&host, "p", &[json!("total"), json!({"sync":true})])
                .await
                .unwrap();
            assert_eq!(total["worksNum"], 2);
            assert_eq!(total["musicList"].as_array().unwrap().len(), 1);
            for input in ["partial", "invalid"] {
                assert!(
                    import(&host, "p", &[json!(input), json!({"sync":true})])
                        .await
                        .is_err()
                );
            }
        });
    }
}
