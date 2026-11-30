//! Desktop music-quality metadata normalization, kept outside Flutter UI.
use baka_plugin_host::PluginHost;
use serde_json::{Value, json};
pub(crate) const ORDER: [&str; 14] = [
    "master",
    "atmos_pro",
    "atmos_plus",
    "atmos",
    "dolby",
    "dts",
    "vinyl",
    "hires",
    "flac24bit",
    "flac",
    "320k",
    "192k",
    "128k",
    "96k",
];

/// Missing metadata is unknown, but an explicit song/catalog declaration can
/// rule out a candidate before a provider turns it into an untyped error.
pub(super) fn ensure_available(
    track: &Value,
    quality: &str,
    supported: &Value,
) -> Result<(), String> {
    let qualities = track["qualities"]
        .as_object()
        .or_else(|| track["qualitys"].as_object());
    let missing_from_song = qualities
        .is_some_and(|values| !values.is_empty() && values.get(quality).is_none_or(Value::is_null));
    let missing_from_source = supported
        .as_array()
        .is_some_and(|values| !values.is_empty() && !values.iter().any(|value| value == quality));
    if missing_from_song || missing_from_source {
        return Err("plugin_failure:quality_unavailable".into());
    }
    Ok(())
}
fn size_text(value: Option<&Value>) -> String {
    let Some(value) = value else {
        return String::new();
    };
    let number = value
        .as_f64()
        .or_else(|| value.as_str()?.trim().parse().ok());
    if let Some(bytes) = number {
        if !bytes.is_finite() || bytes <= 0. {
            return String::new();
        }
        let units = ["B", "KB", "MB", "GB", "TB"];
        let mut n = bytes;
        let mut unit = 0;
        while n >= 1024. && unit < units.len() - 1 {
            n /= 1024.;
            unit += 1;
        }
        return if unit == 0 {
            format!("{n:.0} B")
        } else {
            format!("{n:.2} {}", units[unit])
        };
    }
    value.as_str().unwrap_or("").trim().to_owned()
}
fn normalize(track: &mut Value) {
    if !track["qualities"].is_object() && track["qualitys"].is_object() {
        track["qualities"] = track["qualitys"].clone();
    }
    for field in ["qualities", "source"] {
        if let Some(map) = track[field].as_object_mut() {
            for entry in map.values_mut() {
                if let Some(fields) = entry.as_object_mut()
                    && fields.get("size").is_none_or(Value::is_null)
                    && let Some(size) = ["filesize", "fileSize", "size_bytes"]
                        .iter()
                        .find_map(|key| fields.get(*key).filter(|v| !v.is_null()).cloned())
                {
                    fields.insert("size".into(), size);
                }
            }
        }
    }
}
#[cfg(test)]
fn choices(track: &Value, allowed: &[Value]) -> Value {
    choices_with_policy(track, allowed, false)
}
fn choices_with_policy(track: &Value, allowed: &[Value], require_declared: bool) -> Value {
    let mut keys: Vec<String> = Vec::new();
    for field in ["qualities", "source"] {
        if let Some(map) = track[field].as_object() {
            for (key, value) in map {
                if !value.is_null()
                    && (field == "qualities"
                        || value.get("size").is_some()
                        || value.get("url").is_some())
                    && !keys.contains(key)
                {
                    keys.push(key.clone());
                }
            }
        }
    }
    let allowed: Vec<&str> = allowed.iter().filter_map(Value::as_str).collect();
    if keys.is_empty() && !require_declared {
        keys = allowed.iter().map(|s| s.to_string()).collect();
    } else if !allowed.is_empty() {
        keys.retain(|key| allowed.contains(&key.as_str()));
    }
    keys.sort_by_key(|key| ORDER.iter().position(|q| *q == key).unwrap_or(ORDER.len()));
    json!(
        keys.iter()
            .map(|key| {
                let size = track["qualities"][key]
                    .get("size")
                    .filter(|v| !v.is_null())
                    .or_else(|| track["source"][key].get("size"));
                json!({"value":key,"sizeText":size_text(size)})
            })
            .collect::<Vec<_>>()
    )
}
/// Merge partial provider metadata without erasing source identity or per-quality tokens.
pub(super) fn merge_metadata(track: &mut Value, mut info: Value) {
    normalize(track);
    normalize(&mut info);
    if !info.is_object() {
        return;
    }
    for (key, value) in info.as_object().unwrap().clone() {
        if matches!(
            key.as_str(),
            "id" | "platform" | "providerId" | "kind" | "sourceId"
        ) || value.is_null()
        {
            continue;
        }
        if (key == "qualities" || key == "source") && value.is_object() && track[&key].is_object() {
            for (q, fields) in value.as_object().unwrap() {
                if fields.is_object() && track[&key][q].is_object() {
                    for (field, v) in fields.as_object().unwrap() {
                        if !v.is_null() {
                            track[&key][q][field] = v.clone();
                        }
                    }
                } else if !fields.is_null() {
                    track[&key][q] = fields.clone();
                }
            }
        } else {
            track[&key] = value;
        }
    }
    normalize(track);
}

