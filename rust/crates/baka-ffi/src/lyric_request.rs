use baka_plugin_host::PluginHost;
use futures_util::FutureExt;
use serde_json::Value;
use std::{
    collections::VecDeque,
    sync::{Arc, Mutex},
};

#[derive(Default)]
pub(super) struct Requests {
    pending: super::shared_request::Requests,
    completed: Mutex<VecDeque<(String, Value)>>,
}

impl Requests {
    fn cached(&self, key: &str) -> Option<Value> {
        self.completed
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .iter()
            .find(|(k, _)| k == key)
            .map(|(_, value)| value.clone())
    }
}

/// Parsed successful results are cached; in-flight work is owned only by its
/// consumers. Complete arguments and the original permit identify each result.
pub(super) async fn shared(
    slot: &Arc<super::RegisteredPlugin>,
    rt: Arc<tokio::runtime::Runtime>,
    args: &[Value],
    guard: &baka_plugin_host::workspace_transport::WorkspaceRequestGuard,
) -> Result<Value, String> {
    guard.publish(|| Ok(()))?;
    let key = serde_json::json!([guard.cache_scope(), args]).to_string();
    let cached = slot.lyric_requests.cached(&key);
    if let Some(value) = cached {
        return slot.publish(|| Ok(value));
    }
    let work = slot.lyric_requests.pending.join(key.clone(), || {
        // Another thread can complete between the first cache lookup and
        // acquiring the pending map. Do not start a second request in that gap.
        if let Some(value) = slot.lyric_requests.cached(&key) {
            return Ok(futures_util::future::ready(Ok(value)).boxed());
        }
        let request = guard.admit_followup()?;
        let slot = slot.clone();
        let args = args.to_vec();
        Ok(async move {
            let value = request
                .run(async {
                    let host = slot.get(rt).await?;
                    get_lyric(&host, &args).await
                })
                .await?;
            if has_lyrics(&value) {
                slot.publish(|| {
                    let mut cache = slot
                        .lyric_requests
                        .completed
                        .lock()
                        .unwrap_or_else(|p| p.into_inner());
                    if cache.len() >= 32 {
                        cache.pop_front();
                    }
                    cache.push_back((key, value.clone()));
                    Ok(())
                })?;
            }
            Ok(value)
        }
        .boxed())
    })?;
    let result = work.await;
    guard.publish(|| Ok(()))?;
    slot.publish(|| result)
}

#[cfg(test)]
#[path = "lyric_lifetime_tests.rs"]
mod lifetime_tests;

pub async fn get_lyric(host: &PluginHost, args: &[Value]) -> Result<Value, String> {
    let original = host
        .call_entry("lyrics.get", &[serde_json::json!({"entity":args[0]})])
        .await
        .map_err(|e| e.to_string());
    match &original {
        Err(error) => baka_logging::record(
            "WARN",
            "lyrics",
            "LyricRequest",
            "Lyric request failed",
            error,
        ),
        Ok(value) if !has_lyrics(value) => baka_logging::record(
            "INFO",
            "lyrics",
            "LyricRequest",
            "No lyrics; checking metadata fallback",
            "",
        ),
        _ => baka_logging::record("INFO", "lyrics", "LyricRequest", "Lyrics resolved", ""),
    }
    if original.as_ref().is_ok_and(has_lyrics) {
        return original;
    }
    let Some(track) = args.first().and_then(Value::as_object) else {
        return original;
    };
    let can_enrich = host
        .manifest()
        .await
        .ok()
        .and_then(|m| {
            m["capabilities"]
                .as_array()
                .map(|caps| caps.iter().any(|cap| cap == "entities.get"))
        })
        .unwrap_or(false);
    if !can_enrich {
        return original;
    }
    let Ok(Value::Object(info)) = host
        .call_entry("entities.get", &[serde_json::json!({"entity":args[0]})])
        .await
    else {
        return original;
    };
    let mut enriched = Value::Object(track.clone());
    // Imported IDs retain their scalar type; optional null fields must not
    // erase backup metadata such as provider tokens, hashes or songmid.
    super::quality_request::merge_metadata(&mut enriched, Value::Object(info));
    if enriched.as_object() == Some(track) {
        return original;
    }
    let mut enriched_args = args.to_vec();
    enriched_args[0] = enriched;
    host.call_entry(
        "lyrics.get",
        &[serde_json::json!({"entity":enriched_args[0]})],
    )
    .await
    .map_err(|e| e.to_string())
}

