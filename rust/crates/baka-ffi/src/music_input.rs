use baka_plugin_host::PluginHost;
use serde_json::{Value, json};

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

pub async fn import(host: &PluginHost, provider_id: &str, args: &[Value]) -> Result<Value, String> {
    let input = input(args, 1000)?;
    let result = tokio::time::timeout(
        std::time::Duration::from_secs(120),
        import_result(host, &input),
    )
    .await
    .map_err(|_| "Playlist import timed out".to_owned())??;
    let syncing = args.get(1).is_some_and(|options| options["sync"] == true);
    normalize_sheet_impl(result, provider_id, &input, syncing)
}

async fn import_result(host: &PluginHost, input: &str) -> Result<Value, String> {
    let reference = host
        .call_entry("links.resolve", &[json!({"url":input})])
        .await
        .map_err(|e| e.to_string())?;
    if !reference.is_object()
        || text(&reference["id"]).is_none()
        || matches!(reference["type"].as_str(), Some("music" | "track"))
    {
        return Err("V2 link did not resolve to a collection".into());
    }
    let mut entity = reference.clone();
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
                "collections.members",
                &[json!({
                    "entity":reference,"kind":"music","cursor":cursor,"limit":100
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
        for metadata in [&page, page.get("entity").unwrap_or(&Value::Null)] {
            for field in ["revision", "accountRevision", "sourceRevision"] {
                if let Some(value) = metadata.get(field) {
                    if revisions
                        .get(field)
                        .is_some_and(|previous| previous != value)
                    {
                        return Err("V2 collection revision changed during import".into());
                    }
                    revisions.insert(field.into(), value.clone());
                }
            }
        }
        if let Some(metadata) = page.get("entity") {
            let metadata = metadata
                .as_object()
                .ok_or("Invalid V2 collection metadata")?;
            for (key, value) in metadata {
                if matches!(
                    key.as_str(),
                    "id" | "type"
                        | "kind"
                        | "providerId"
                        | "sourceId"
                        | "source"
                        | "context"
                        | "cursor"
                ) || value.is_null()
                {
                    continue;
                }
                entity[key] = value.clone();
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
            let id = track_identity(item).ok_or("Invalid V2 collection member")?;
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
                return Ok(entity);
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
fn normalize_sheet(result: Value, provider_id: &str, input: &str) -> Result<Value, String> {
    normalize_sheet_impl(result, provider_id, input, false)
}

fn track_identity(item: &Value) -> Option<String> {
    if !item.is_object() || text(&item["id"]).is_none() {
        return None;
    }
    let id = baka_core::plugin_contract::EntityId::try_from(item["id"].clone()).ok()?;
    Some(
        json!([
            item.get("providerId"),
            item.get("kind"),
            serde_json::Value::from(id)
        ])
        .to_string(),
    )
}

fn normalize_sheet_impl(
    result: Value,
    provider_id: &str,
    input: &str,
    allow_empty: bool,
) -> Result<Value, String> {
    let mut sheet = result.as_object().cloned().unwrap_or_default();
    let list = result
        .as_array()
        .or_else(|| result.get("musicList").and_then(Value::as_array))
        .ok_or("The plugin did not return a playlist")?;
    let mut seen = std::collections::HashSet::new();
    let mut tracks = Vec::new();
    for item in list {
        let id = track_identity(item).ok_or("Invalid collection member")?;
        if item.get("providerId").is_some_and(|id| id != provider_id) {
            return Err("collection entity provider identity mismatch".into());
        }
        if !item.is_object() || !seen.insert(id) {
            continue;
        }
        let mut item = item.clone();
        item["providerId"] = json!(provider_id);
        item["kind"] = json!("music");
        // Provider metadata may not introduce the retired application alias.
        item.as_object_mut().unwrap().remove("platform");
        item = baka_core::entity_snapshot::canonicalize(&item)?;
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
    let identity = format!("{provider_id}\0{input}");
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
    // Imported playlists have a collection owner, independent of each remote
    // member's provider routing and the retained import-source provenance.
    sheet.remove("providerId");
    sheet.insert("ownerId".into(), json!(provider_id));
    sheet.remove("platform");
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
            "providerId": provider_id, "input": input
        }]),
    );
    sheet.insert("musicList".into(), json!(tracks));
    Ok(Value::Object(sheet))
}

fn input_music_identity(value: &Value, provider_id: &str) -> Result<Value, String> {
    if !value.is_object()
        || ["kind", "type"].iter().any(|key| {
            value
                .get(*key)
                .is_some_and(|kind| !matches!(kind.as_str(), Some("music" | "track")))
        })
    {
        return Err("Input did not resolve to a music entity".into());
    }
    let mut entity = value.clone();
    entity["providerId"] = json!(provider_id);
    entity["kind"] = json!("music");
    entity.as_object_mut().unwrap().remove("platform");
    baka_core::entity_snapshot::canonicalize(&entity)
}

fn contains_input_link(input: &str) -> bool {
    let lower = input.to_ascii_lowercase();
    lower.contains("https://") || lower.contains("http://")
}

pub async fn resolve_id(
    host: &PluginHost,
    provider_id: &str,
    args: &[Value],
) -> Result<Value, String> {
    let input = input(args, 1000)?;
    let is_link = contains_input_link(&input);
    let queue = args.get(1).and_then(Value::as_array);
    let keys = ["id", "songid", "songmid", "mid", "hash", "copyrightId"];
    // A previously stored caption is not a resolved song identity. Resolve link
    // inputs before queue lookup, while preserving the ordinary ID/alias fast path.
    if !is_link && let Some(queue) = queue {
        for (index, track) in queue.iter().enumerate() {
            if track["providerId"] == provider_id
                && !track["id"].as_str().is_some_and(contains_input_link)
                && keys
                    .iter()
                    .any(|key| text(&track[key]).as_deref() == Some(&input))
            {
                return Ok(json!({"queueIndex": index, "track": track}));
            }
        }
    }
    let mut track = json!({"providerId":provider_id,"kind":"music","id":input});
    let mut established = false;
    let manifest = host.manifest().await.map_err(|e| e.to_string())?;
    if is_link
        && manifest["capabilities"]
            .as_array()
            .is_some_and(|caps| caps.iter().any(|cap| cap == "links.resolve"))
    {
        // Some providers only resolve collection links here, while their music
        // detail handler accepts song URLs directly. Preserve that lookup path.
        let reference = host
            .call_entry("links.resolve", &[json!({"url":input,"kind":"music"})])
            .await;
        if let Ok(reference) = reference
            && !reference.is_null()
        {
            if reference
                .get("providerId")
                .is_some_and(|owner| owner != provider_id)
            {
                return Err("Resolved input provider identity mismatch".into());
            }
            track = input_music_identity(&reference, provider_id)?;
            established = track["id"] != input;
        }
    }
    if let Ok(Value::Object(info)) = host
        .call_entry("entities.get", &[json!({"entity":track})])
        .await
    {
        let info = Value::Object(info);
        if !established && info.get("id").is_some_and(|id| !id.is_null()) {
            // Initial lookup establishes identity. Ordinary metadata refreshes
            // elsewhere still cannot replace the identity of an existing song.
            track["id"] = input_music_identity(&info, provider_id)?["id"].clone();
            established = !is_link || track["id"] != input;
        }
        super::quality_request::merge_metadata(&mut track, info);
    }
    if is_link && !established {
        return Err("The share link did not resolve to a music entity".into());
    }
    track["providerId"] = json!(provider_id);
    track["kind"] = json!("music");
    track["title"] = json!(text(&track["title"]).unwrap_or(input));
    if track["artist"].is_null() {
        track["artist"] = json!("");
    }
    track = baka_core::entity_snapshot::canonicalize(&track)?;
    if let Some(queue) = queue {
        if let Some((index, queued)) = queue
            .iter()
            .enumerate()
            .find(|(_, queued)| queued["providerId"] == provider_id && queued["id"] == track["id"])
        {
            return Ok(json!({"queueIndex":index,"track":queued}));
        }
    }
    Ok(json!({"track": track}))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn imports_typed_full_sheets_without_losing_metadata() {
        let list = json!([{ "id": 42, "coverImg": "cover", "token": "secret" }, {"id": "42"}]);
        let old = normalize_sheet(list.clone(), "plugin", "url").unwrap();
        assert_eq!(old["musicList"].as_array().unwrap().len(), 2);
        assert!(
            normalize_sheet(json!({"musicList":[{"title":"invalid"}]}), "plugin", "url").is_err()
        );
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
        assert_eq!(sheet["importedCount"], 1929);
        assert_eq!(sheet["musicList"].as_array().unwrap().len(), 1929);
        assert_eq!(sheet["musicList"][1927]["id"], 1927);
    }

    #[test]
    #[ignore = "Live provider smoke test; set BAKA_QQ_PLUGIN to the updated plugin path"]
    fn live_qq_large_import_uses_plugin_only() {
        let source = std::fs::read_to_string(std::env::var("BAKA_QQ_PLUGIN").unwrap()).unwrap();
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            let host = PluginHost::new("org.bakamusic.qq").await.unwrap();
            host.load_v2_script(&source).await.unwrap();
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
            assert!(
                tracks
                    .iter()
                    .all(|track| track["providerId"] == "qq-fixture")
            );
        });
    }

    #[test]
    fn id_resolution_preserves_aliases_and_reuses_queue() {
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            let host = PluginHost::new("test.fixture").await.unwrap();
            host.load_v2_script("// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"entities.get\"]},handlers:{entities:{get:async ({entity:t}) =>({id:42,songmid:'MID',hash:null,title:'Song',providerId:'wrong',platform:'legacy',token:'private'})}}}").await.unwrap();
            let result = resolve_id(&host,"p", &[json!(" MID ")]).await.unwrap();
            assert_eq!(result["track"]["id"],42);
            assert!(result["track"]["hash"].is_null());
            assert_eq!(result["track"]["providerId"],"p");
            assert_eq!(resolve_id(&host,"p", &[json!("MID"),json!([result["track"]])]).await.unwrap()["queueIndex"],0);
            let host = PluginHost::new("test.fixture").await.unwrap();
            host.load_v2_script("// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"entities.get\"]},handlers:{entities:{get:async()=>{throw Error('offline')}}}}").await.unwrap();
            assert_eq!(resolve_id(&host,"p", &[json!("001")]).await.unwrap()["track"]["id"],"001");
            assert!(resolve_id(&host,"p", &[json!(" ")]).await.is_err());
        });
    }

    #[test]
    fn shared_song_input_establishes_typed_identity_before_metadata_and_queue_reuse() {
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            let host = PluginHost::new("test.input.canonical").await.unwrap();
            host.load_v2_script(r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.input.canonical',sourceId:'input.v1',name:'Input',author:'Tests',version:'1.0.0',capabilities:['links.resolve','entities.get']},handlers:{
links:{resolve:({url,kind})=>{if(kind!=='music')throw Error('missing music intent');return {id:'7212881424938960908',type:'music',opaque:'source-context'};}},
entities:{get:({entity})=>{if(entity.id!=='7212881424938960908'||entity.opaque!=='source-context')throw Error('unresolved input');return {id:999,title:'すずめ feat.十明',artist:'RADWIMPS',providerId:'foreign',kind:'music'};}}
}};"#).await.unwrap();
            let input = "《すずめ feat.十明》@汽水音乐 https://qishui.douyin.com/s/i4Rt66s2/";
            let result = resolve_id(&host, "test.input.canonical", &[json!(input)]).await.unwrap();
            assert_eq!(result["track"]["id"], "7212881424938960908");
            assert_eq!(result["track"]["providerId"], "test.input.canonical");
            assert_eq!(result["track"]["kind"], "music");
            assert_eq!(result["track"]["title"], "すずめ feat.十明");
            assert_eq!(result["track"]["opaque"], "source-context");
            let queue = json!([{"id":"other","providerId":"foreign","kind":"music"}, result["track"]]);
            let reused = resolve_id(&host, "test.input.canonical", &[json!(input), queue]).await.unwrap();
            assert_eq!(reused["queueIndex"], 1);
            assert_eq!(reused["track"]["id"], "7212881424938960908");
        });
    }

    #[test]
    fn input_identity_rejects_unresolved_links_wrong_kinds_and_invalid_resolved_ids() {
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            for result in ["null", "{id:'7',type:'sheet'}", "{id:'7',kind:'artist'}", "{id:{bad:1},type:'music'}", "{id:'7',type:'music',providerId:'foreign'}"] {
                let host = PluginHost::new("test.input.invalid").await.unwrap();
                host.load_v2_script(&format!("// @baka-provider 2\nmodule.exports={{manifest:{{apiVersion:2,kind:'provider',id:'test.input.invalid',sourceId:'input.v1',name:'Input',author:'Tests',version:'1.0.0',capabilities:['links.resolve','entities.get']}},handlers:{{links:{{resolve:()=>({result})}},entities:{{get:()=>null}}}}}};")).await.unwrap();
                assert!(resolve_id(&host, "test.input.invalid", &[json!("https://example.test/song")]).await.is_err(), "accepted {result}");
            }
        });
    }

    #[test]
    fn input_identity_allows_metadata_only_link_resolution_without_changing_id_type() {
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            let host = PluginHost::new("test.input.metadata").await.unwrap();
            host.load_v2_script(r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.input.metadata',sourceId:'input.v1',name:'Input',author:'Tests',version:'1.0.0',capabilities:['entities.get']},handlers:{entities:{get:()=>({id:42,title:'Song',songmid:'MID'})}}};"#).await.unwrap();
            let result = resolve_id(&host, "test.input.metadata", &[json!("https://example.test/song")]).await.unwrap();
            assert_eq!(result["track"]["id"], 42);
            assert_eq!(result["track"]["songmid"], "MID");
            let result = resolve_id(&host, "test.input.metadata", &[json!("MID")]).await.unwrap();
            assert_eq!(result["track"]["id"], 42);
        });
    }

    #[test]
    fn input_links_require_resolution_and_allow_music_metadata_when_link_handler_is_collection_only()
     {
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            for links in ["({url})=>({id:url,type:'music'})", "()=>{throw Error('collection links only')}"] {
                for (metadata, success) in [("({entity})=>({...entity,title:'Echo'})", false), ("()=>({id:42,title:'Resolved'})", true)] {
                    let host = PluginHost::new("test.input.fallback").await.unwrap();
                    host.load_v2_script(&format!("// @baka-provider 2\nmodule.exports={{manifest:{{apiVersion:2,kind:'provider',id:'test.input.fallback',sourceId:'input.v1',name:'Input',author:'Tests',version:'1.0.0',capabilities:['links.resolve','entities.get']}},handlers:{{links:{{resolve:{links}}},entities:{{get:{metadata}}}}}}};")).await.unwrap();
                    let result = resolve_id(&host, "test.input.fallback", &[json!("https://example.test/song")]).await;
                    assert_eq!(result.is_ok(), success);
                    if success { assert_eq!(result.unwrap()["track"]["id"], 42); }
                }
            }
        });
    }
    #[test]
    fn sync_accepts_empty_but_rejects_partial_or_invalid_snapshots() {
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            let host = PluginHost::new("test.fixture").await.unwrap();
            host.load_v2_script(
                r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:['links.resolve','collections.members']},handlers:{links:{resolve:async({url})=>({id:url,kind:'sheet'})},collections:{members:async({entity})=>{
                if(entity.id==='empty')return {items:[],nextCursor:null,total:0};
                if(entity.id==='partial')return {items:[{id:1}],nextCursor:'next',total:2};
                if(entity.id==='total')return {items:[{id:1}],nextCursor:null,total:1};
                return {items:[{title:'missing id'}],nextCursor:null};
            }}}}"#,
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
            assert_eq!(total["worksNum"], 1);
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
    #[tokio::test]
    async fn import_validates_unique_snapshot_total_independently_of_source_count() {
        let host = PluginHost::new("test.import-overlap").await.unwrap();
        host.load_v2_script(
            r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.import-overlap',sourceId:'fixture.v1',name:'Overlap',author:'Tests',version:'1.0.0',capabilities:['links.resolve','collections.members']},handlers:{
    links:{resolve:({url})=>({id:url,type:'sheet',context:{opaque:'original'}})},
    collections:{members:({entity,cursor,limit})=>{
        if(entity.context.opaque!=='original'||entity.title!==undefined||limit!==100)throw Error('original reference changed');
        if(cursor!==null&&cursor!=='second')throw Error('unexpected cursor');
        return {entity:{title:'Source playlist',worksNum:3,context:{opaque:'replacement'}},
            items:cursor===null?[{id:1}]:[{id:1},{id:2}],
            nextCursor:cursor===null?'second':null,total:entity.id==='honest'?2:3};
    }}
}};"#,
        )
        .await
        .unwrap();

        let sheet = import(&host, "test.import-overlap", &[json!("honest")])
            .await
            .unwrap();
        assert_eq!(sheet["worksNum"], 3);
        assert_eq!(sheet["importedCount"], 2);
        assert_eq!(sheet["context"]["opaque"], "original");
        assert_eq!(sheet["musicList"][0]["id"], 1);
        assert_eq!(sheet["musicList"][1]["id"], 2);
        assert_eq!(sheet["musicList"].as_array().unwrap().len(), 2);
        assert_eq!(
            import(&host, "test.import-overlap", &[json!("dishonest")])
                .await
                .unwrap_err(),
            "Incomplete V2 collection snapshot"
        );
    }

    #[tokio::test]
    async fn page_entity_enriches_display_but_preserves_initial_cursor_reference_and_revisions() {
        let host = PluginHost::new("test.import-metadata").await.unwrap();
        host.load_v2_script(r#"// @baka-provider 2
let requests=0;module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.import-metadata',sourceId:'fixture.v1',name:'Metadata',author:'Tests',version:'1.0.0',capabilities:['links.resolve','collections.members']},handlers:{links:{resolve:({url})=>({id:url,type:'sheet',providerId:'test.import-metadata',context:{opaque:'original'}})},collections:{members:({entity,cursor})=>{
    requests++;if(entity.title!==undefined||entity.id!=='42'||entity.type!=='sheet'||entity.providerId!=='test.import-metadata'||entity.context.opaque!=='original')throw Error('cursor reference changed');
    return {entity:{id:'wrong',type:'artist',providerId:'wrong',context:{opaque:'wrong'},title:'Real title',coverImg:'https://cover.test/image',worksNum:2,revision:'same'},items:[{id:requests}],nextCursor:cursor===null?'second':null,total:2};
}}}};"#).await.unwrap();
        let sheet = import(&host, "test.import-metadata", &[json!("42")])
            .await
            .unwrap();
        assert_eq!(sheet["id"], "42");
        assert_eq!(sheet["type"], "sheet");
        assert_eq!(sheet["ownerId"], "test.import-metadata");
        assert_eq!(sheet["context"]["opaque"], "original");
        assert_eq!(sheet["title"], "Real title");
        assert_eq!(sheet["artwork"], "https://cover.test/image");
        assert_eq!(sheet["worksNum"], 2);
        assert_eq!(sheet["importedCount"], 2);
        let changed = PluginHost::new("test.import-metadata").await.unwrap();
        changed.load_v2_script(r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.import-metadata',sourceId:'fixture.v1',name:'Metadata',author:'Tests',version:'1.0.0',capabilities:['links.resolve','collections.members']},handlers:{links:{resolve:()=>({id:'42',type:'sheet',revision:'original'})},collections:{members:()=>({entity:{revision:'changed'},items:[],nextCursor:null})}}};"#).await.unwrap();
        assert!(
            import(&changed, "test.import-metadata", &[json!("42")])
                .await
                .unwrap_err()
                .contains("revision changed")
        );
    }
}