/// Shared metadata makes bound and direct quality menus observe the same delta.
pub(super) async fn resolve_shared(
    slot: &std::sync::Arc<super::RegisteredPlugin>,
    rt: std::sync::Arc<tokio::runtime::Runtime>,
    args: &[Value],
    guard: &baka_plugin_host::workspace_transport::WorkspaceRequestGuard,
) -> Result<Value, String> {
    let mut track = baka_core::entity_snapshot::canonicalize(args.first().ok_or("missing track")?)?;
    let policy = super::read_cache::Policy::options(args.get(3))?;
    let account = slot
        .account_revision
        .load(std::sync::atomic::Ordering::Acquire);
    let can_enrich = slot.metadata["capabilities"]
        .as_array()
        .is_some_and(|caps| caps.iter().any(|cap| cap == "entities.get"));
    if can_enrich {
        match tokio::time::timeout(
            std::time::Duration::from_secs(10),
            super::metadata_request::get_policy(slot, rt, &track, policy, guard),
        )
        .await
        {
            Ok(Ok(info)) => merge_metadata(&mut track, info),
            Ok(Err(error))
                if policy == super::read_cache::Policy::Refresh
                    || error == "remote_read_superseded"
                    || error == "plugin_account_changed" =>
            {
                return Err(error);
            }
            Err(_) if policy == super::read_cache::Policy::Refresh => {
                return Err("Quality metadata timed out".into());
            }
            _ => {}
        }
    }
    guard.publish(|| Ok(()))?;
    slot.publish_account(account, || Ok(()))?;
    normalize(&mut track);
    let allowed = args
        .get(1)
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or(&[]);
    Ok(
        json!({"choices":choices_with_policy(&track,allowed,args.get(2)==Some(&json!(true))),"track":track}),
    )
}