fn has_lyrics(value: &Value) -> bool {
    value.get("parseError").is_none_or(Value::is_null)
        && (value
            .get("rawLrc")
            .and_then(Value::as_str)
            .is_some_and(|s| !s.trim().is_empty())
            || value
                .get("parsedLines")
                .and_then(Value::as_array)
                .is_some_and(|a| !a.is_empty()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn imported_tracks_retry_with_provider_metadata_and_preserve_identity() {
        let rt = tokio::runtime::Runtime::new().unwrap();
        rt.block_on(async {
            let host = PluginHost::new("test.fixture").await.unwrap();
            host.load_v2_script(
                r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["entities.get", "lyrics.get"]},handlers:{entities:{get:async ({entity:t}) => ({id: 'wrong', platform:'wrong', songmid: 'MID', token: null,
                    qualities:{flac:{size:42,hash:null}},source:{flac:{size:84,url:null}}})},lyrics:{get:async ({entity:t}) => {
                    if (!t.songmid) throw Error('missing songmid');
                    if (t.id !== 42 || t.token !== 'keep') throw Error('lost identity');
                    if(t.platform!=='Test' || t.qualities.flac.hash!=='HASH'
                        || t.source.flac.url!=='https://example.test/original') throw Error('lost source fields');
                    return {rawLrc: '[00:01.00]imported lyrics'};
                }
            }}}"#,
            )
            .await
            .unwrap();
            let result = get_lyric(&host, &[json!({"id":42,"platform":"Test","token":"keep",
                "qualities":{"flac":{"hash":"HASH"}},
                "source":{"flac":{"url":"https://example.test/original"}}})])
                .await
                .unwrap();
            assert!(has_lyrics(&result));
            assert_eq!(result["rawLrc"], "[00:01.00]imported lyrics");
        });
    }

    #[test]
    fn empty_lyrics_retry_but_success_skips_enrichment() {
        let rt = tokio::runtime::Runtime::new().unwrap();
        rt.block_on(async {
            let host = PluginHost::new("test.fixture").await.unwrap();
            host.load_v2_script(
                r#"// @baka-provider 2
let calls = 0; module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:["entities.get", "lyrics.get", "auth.status"]},handlers:{entities:{get:async ({entity:t}) => {calls++; return {hash: 'HASH'}}},lyrics:{get:async ({entity:t}) => ({rawLrc: t.hash ? '[00:01.00]ok' : ''})},auth:{status:() => calls
            }}}"#,
            )
            .await
            .unwrap();
            assert!(has_lyrics(
                &get_lyric(&host, &[json!({"id":"0042"})]).await.unwrap()
            ));
            assert!(has_lyrics(
                &get_lyric(&host, &[json!({"id":"0042","hash":"HASH"})])
                    .await
                    .unwrap()
            ));
            assert_eq!(host.call_entry("auth.status", &[json!({})]).await.unwrap(), 1);
        });
    }

    #[test]
    fn unavailable_enrichment_preserves_original_result() {
        let rt = tokio::runtime::Runtime::new().unwrap();
        rt.block_on(async {
            let host = PluginHost::new("test.fixture").await.unwrap();
            host.load_v2_script("// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"lyrics.get\"]},handlers:{lyrics:{get:async()=>({rawLrc:''})}}}").await.unwrap();
            assert!(!has_lyrics(&get_lyric(&host, &[json!({"id":1})]).await.unwrap()));
            let host = PluginHost::new("test.fixture").await.unwrap();
            host.load_v2_script("// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"lyrics.get\", \"entities.get\"]},handlers:{lyrics:{get:async()=>{throw Error('lyric failed')}},entities:{get:async()=>{throw Error('info failed')}}}}").await.unwrap();
            assert!(get_lyric(&host, &[json!({"id":1})]).await.unwrap_err().contains("lyric failed"));
        });
    }
}
