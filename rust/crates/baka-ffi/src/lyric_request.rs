use baka_plugin_host::PluginHost;
use futures_util::FutureExt;
use serde_json::Value;
use std::sync::Arc;
pub(super) type Requests = super::read_cache::Cache;

#[path = "lyric_store.rs"]
mod store;

fn saved_location(
    slot: &super::RegisteredPlugin,
    track: &Value,
) -> Option<(std::path::PathBuf, String)> {
    let source = slot.task_source();
    let root = std::path::PathBuf::from(source.storage_root?);
    if !root.is_absolute() {
        return None;
    }
    // A durable account namespace is rotated on authentication changes. Runtime
    // workspace epochs still guard publication, but do not erase saved lyrics.
    let namespace = super::read_cache::key(&serde_json::json!([source.id, source.variables]));
    let root = root.join("saved-lyrics").join(namespace);
    Some((root, super::read_cache::key(track)))
}

pub(super) fn clear_persisted(slot: &super::RegisteredPlugin) {
    if let Some((root, _)) = saved_location(slot, &Value::Null) {
        if store::clear(&root).is_none() {
            baka_logging::record(
                "WARN",
                "lyrics",
                "LyricStore",
                "Saved lyric invalidation failed",
                "",
            );
        }
    }
}

/// Complete entity inputs remain semantic; read controls never reach providers.
pub(super) async fn shared(
    slot: &Arc<super::RegisteredPlugin>,
    rt: Arc<tokio::runtime::Runtime>,
    args: &[Value],
    guard: &baka_plugin_host::workspace_transport::WorkspaceRequestGuard,
) -> Result<Value, String> {
    let track = args.first().ok_or("missing track")?.clone();
    let policy = super::read_cache::Policy::options(args.get(1))?;
    let saved = saved_location(slot, &track);
    guard.publish(|| Ok(()))?;
    slot.publish(|| Ok(()))?;
    let account = slot
        .account_revision
        .load(std::sync::atomic::Ordering::Acquire);
    let key = super::metadata_request::scope(
        slot,
        guard,
        account,
        "lyrics.get",
        std::slice::from_ref(&track),
    );
    // Admission takes the transport lock; do it before the cache mutex.
    let request = guard.admit_followup()?;
    let work = slot.lyric_requests.join(
        key.clone(),
        policy,
        super::read_cache::LYRIC_TTL,
        has_lyrics,
        || {
            let slot = slot.clone();
            let saved = saved.clone();
            Ok(async move {
                let fallback_guard = request.guard();
                let value = request
                    .run(async {
                        if policy == super::read_cache::Policy::PreferCache {
                            if let Some((root, key)) = &saved {
                                if let Some(value) = store::read(root, key) {
                                    return Ok(value);
                                }
                            }
                        }
                        let host = slot.get(rt.clone()).await?;
                        let original = host
                            .call_entry("lyrics.get", &[serde_json::json!({"entity":track})])
                            .await
                            .map_err(|e| e.to_string());
                        if original.as_ref().is_ok_and(has_lyrics) {
                            return original;
                        }
                        let Ok(info) = super::metadata_request::get_policy(
                            &slot,
                            rt,
                            &track,
                            policy,
                            &fallback_guard,
                        )
                        .await
                        else {
                            return original;
                        };
                        let mut enriched = track.clone();
                        super::quality_request::merge_metadata(&mut enriched, info);
                        if enriched == track {
                            return original;
                        }
                        host.call_entry("lyrics.get", &[serde_json::json!({"entity":enriched})])
                            .await
                            .map_err(|e| e.to_string())
                    })
                    .await?;
                slot.publish_account(account, || Ok(value))
            }
            .boxed())
        },
    )?;
    let result = work.await;
    let cache_key = key;
    guard.publish(|| Ok(()))?;
    slot.publish_account(account, || {
        if let (Ok(value), Some((root, key))) = (&result, saved) {
            slot.lyric_requests.publish_value(&cache_key, value, || {
                let _ = store::write(&root, &key, value);
            });
        }
        result
    })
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
    fn saved_lyrics_survive_host_recreation_refresh_and_failure() {
        let root = tempfile::tempdir().unwrap();
        let empty = std::ffi::CString::new("{}").unwrap();
        let ptr = unsafe { crate::baka_engine_new(empty.as_ptr()) };
        assert!(!ptr.is_null());
        let engine = unsafe { &*ptr };
        let source = crate::PendingPlugin {
            registry: engine.plugin_lifecycle.clone(), lease: None,
            network: engine.plugin_network.clone(), id: "test.saved".into(),
            source: r#"// @baka-provider 2
let calls=0,fail=false;module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.saved',sourceId:'saved.v1',name:'Saved',author:'Tests',version:'1.0.0',capabilities:['lyrics.get','auth.status']},handlers:{lyrics:{get:()=>{calls++;if(fail)throw Error('offline');return {rawLrc:'[00:01]body '+calls}}},auth:{status:({offline})=>{if(offline!==undefined)fail=offline;return calls}}}};"#.into(),
            src_url: String::new(), variables: "{}".into(),
            storage_root: Some(root.path().to_str().unwrap().into()), snapshot: None,
        };
        let first = crate::load_pending(&engine.rt, &source, false)
            .unwrap()
            .host;
        engine.rt.block_on(async {
            let guard = engine
                .plugin_network
                .workspace
                .admit(baka_core::workspace::NetworkCapability::Plugin)
                .unwrap()
                .guard();
            let args = [json!({"id":"selected", "kind":"music"})];
            let initial = shared(&first, engine.rt.clone(), &args, &guard)
                .await
                .unwrap();
            let reopened =
                tokio::task::block_in_place(|| crate::load_pending(&engine.rt, &source, false))
                    .unwrap()
                    .host;
            assert_eq!(
                shared(&reopened, engine.rt.clone(), &args, &guard)
                    .await
                    .unwrap(),
                initial
            );
            let host = reopened.get(engine.rt.clone()).await.unwrap();
            assert_eq!(
                host.call_entry("auth.status", &[json!({})]).await.unwrap(),
                0
            );
            let refresh = [args[0].clone(), json!({"cachePolicy":"refresh"})];
            shared(&reopened, engine.rt.clone(), &refresh, &guard)
                .await
                .unwrap();
            assert_eq!(
                host.call_entry("auth.status", &[json!({})]).await.unwrap(),
                1
            );
            let replacement = shared(&reopened, engine.rt.clone(), &refresh, &guard)
                .await
                .unwrap();
            assert_ne!(replacement, initial);
            host.call_entry("auth.status", &[json!({"offline":true})])
                .await
                .unwrap();
            assert!(
                shared(&reopened, engine.rt.clone(), &refresh, &guard)
                    .await
                    .is_err()
            );
            assert_eq!(
                shared(&reopened, engine.rt.clone(), &args, &guard)
                    .await
                    .unwrap(),
                replacement
            );
            let third =
                tokio::task::block_in_place(|| crate::load_pending(&engine.rt, &source, false))
                    .unwrap()
                    .host;
            assert_eq!(
                shared(&third, engine.rt.clone(), &args, &guard)
                    .await
                    .unwrap(),
                replacement
            );
            third.account_changed();
            let fourth =
                tokio::task::block_in_place(|| crate::load_pending(&engine.rt, &source, false))
                    .unwrap()
                    .host;
            assert_eq!(
                shared(&fourth, engine.rt.clone(), &args, &guard)
                    .await
                    .unwrap(),
                initial
            );
            assert_eq!(
                fourth
                    .get(engine.rt.clone())
                    .await
                    .unwrap()
                    .call_entry("auth.status", &[json!({})])
                    .await
                    .unwrap(),
                1
            );
        });
        unsafe {
            crate::baka_engine_free(ptr);
        }
    }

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