pub async fn resolve(host: &PluginHost, args: &[Value]) -> Result<Value, String> {
    let mut track = baka_core::entity_snapshot::canonicalize(args.first().ok_or("missing track")?)?;
    normalize(&mut track);
    // An LX override only narrows the song's declared formats. Its capability
    // list is not evidence that every format exists for this particular song,
    // and the ordinary provider's optional metadata call must not delay the UI.
    if args.get(2) == Some(&json!(true)) {
        let allowed = args
            .get(1)
            .and_then(Value::as_array)
            .map(Vec::as_slice)
            .unwrap_or(&[]);
        return Ok(json!({"choices": choices_with_policy(&track, allowed, true), "track": track}));
    }
    if let Ok(Ok(Value::Object(info))) = tokio::time::timeout(
        std::time::Duration::from_secs(10),
        host.call_entry("entities.get", &[json!({"entity":track})]),
    )
    .await
    {
        merge_metadata(&mut track, Value::Object(info));
    }
    normalize(&mut track);
    let allowed = args
        .get(1)
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or(&[]);
    Ok(
        json!({"choices": choices_with_policy(&track, allowed, args.get(2) == Some(&json!(true))), "track":track}),
    )
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn only_explicit_quality_metadata_rules_out_a_candidate() {
        let song = json!({"qualities":{"flac":{},"128k":{"size":1024},"hires":null}});
        let supported = json!(["master", "hires", "flac", "128k"]);
        for quality in ["hires", "320k"] {
            assert_eq!(
                ensure_available(&song, quality, &supported).unwrap_err(),
                "plugin_failure:quality_unavailable"
            );
        }
        assert!(ensure_available(&song, "flac", &supported).is_ok());
        assert!(ensure_available(&json!({}), "custom", &Value::Null).is_ok());
        assert!(ensure_available(&json!({"qualities":{}}), "hires", &json!([])).is_ok());
        assert!(ensure_available(&json!({"qualitys":{"flac":{}}}), "hires", &Value::Null).is_err());
        assert!(ensure_available(&json!({}), "hires", &json!(["128k"])).is_err());
        assert!(ensure_available(&song, "flac", &json!(["128k"])).is_err());
    }
    #[tokio::test]
    async fn enriches_alias_sizes_without_losing_identity_or_hash() {
        let host = PluginHost::new("test.fixture").await.unwrap();
        host.load_v2_script("// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"entities.get\"]},handlers:{entities:{get:async()=>({id:'wrong',platform:'wrong',qualitys:{flac:{fileSize:'20971520'},master:{size_bytes:41943040}}})}}}").await.unwrap();
        let result = resolve(
            &host,
            &[
                json!({"providerId":"keep","kind":"music","id":42,"qualities":{"flac":{"hash":"keep"}}}),
                json!(["flac", "master"]),
            ],
        )
        .await
        .unwrap();
        assert_eq!(result["track"]["id"], 42);
        assert_eq!(result["track"]["providerId"], "keep");
        assert!(result["track"].get("platform").is_none());
        assert_eq!(result["track"]["qualities"]["flac"]["hash"], "keep");
        assert!(
            resolve(&host, &[json!({"platform":"keep","id":42})])
                .await
                .is_err()
        );
        assert_eq!(
            result["choices"],
            json!([{"value":"master","sizeText":"40.00 MB"},{"value":"flac","sizeText":"20.00 MB"}])
        );
        let host = PluginHost::new("test.fixture").await.unwrap();
        host.load_v2_script("// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"entities.get\"]},handlers:{entities:{get:async()=>{throw Error('offline')}}}}")
            .await
            .unwrap();
        let result = resolve(
            &host,
            &[
                json!({"providerId":"test.fixture","kind":"music","id":1,"qualities":{"flac":{"size":1048576}}}),
                json!(["flac"]),
            ],
        )
        .await
        .unwrap();
        assert_eq!(result["choices"][0]["sizeText"], "1.00 MB");
    }
    #[tokio::test]
    async fn lx_menu_intersects_capabilities_with_track_metadata() {
        let host = PluginHost::new("test.fixture").await.unwrap();
        host.load_v2_script("// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"entities.get\"]},handlers:{entities:{get:()=>new Promise(()=>{})}}}")
            .await
            .unwrap();
        let result = tokio::time::timeout(
            std::time::Duration::from_millis(500),
            resolve(
                &host,
                &[
                    json!({"providerId":"test.fixture","kind":"music","id":1,"qualities":{"128k":{"size":1024}}}),
                    json!(["master", "128k"]),
                    json!(true),
                ],
            ),
        )
        .await
        .unwrap()
        .unwrap();
        assert_eq!(
            result["choices"],
            json!([{"value":"128k","sizeText":"1.00 KB"}])
        );
        let empty = resolve(
            &host,
            &[
                json!({"providerId":"test.fixture","kind":"music","id":1}),
                json!(["master"]),
                json!(true),
            ],
        )
        .await
        .unwrap();
        assert_eq!(empty["choices"], json!([]));
    }
    #[test]
    fn metadata_size_and_order() {
        assert_eq!(
            choices(
                &json!({"qualities":{"atmos":{},"atmos_pro":{},"atmos_plus":{}}}),
                &[]
            ),
            json!([{"value":"atmos_pro","sizeText":""},{"value":"atmos_plus","sizeText":""},{"value":"atmos","sizeText":""}])
        );
        assert_eq!(
            choices(&json!({"qualities":{"vinyl":{},"dts":{},"dolby":{}}}), &[]),
            json!([{"value":"dolby","sizeText":""},{"value":"dts","sizeText":""},{"value":"vinyl","sizeText":""}])
        );
        let track = json!({"qualities":{"96k":{"size":1048576},"flac":{"size":"10485760"},"320k":{}},"source":{"320k":{"size":"4.5 MB"}},"size":9999});
        assert_eq!(
            choices(&track, &[]),
            json!([{"value":"flac","sizeText":"10.00 MB"},{"value":"320k","sizeText":"4.5 MB"},{"value":"96k","sizeText":"1.00 MB"}])
        );
        assert_eq!(choices(&track, &[json!("128k")]), json!([]));
        assert_eq!(size_text(Some(&json!(-1))), "");
        assert_eq!(
            choices(&json!({}), &[json!("128k")]),
            json!([{"value":"128k","sizeText":""}])
        );
    }
}
