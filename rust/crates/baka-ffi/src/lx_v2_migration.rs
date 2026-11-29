//! Source-to-source LX import: generated artifacts use only the V2 host contract.
use super::plugin_lifecycle::Lease;
use baka_plugin_host::limits::PLUGIN_SOURCE_BYTES;
use baka_plugin_host::{PluginHost, plugin_network::PluginNetwork};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::sync::Arc;
use std::time::Duration;

const ADAPTER: &str = include_str!("lx_v2_adapter.js");

#[cfg(test)]
#[path = "lx_contract_tests.rs"]
mod contract_tests;

fn header(source: &str, key: &str) -> Option<String> {
    let body = source.trim_start_matches('\u{feff}').trim_start();
    let header = body.strip_prefix("/*")?.split_once("*/")?.0;
    header.lines().find_map(|line| {
        let line = line.trim().trim_start_matches('*').trim();
        let (name, value) = line.strip_prefix('@')?.split_once(char::is_whitespace)?;
        (name.eq_ignore_ascii_case(key) && !value.trim().is_empty())
            .then(|| value.trim().to_owned())
    })
}

fn marked_source(source: &str) -> Option<&str> {
    let normalized = source.trim_start_matches('\u{feff}').trim_start();
    normalized
        .starts_with("// @baka-provider")
        .then_some(normalized)
}

/// Prepare imports without weakening the runtime's V2-only admission contract.
/// Marked packages stay V2 even when malformed or explicitly imported as LX.
pub(super) async fn prepare_import(
    request: &Value,
    network: PluginNetwork,
    lease: &Lease,
) -> Result<Value, String> {
    let source = request["source"]
        .as_str()
        .ok_or("plugin_import_missing_source")?;
    if source.len() > PLUGIN_SOURCE_BYTES {
        return Err("Plugin exceeds 10 MB".into());
    }
    let kind = request["kind"].as_str().unwrap_or("auto");
    if !matches!(kind, "auto" | "v2" | "lx") {
        return Err("plugin_import_invalid_kind".into());
    }
    if let Some(source) = marked_source(source) {
        return Ok(json!({"source":source}));
    }
    if kind == "v2" {
        return Err("V2 plugins must begin with // @baka-provider 2".into());
    }
    if kind == "auto"
        && ![
            "lx.",
            "window.lx",
            "globalThis.lx",
            "EVENT_NAMES",
            "currentScriptInfo",
        ]
        .iter()
        .any(|hint| source.contains(hint))
        && header(source, "name").is_none()
    {
        return Err(
            "Cannot detect plugin format; select LX to import an obfuscated LX script".into(),
        );
    }
    let explicit_id = request["id"].as_str().filter(|id| !id.trim().is_empty());
    let script_name = header(source, "name");
    let effective_name = script_name.as_deref().or_else(|| {
        request["name"]
            .as_str()
            .filter(|value| !value.trim().is_empty())
    });
    let default_identity = script_name
        .as_ref()
        .map(|name| format!("lx:name:{name}"))
        .or_else(|| {
            request["locator"]
                .as_str()
                .filter(|value| !value.trim().is_empty())
                .map(|value| format!("lx:locator:{value}"))
        })
        .or_else(|| {
            request["name"]
                .as_str()
                .filter(|value| !value.trim().is_empty())
                .map(|value| format!("lx:name:{value}"))
        });
    let installed = if explicit_id.is_none() {
        request["installedLx"].as_array().and_then(|installed| {
            installed.iter().find(|candidate| {
                (effective_name.is_some_and(|name| candidate["name"].as_str() == Some(name))
                    || default_identity
                        .as_deref()
                        .is_some_and(|identity| candidate["id"].as_str() == Some(identity)))
                    && candidate["id"]
                        .as_str()
                        .is_some_and(|id| !id.trim().is_empty())
            })
        })
    } else {
        None
    };
    let identity = explicit_id
        .or_else(|| installed.and_then(|candidate| candidate["id"].as_str()))
        .map(str::to_owned)
        .or(default_identity)
        .ok_or("LX import requires a name or source location")?;
    let mut conversion_request = request.clone();
    conversion_request["id"] = json!(identity);
    if let Some(installed) = installed {
        for key in ["enabled", "variables"] {
            if let Some(value) = installed.get(key) {
                conversion_request[key] = value.clone();
            }
        }
    }
    let converted = convert(&conversion_request, network, lease).await?;
    Ok(json!({"source":converted["source"],"id":converted["id"],
        "originalId":converted["conversion"]["originalId"],"manifest":converted["manifest"]}))
}

fn generated(
    request: &Value,
    sources: Vec<String>,
    qualities: Vec<String>,
) -> Result<(String, Value), String> {
    if request
        .get("enabled")
        .is_some_and(|enabled| !enabled.is_boolean())
    {
        return Err("lx_conversion_invalid_enabled".into());
    }
    let original = request["source"]
        .as_str()
        .ok_or("lx_conversion_missing_source")?;
    if original.len() > PLUGIN_SOURCE_BYTES {
        return Err("LX source exceeds 10 MB".into());
    }
    if marked_source(original).is_some() {
        return Err("lx_conversion_already_v2".into());
    }
    let identity = request["id"]
        .as_str()
        .filter(|v| !v.trim().is_empty())
        .ok_or("lx_conversion_missing_identity")?;
    let digest = Sha256::digest(identity.as_bytes());
    let id = if identity
        .strip_prefix("org.baka.lx.s")
        .is_some_and(|suffix| suffix.len() == 64 && suffix.bytes().all(|b| b.is_ascii_hexdigit()))
    {
        identity.to_owned()
    } else {
        format!(
            "org.baka.lx.s{}",
            digest
                .iter()
                .map(|b| format!("{b:02x}"))
                .collect::<String>()
        )
    };
    let name = header(original, "name")
        .or_else(|| request["name"].as_str().map(str::to_owned))
        .unwrap_or_else(|| "LX resolver".into());
    let author =
        header(original, "author").unwrap_or_else(|| "Original author not specified".into());
    let info = json!({"name":name,"author":author,"version":header(original,"version").unwrap_or_default(),
        "description":header(original,"description").unwrap_or_default(),"homepage":header(original,"homepage").unwrap_or_default()});
    let mut manifest = json!({"apiVersion":2,"kind":"resolver","id":id,"name":name,"author":author,
        "version":header(original,"version").unwrap_or_else(||"1.0.0".into()),"sources":sources,"capabilities":["media.resolve"],
        "description":info["description"],"homepage":info["homepage"],"supportedQualities":qualities,
        "conversion":{"format":"lx-to-v2","version":1,"initializationVerified":request["enabled"] != false,"originalId":identity,"originalVersion":info["version"],
            "limitations":["legacy local lyric/pic actions have no V2 resolver binding",
                "update alerts and configuration views have no V2 UI callback", "background intervals follow V2 call lifecycle; persistent background parity is not guaranteed"]}});
    if baka_core::plugin_contract::PackageManifest::from_value(manifest.clone()).is_err() {
        // LX headers permit display versions; retain them in provenance while
        // valid semantic versions continue to participate in V2 update checks.
        manifest["version"] = json!("1.0.0");
    }
    baka_core::plugin_contract::PackageManifest::from_value(manifest.clone())
        .map_err(|e| e.to_string())?;
    let source = format!(
        "// @baka-provider 2\n{ADAPTER}\nmodule.exports={{manifest:{manifest},handlers:{{media:{{resolve:createLegacyLxAdapter({},{info})}}}}}};\n",
        serde_json::to_string(original).map_err(|e| e.to_string())?
    );
    if source.len() > PLUGIN_SOURCE_BYTES {
        return Err("Converted LX source exceeds 10 MB".into());
    }
    Ok((source, manifest))
}

/// Initialize the unchanged source through an actual disposable V2 host before
/// returning any replaceable artifact. Failures preserve the caller's old body.
pub(super) async fn convert(
    request: &Value,
    network: PluginNetwork,
    lease: &Lease,
) -> Result<Value, String> {
    let protocols = [
        "qq.v1", "wy.v1", "kg.v1", "kw.v1", "mg.v1", "git.v1", "local.v1",
    ]
    .map(str::to_owned)
    .to_vec();
    let (source, manifest) = generated(request, protocols, vec![])?;
    if request["enabled"] == false {
        let variables = request
            .get("variables")
            .cloned()
            .unwrap_or_else(|| json!({}));
        PluginHost::inspect_source(&source, variables)
            .await
            .map_err(|e| e.to_string())?;
        return Ok(
            json!({"source":source,"manifest":manifest,"id":manifest["id"],"initializedSources":{},"conversion":manifest["conversion"]}),
        );
    }
    let host = Arc::new(
        PluginHost::new_with_network(manifest["id"].as_str().unwrap(), network)
            .await
            .map_err(|e| e.to_string())?,
    );
    lease.observe(&host)?;
    let variables = request
        .get("variables")
        .cloned()
        .unwrap_or_else(|| json!({}));
    if !variables.is_object() {
        return Err("LX variables must be an object".into());
    }
    // Match the adapter's 65s initialization budget, including LX's maximum
    // 60s HTTP timeout and its callback/microtask completion.
    let result = tokio::time::timeout(Duration::from_secs(70), async {
        host.eval(&format!("globalThis.env={variables};for(const k of ['debug','log','info','warn','error'])console[k]=()=>{{}};"))
            .await
            .map_err(|e| e.to_string())?;
        host.load_v2_script(&source)
            .await
            .map_err(|e| e.to_string())?;
        host.call_entry_with_budget("media.resolve", &[json!({"__bakaLxInitialize":true})], Duration::from_secs(70))
            .await
            .map_err(|e| e.to_string())
    })
    .await
    .map_err(|_| "LX initialization timed out".to_owned())
    .and_then(|v| v);
    host.shutdown();
    let initialized = result?;
    let sources = initialized["sources"]
        .as_object()
        .ok_or("LX initialization returned no sources")?;
    let protocols = sources
        .keys()
        .map(|key| format!("{}.v1", if key == "tx" { "qq" } else { key }))
        .collect();
    let mut qualities = Vec::new();
    for source in sources.values() {
        for quality in source["qualities"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
        {
            if !qualities.iter().any(|value| value == quality) {
                qualities.push(quality.to_owned());
            }
        }
    }
    let (source, manifest) = generated(request, protocols, qualities)?;
    Ok(
        json!({"source":source,"manifest":manifest,"id":manifest["id"],"initializedSources":sources,"conversion":manifest["conversion"]}),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    async fn convert(request: &Value, network: PluginNetwork) -> Result<Value, String> {
        let owner = Arc::new(crate::plugin_lifecycle::Owner::default());
        super::convert(request, network, &owner.capture()?).await
    }
    async fn prepare(request: Value) -> Result<Value, String> {
        let owner = Arc::new(crate::plugin_lifecycle::Owner::default());
        prepare_import(&request, Default::default(), &owner.capture()?).await
    }
    const ORIGINAL: &str = r#"/**
 * @name Original LX fixture
 * @author Original contributor
 * @version 3.2.1
 */
(async()=>{
 const {EVENT_NAMES,on,send}=globalThis.lx;
 await on(EVENT_NAMES.request,({source,action,info})=>{
   if(action!=='musicUrl'||source!=='tx'||info.musicInfo.songmid!==42)throw Error('original request changed');
   return 'https://fixture.invalid/'+info.musicInfo.songmid+'?q='+info.type;
 });
 await send(EVENT_NAMES.inited,{sources:{tx:{type:'music',actions:['musicUrl'],qualitys:['128k','flac']}}});
})();"#;
    #[tokio::test]
    async fn prepare_keeps_marked_v2_out_of_lx_conversion_even_when_invalid() {
        for kind in ["auto", "v2", "lx"] {
            for source in [
                "// @baka-provider 2\nmodule.exports={};",
                "// @baka-provider 2\nconst = ; // lx.",
                "// @baka-provider 3\nconst = ; // lx.",
            ] {
                let result =
                    prepare(json!({"source":format!("\u{feff} \r\n{source}"),"kind":kind}))
                        .await
                        .unwrap();
                assert_eq!(result, json!({"source":source}));
                assert!(generated(&json!({"source":source,"id":"old"}), vec![], vec![]).is_err());
            }
        }
        assert!(
            prepare(json!({"source":ORIGINAL,"kind":"v2"}))
                .await
                .unwrap_err()
                .contains("V2")
        );
    }

    #[tokio::test]
    async fn prepare_requires_detection_or_explicit_lx_for_obfuscated_source() {
        let obfuscated = "globalThis['l'+'x']['on']('request',()=> 'https://fixture.invalid/ok');globalThis['l'+'x']['send']('inited',{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});";
        let mut request = json!({"source":obfuscated,"name":"hidden.js","kind":"auto"});
        assert!(
            prepare(request.clone())
                .await
                .unwrap_err()
                .starts_with("Cannot detect plugin format; select LX")
        );
        request["kind"] = json!("lx");
        let converted = prepare(request).await.unwrap();
        assert_eq!(converted["originalId"], "lx:name:hidden.js");
        assert!(
            converted["source"]
                .as_str()
                .unwrap()
                .starts_with("// @baka-provider 2\n")
        );
        assert!(
            prepare(json!({"source":"throw Error('unknown')","name":"unknown.js"}))
                .await
                .is_err()
        );
    }

    #[tokio::test]
    async fn prepare_named_lx_identity_survives_filename_and_locator_changes() {
        let first = prepare(json!({"source":format!("\u{feff}  {ORIGINAL}"),"name":"before.js","locator":"/before.js"})).await.unwrap();
        let renamed = prepare(json!({"source":ORIGINAL,"name":"after.js","locator":"https://fixture.invalid/after.js"})).await.unwrap();
        assert_eq!(first["id"], renamed["id"]);
        assert_eq!(first["originalId"], "lx:name:Original LX fixture");
        let existing = prepare(json!({"source":ORIGINAL,"id":"installed-before-upgrade"}))
            .await
            .unwrap();
        assert_eq!(existing["originalId"], "installed-before-upgrade");
        let update = prepare(json!({"source":ORIGINAL.replace("Original LX fixture", "Updated title"),"id":existing["id"]})).await.unwrap();
        assert_eq!(existing["id"], update["id"]);
    }

    #[tokio::test]
    async fn prepare_detects_historical_hints_and_header_and_uses_locator_fallback() {
        for hint in [
            "lx.",
            "window.lx",
            "globalThis.lx",
            "EVENT_NAMES",
            "currentScriptInfo",
            "/** @name Header fixture */",
        ] {
            let source = if hint.starts_with("/**") {
                hint.to_owned()
            } else {
                format!("// {hint}")
            };
            let result = prepare(json!({"source":format!("{source}\nthrow Error('disabled')"),"locator":"/fixture.js","enabled":false})).await.unwrap();
            if hint.starts_with("/**") {
                assert_eq!(result["originalId"], "lx:name:Header fixture");
            } else {
                assert_eq!(result["originalId"], "lx:locator:/fixture.js");
            }
        }
    }

    #[tokio::test]
    async fn prepare_matches_installed_name_before_executing_disabled_source() {
        let installed = json!([{"id":"legacy-installed-id","name":"Original LX fixture","enabled":false,"variables":{"retained":true}}]);
        let source = "/** @name Original LX fixture */\nthrow Error('must not initialize disabled installation');";
        let prepared = prepare(
            json!({"source":source,"name":"renamed.js","installedLx":installed,"enabled":true}),
        )
        .await
        .unwrap();
        assert_eq!(prepared["originalId"], "legacy-installed-id");
        assert_eq!(
            prepared["manifest"]["conversion"]["initializationVerified"],
            false
        );
        let explicit =
            prepare(json!({"source":ORIGINAL,"id":"explicit-wins","installedLx":installed}))
                .await
                .unwrap();
        assert_eq!(explicit["originalId"], "explicit-wins");
        assert_eq!(
            explicit["manifest"]["conversion"]["initializationVerified"],
            true
        );
    }

    #[tokio::test]
    async fn prepare_matches_headerless_locator_or_filename_and_retains_variables() {
        for (id, name) in [
            ("lx:locator:/fixture.js", "old.js"),
            ("old-id", "renamed.js"),
        ] {
            let mut installed =
                json!([{"id":id,"name":name,"enabled":false,"variables":{"retained":true}}]);
            let disabled = prepare(json!({
                "source":"// lx.\nthrow Error('must not initialize disabled installation')",
                "name":"renamed.js","locator":"/fixture.js","enabled":true,
                "variables":{"retained":false},"installedLx":installed
            }))
            .await
            .unwrap();
            assert_eq!(disabled["originalId"], id);
            assert_eq!(
                disabled["manifest"]["conversion"]["initializationVerified"],
                false
            );
            installed[0]["enabled"] = json!(true);
            let source = "if(env.retained!==true)throw Error('installed variables lost');lx.on('request',()=>null);lx.send('inited',{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});";
            let enabled = prepare(json!({
                "source":source,"name":"renamed.js","locator":"/fixture.js","enabled":false,
                "variables":{"retained":false},"installedLx":installed
            }))
            .await
            .unwrap();
            assert_eq!(enabled["id"], disabled["id"]);
            assert_eq!(
                enabled["manifest"]["conversion"]["initializationVerified"],
                true
            );
        }
    }

    #[test]
    fn lx_display_version_is_retained_without_weakening_runtime_semver() {
        for version in ["v3.2 beta", "2026-11-28", "3.2.1"] {
            let original = format!("\u{feff}  {}", ORIGINAL.replace("3.2.1", version));
            let (_, manifest) = generated(
                &json!({"source":original,"id":"version-fixture"}),
                vec!["qq.v1".into()],
                vec![],
            )
            .unwrap();
            assert_eq!(manifest["conversion"]["originalVersion"], version);
            assert_eq!(
                manifest["version"],
                if version == "3.2.1" { "3.2.1" } else { "1.0.0" }
            );
            baka_core::plugin_contract::PackageManifest::from_value(manifest).unwrap();
        }
    }

    #[tokio::test]
    async fn converts_unchanged_source_and_executes_in_actual_v2_host() {
        let request = json!({"source":ORIGINAL,"id":"old-installed-id"});
        let converted = convert(&request, Default::default()).await.unwrap();
        assert_eq!(converted["manifest"]["sources"], json!(["qq.v1"]));
        assert_eq!(
            converted["manifest"]["supportedQualities"],
            json!(["128k", "flac"])
        );
        assert_eq!(converted["manifest"]["author"], "Original contributor");
        assert_eq!(converted["conversion"]["originalVersion"], "3.2.1");
        assert_eq!(converted["manifest"]["version"], "3.2.1");
        let mut next = request.clone();
        next["id"] = converted["id"].clone();
        assert_eq!(
            convert(&next, Default::default()).await.unwrap()["id"],
            converted["id"]
        );
        let host = PluginHost::new(converted["id"].as_str().unwrap())
            .await
            .unwrap();
        host.load_v2_script(converted["source"].as_str().unwrap())
            .await
            .unwrap();
        assert!(
            host.eval_json("typeof globalThis.lx === 'undefined'")
                .await
                .unwrap()
                .as_bool()
                .unwrap()
        );
        let result=host.call_entry("media.resolve",&[json!({"quality":"flac","context":{"protocol":"lx","source":"tx","musicInfo":{"songmid":42}}})]).await.unwrap();
        assert_eq!(result["url"], "https://fixture.invalid/42?q=flac");
        host.shutdown();
        let mut update = request;
        update["source"] = json!(ORIGINAL.replace("3.2.1", "3.2.2"));
        assert_eq!(
            convert(&update, Default::default()).await.unwrap()["id"],
            converted["id"]
        );
    }
    #[tokio::test]
    async fn lazy_lx_initialization_retains_current_host_settings() {
        let original = "if(!env.token)throw Error('saved settings lost');lx.on('request',()=> 'https://fixture.invalid/'+env.token);lx.send('inited',{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});";
        let converted = convert(
            &json!({"source":original,"id":"settings-fixture","variables":{"token":"prepared"}}),
            Default::default(),
        )
        .await
        .unwrap();
        assert!(
            converted["source"]
                .as_str()
                .unwrap()
                .contains(&serde_json::to_string(original).unwrap())
        );
        let host = PluginHost::new(converted["id"].as_str().unwrap())
            .await
            .unwrap();
        host.eval("globalThis.env={token:'loaded'}").await.unwrap();
        host.load_v2_script(converted["source"].as_str().unwrap())
            .await
            .unwrap();
        // Production revokes the temporary ambient environment after loading.
        host.eval("delete globalThis.env").await.unwrap();
        let result = host
            .call_entry("media.resolve", &[json!({"quality":"128k","context":{"protocol":"lx","source":"tx","musicInfo":{"songmid":42}}})])
            .await
            .unwrap();
        assert_eq!(result["url"], "https://fixture.invalid/loaded");
        assert_eq!(
            host.eval_json("typeof globalThis.lx").await.unwrap(),
            "object"
        );
        host.shutdown();
    }

    #[tokio::test]
    async fn lexical_api_bindings_and_announcements_preserve_original_initialization() {
        let original = r#"/** @name Lexical LX
 * @version v8
 * @author Fixture author
 */
"use strict";
const {globalThis,window,self,global,lx,module,exports,require,Buffer,setTimeout,clearTimeout,setInterval,clearInterval,env}=this;
if(globalThis!==this||window!==this||self!==this||global!==this)throw Error('global identity changed');
if(lx.currentScriptInfo.rawScript!==env.original||lx.currentScriptInfo.version!=='v8')throw Error('original metadata lost');
if(module.exports!==exports||Function('return module.exports===exports')()!==true)throw Error('module lookup failed');
if(Function('return typeof process')()!=='undefined')throw Error('Node process exposed');
let denied=false;try{Function('return require')()('node:fs');}catch(error){denied=/cannot import npm modules/.test(error.message);}if(!denied)throw Error('npm require exposed');
clearTimeout(setTimeout(()=>{throw Error('cancelled timeout ran');},100));
clearInterval(setInterval(()=>{throw Error('cancelled interval ran');},100));
module.exports.fixture=Buffer.from('lexical').toString();
lx.send('updateAlert',{log:'Fixture announcement before initialization'});
lx.on('request',()=>new Promise(resolve=>setTimeout(()=>resolve('https://fixture.invalid/'+exports.fixture+'/'+env.token),1)));
setTimeout(()=>lx.send('inited',{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}}),1);
"#;
        let variables = json!({"original":original,"token":"saved"});
        let request = json!({"source":original,"id":"lexical-fixture","variables":variables});
        let converted = prepare(request.clone()).await.unwrap();
        assert_eq!(converted["manifest"]["name"], "Lexical LX");
        assert_eq!(converted["manifest"]["conversion"]["originalVersion"], "v8");
        assert_eq!(
            converted["manifest"]["conversion"]["initializationVerified"],
            true
        );
        assert!(
            converted["source"]
                .as_str()
                .unwrap()
                .contains(&serde_json::to_string(original).unwrap())
        );
        let host = PluginHost::new(converted["id"].as_str().unwrap())
            .await
            .unwrap();
        host.eval(&format!("globalThis.env={variables}"))
            .await
            .unwrap();
        host.load_v2_script(converted["source"].as_str().unwrap())
            .await
            .unwrap();
        host.eval("delete globalThis.env").await.unwrap();
        let result = host.call_entry("media.resolve", &[json!({"quality":"128k","context":{"protocol":"lx","source":"qq","musicInfo":{"songmid":42}}})]).await.unwrap();
        assert_eq!(result["url"], "https://fixture.invalid/lexical/saved");
        host.shutdown();
        let mut disabled = request;
        disabled["enabled"] = json!(false);
        disabled["variables"] = json!({});
        assert_eq!(
            prepare(disabled).await.unwrap()["manifest"]["conversion"]["initializationVerified"],
            false
        );
    }

    #[tokio::test]
    async fn obfuscated_global_lookups_run_unchanged_in_isolated_lx_contexts() {
        for lookup in [
            "Function('return this')().lx",
            "Function('return lx')()",
            "(0,eval)('lx')",
            "({}).constructor.constructor('return lx')()",
        ] {
            let original = format!(
                "const api={lookup};if(globalThis!==window||window!==self||self!==global||api!==lx)throw Error('global identity changed');if(Function('return env.token')()!=='saved')throw Error('global settings lost');setTimeout(()=>{{api.on('request',()=> 'https://fixture.invalid/unchanged');api.send('inited',{{sources:{{tx:{{actions:['musicUrl'],qualitys:['128k']}}}}}});}},1);"
            );
            let converted = convert(
                &json!({"source":original,"id":"dynamic-global-fixture","variables":{"token":"saved"}}),
                Default::default(),
            )
            .await
            .unwrap();
            assert!(
                converted["source"]
                    .as_str()
                    .unwrap()
                    .contains(&serde_json::to_string(&original).unwrap())
            );
        }
        let ordinary = PluginHost::new("org.example.ordinary").await.unwrap();
        ordinary.load_v2_script("// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'org.example.ordinary',sourceId:'fixture.v1',name:'Ordinary V2',author:'Fixture',version:'1.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}};").await.unwrap();
        assert_eq!(
            ordinary
                .eval_json(
                    "[typeof lx,typeof window,typeof self,typeof global,typeof Buffer,typeof env]"
                )
                .await
                .unwrap(),
            json!([
                "undefined",
                "undefined",
                "undefined",
                "undefined",
                "undefined",
                "undefined"
            ])
        );
        ordinary.shutdown();
    }

    #[tokio::test]
    #[ignore = "explicit local user-source probe; reads paths from BAKA_LX_MIGRATION_SAMPLES"]
    async fn local_lx_source_conversion_probe() {
        let files: Vec<String> = serde_json::from_str(
            &std::env::var("BAKA_LX_MIGRATION_SAMPLES").expect("sample paths required"),
        )
        .unwrap();
        for (index, path) in files.iter().enumerate() {
            let source = std::fs::read_to_string(path).unwrap();
            let request = json!({"source":source,"id":format!("local-probe-{index}")});
            match convert(&request, Default::default()).await {
                Ok(result) => eprintln!(
                    "local LX sample {index}: initialized {} sources",
                    result["initializedSources"].as_object().unwrap().len()
                ),
                Err(_) => panic!(
                    "local LX sample {index}: conversion failed (source/error details withheld)"
                ),
            }
        }
    }
    #[tokio::test]
    async fn mobile_environment_console_and_nested_encrypted_results_survive_playback() {
        let original = r#"
const {env,version,utils}=lx;
if(env!=='mobile'||version!=='2.0.0')throw Error('LX environment mismatch');
if(!Object.isFrozen(utils)||!Object.isFrozen(utils.crypto))throw Error('LX utils mutable');
const cycle={};cycle.self=cycle;
for(const name of ['log','info','debug','warn','error','trace','dir','dirxml','table','group','groupCollapsed','groupEnd','clear','profile','profileEnd','timeStamp'])console[name](cycle);
console.assert(false,cycle);console.count();console.countReset();console.time();console.timeLog();console.timeEnd();
(async()=>{
 let rejected=false;await lx.on('unsupported',()=>{}).catch(()=>{rejected=true;});
 if(!rejected)throw Error('on must reject');
 await lx.on('request',()=>({data:{url:'https://fixture.invalid/encrypted',type:'flac'},extra:{eKey:'0123456789abcdef0123456789abcdef'},format:'mflac'}));
 await lx.send('inited',{sources:{tx:{type:'music',actions:['musicUrl'],qualitys:['flac']}}});
})();
"#;
        let converted = convert(
            &json!({"source":original,"id":"mobile-contract"}),
            Default::default(),
        )
        .await
        .unwrap();
        let host = PluginHost::new(converted["id"].as_str().unwrap())
            .await
            .unwrap();
        host.load_v2_script(converted["source"].as_str().unwrap())
            .await
            .unwrap();
        for _ in 0..2 {
            let result = host.call_entry("media.resolve", &[json!({"quality":"flac","context":{"protocol":"lx","source":"tx","musicInfo":{}}})]).await.unwrap();
            assert_eq!(result["url"], "https://fixture.invalid/encrypted");
            assert_eq!(result["ekey"], "0123456789abcdef0123456789abcdef");
            assert_eq!(result["format"], "mflac");
            assert_eq!(result["extra"]["quality"], "flac");
        }
        host.shutdown();
    }

    #[tokio::test]
    async fn deferred_lx_startup_does_not_extend_or_consume_media_budget() {
        // Run the blocking production loader outside this async test runtime.
        tokio::task::spawn_blocking(|| {
            use crate::{PendingPlugin, load_pending, lazy_plugin::RegisteredPlugin};
            use std::{collections::HashMap, ffi::CString};
            let empty=CString::new("{}").unwrap();
            let engine=unsafe {crate::baka_engine_new(empty.as_ptr())};
            assert!(!engine.is_null());
            let native=unsafe {&*engine};
            for media_delay in [0,250] {
                let owner=Arc::new(crate::plugin_lifecycle::Owner::default());
                let make=|id:&str,source:String| PendingPlugin {
                    registry:owner.clone(),lease:None,network:Default::default(),
                    id:id.into(),source,src_url:"".into(),variables:"{}".into(),storage_root:None,snapshot:None,
                };
                let provider=make("cc.baka.qq","// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'cc.baka.qq',sourceId:'qq.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:['media.prepare']},handlers:{media:{prepare:()=>({protocol:'lx',source:'tx',musicInfo:{}})}}};".into());
                let original=format!("lx.on('request',()=>new Promise(r=>setTimeout(()=>r('https://fixture.invalid/media'),{media_delay})));setTimeout(()=>lx.send('inited',{{sources:{{tx:{{type:'music',actions:['musicUrl'],qualitys:['128k']}}}}}}),200);");
                let (source,manifest)=generated(&json!({"source":original,"id":"deferred-budget"}),vec!["qq.v1".into()],vec!["128k".into()]).unwrap();
                let resolver=make(manifest["id"].as_str().unwrap(),source);
                let loaded=load_pending(&native.rt,&resolver,false).unwrap();
                let deferred=RegisteredPlugin::deferred(resolver,loaded.metadata,owner.capture().unwrap());
                let mut hosts=HashMap::new();
                hosts.insert(provider.id.clone(),load_pending(&native.rt,&provider,false).unwrap().host);
                hosts.insert(manifest["id"].as_str().unwrap().into(),deferred.clone());
                let bindings: Vec<baka_core::plugin_contract::ResolverBinding>=serde_json::from_value(json!([{"providerId":"cc.baka.qq","resolverId":manifest["id"]}])).unwrap();
                assert_eq!(deferred.state()["state"],"pending");
                let result=native.rt.block_on(crate::plugin_media::resolve(native,&hosts,&bindings,"cc.baka.qq","media.resolve",&json!({"quality":"128k"}),Duration::from_millis(100)));
                if media_delay==0 {assert_eq!(result.unwrap().0["url"],"https://fixture.invalid/media");}
                else {assert!(result.err().unwrap().contains("media.resolve timed out"));}
            }
            unsafe {crate::baka_engine_free(engine)};
        }).await.unwrap();
    }

    #[tokio::test]
    async fn production_lx_loader_waits_for_startup_beyond_default_js_deadline() {
        use axum::{Router, routing::get};
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let app = Router::new().route(
            "/update",
            get(|| async {
                tokio::time::sleep(Duration::from_secs(90)).await;
                "{}"
            }),
        );
        let server = tokio::spawn(async move {
            axum::serve(listener, app).await.unwrap();
        });
        let original = format!(
            r#"
lx.on('request',()=> 'https://fixture.invalid/long-startup');
lx.request('http://{address}/update',{{timeout:60000}},async(error)=>{{
 if(!error)throw Error('expected update timeout');
 await lx.send('inited',{{sources:{{tx:{{type:'music',actions:['musicUrl'],qualitys:['128k']}}}}}});
}});
"#
        );
        // Exercise the production loader, rather than only calling the adapter
        // directly. The module is initially compiled without any startup I/O.
        let (source, manifest) = generated(
            &json!({"source":original,"id":"long-startup"}),
            vec!["qq.v1".into()],
            vec!["128k".into()],
        )
        .unwrap();
        let result=tokio::time::timeout(Duration::from_secs(70),tokio::task::spawn_blocking(move || {
            let rt=tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build().unwrap();
            let owner=Arc::new(crate::plugin_lifecycle::Owner::default());
            let host=crate::load_host(&rt,manifest["id"].as_str().unwrap(),&source,"","{}",Default::default(),&owner.capture().unwrap()).unwrap();
            let result=rt.block_on(host.call_entry("media.resolve",&[json!({"quality":"128k","context":{"protocol":"lx","source":"tx","musicInfo":{}}})])).unwrap();
            host.shutdown();
            result
        })).await.unwrap().unwrap();
        assert_eq!(result["url"], "https://fixture.invalid/long-startup");
        server.abort();
    }

    #[tokio::test]
    async fn stalled_update_check_reaches_inited_after_lx_default_http_timeout() {
        // A real stalled socket exercises native HTTP + JS callback scheduling.
        // 13s is LX's default and exceeds the old 10s inited deadline. Repeat in
        // a fresh playback host: successful disposable import alone is not proof.
        use axum::{Router, routing::get};
        use std::sync::atomic::{AtomicUsize, Ordering};
        let accepted = Arc::new(AtomicUsize::new(0));
        let seen = accepted.clone();
        let app = Router::new().route(
            "/update",
            get(move || {
                let seen = seen.clone();
                async move {
                    seen.fetch_add(1, Ordering::SeqCst);
                    tokio::time::sleep(Duration::from_secs(60)).await;
                    "{}"
                }
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            axum::serve(listener, app).await.unwrap();
        });
        let original = format!(
            r#"
lx.on('request',()=> 'https://fixture.invalid/after-timeout');
lx.request('http://{address}/update',{{}},async(error,response,body)=>{{
 if(!error||response!==null||body!==null)throw Error('expected bounded update failure');
 console.groupEnd();
 await lx.send('inited',{{sources:{{tx:{{type:'music',actions:['musicUrl'],qualitys:['128k']}}}}}});
}});
"#
        );
        let converted = tokio::time::timeout(
            Duration::from_secs(20),
            convert(
                &json!({"source":original,"id":"stalled-update"}),
                Default::default(),
            ),
        )
        .await
        .unwrap()
        .unwrap();
        let host = PluginHost::new(converted["id"].as_str().unwrap())
            .await
            .unwrap();
        host.load_v2_script(converted["source"].as_str().unwrap())
            .await
            .unwrap();
        let result=tokio::time::timeout(Duration::from_secs(20),host.call_entry("media.resolve",&[json!({"quality":"128k","context":{"protocol":"lx","source":"tx","musicInfo":{}}})])).await.unwrap().unwrap();
        assert_eq!(result["url"], "https://fixture.invalid/after-timeout");
        assert_eq!(accepted.load(Ordering::SeqCst), 2);
        host.shutdown();
        server.abort();
    }

    #[tokio::test]
    async fn callback_http_and_binary_crypto_use_actual_v2_sdk() {
        use std::io::{Read, Write};
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap();
        let (release, finished) = std::sync::mpsc::channel();
        let server = std::thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            stream
                .set_read_timeout(Some(Duration::from_secs(5)))
                .unwrap();
            let mut received = Vec::new();
            let mut buf = [0u8; 1024];
            loop {
                let n = stream.read(&mut buf).unwrap();
                if n == 0 {
                    break;
                }
                received.extend_from_slice(&buf[..n]);
                if received.windows(4).any(|v| v == b"\r\n\r\n") {
                    break;
                }
            }
            let body = r#"{"url":"https://fixture.invalid/native-callback"}"#;
            write!(stream,"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",body.len(),body).unwrap();
            stream.flush().unwrap();
            let _ = finished.recv_timeout(Duration::from_secs(5));
        });
        let original = format!(
            r#"
const {{buffer,crypto,zlib}}=lx.utils;
lx.on('request',async()=>{{
 if(buffer.bufToString(buffer.from('YWJj','base64'))!=='abc')throw Error('base64 mismatch');
 if(crypto.md5('abc')!=='900150983cd24fb0d6963f7d28e17f72')throw Error('hash mismatch');
 if(crypto.randomBytes(8).length!==8)throw Error('random mismatch');
 const encrypted=crypto.aesEncrypt(buffer.from('00000000000000000000000000000000','hex'),'aes-128-ecb',buffer.from('00000000000000000000000000000000','hex'),null);
 if(buffer.bufToString(encrypted,'hex').slice(0,32)!=='66e94bd4ef8a2c3b884cfa59ca342b2e')throw Error('AES mismatch');
 const plain=await zlib.inflate(buffer.from('789c4b4c4a0600024d0127','hex'));
 if(buffer.bufToString(plain)!=='abc')throw Error('inflate mismatch');
 if(buffer.bufToString(await zlib.inflate(await zlib.deflate(plain)))!=='abc')throw Error('deflate roundtrip mismatch');
 return await new Promise((resolve,reject)=>lx.request('http://fixture.invalid/fixture',{{}},(error,response,body)=>{{
   if(error)return reject(error);
   if(response.statusCode!==200||response.raw.toString().indexOf('native-callback')<0)return reject(Error('callback envelope mismatch'));
   resolve(body);
 }}));
}});
lx.send('inited',{{sources:{{tx:{{type:'music',actions:['musicUrl'],qualitys:['128k']}}}}}});
"#
        );
        let converted = convert(
            &json!({"source":original,"id":"http-fixture"}),
            Default::default(),
        )
        .await
        .unwrap();
        let network = PluginNetwork::default();
        network
            .configure(Some(&format!("http://{address}")), false)
            .unwrap();
        let host = PluginHost::new_with_network(converted["id"].as_str().unwrap(), network)
            .await
            .unwrap();
        host.load_v2_script(converted["source"].as_str().unwrap())
            .await
            .unwrap();
        let result=host.call_entry("media.resolve",&[json!({"quality":"128k","context":{"protocol":"lx","source":"tx","musicInfo":{"songmid":42}}})]).await.unwrap();
        assert_eq!(result["url"], "https://fixture.invalid/native-callback");
        host.shutdown();
        let _ = release.send(());
        server.join().unwrap();
    }
    #[tokio::test]
    async fn workspace_revocation_stops_delayed_initializer_before_reentry_http() {
        use crate::plugin_lifecycle::Owner;
        use baka_plugin_host::workspace_transport::WorkspaceTransport;
        fn command(owner: &Arc<Owner>, gate: &WorkspaceTransport, command: Value) {
            gate.command_observe(json!({"version":1,"command":command}), |guard| {
                owner.apply(guard, |_| {})
            })
            .unwrap();
        }
        fn transition(owner: &Arc<Owner>, gate: &WorkspaceTransport, transition: Value) {
            let revision = gate
                .command(json!({"version":1,"command":{"op":"snapshot"}}))
                .unwrap()["revision"]
                .clone();
            command(
                owner,
                gate,
                json!({"op":"commit","revision":revision,"transition":transition}),
            );
        }
        let owner = Arc::new(Owner::default());
        let gate = WorkspaceTransport::default();
        command(&owner, &gate, json!({"op":"restore","preferences":null}));
        transition(&owner, &gate, json!({"type":"unlock","confirmed":true}));
        transition(&owner, &gate, json!({"type":"switch","mode":"online"}));
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        listener.set_nonblocking(true).unwrap();
        let address = listener.local_addr().unwrap();
        let network = PluginNetwork::with_workspace(gate.clone());
        network
            .configure(Some(&format!("http://{address}")), false)
            .unwrap();
        let request = json!({"id":"delayed-init","source":r#"
Object.getPrototypeOf(globalThis).__lxMigrationStarted=true;
lx.on('request',()=>null);
setTimeout(()=>lx.request('http://fixture.invalid/must-not-run',{},()=>lx.send('inited',{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}})),1000);
"#});
        let lease = owner.capture().unwrap();
        let worker_lease = lease.clone();
        let worker =
            tokio::spawn(async move { super::convert(&request, network, &worker_lease).await });
        tokio::time::timeout(Duration::from_secs(3), async {
            loop {
                if let Some(host) = owner.observed_hosts().first().cloned() {
                    if host
                        .eval_json("globalThis.__lxMigrationStarted===true")
                        .await
                        .ok()
                        == Some(json!(true))
                    {
                        break;
                    }
                }
                tokio::task::yield_now().await;
            }
        })
        .await
        .unwrap();
        transition(&owner, &gate, json!({"type":"switch","mode":"local"}));
        transition(&owner, &gate, json!({"type":"switch","mode":"online"}));
        assert!(!lease.is_active());
        assert!(owner.capture().unwrap().is_active());
        assert!(
            tokio::time::timeout(Duration::from_secs(3), worker)
                .await
                .unwrap()
                .unwrap()
                .is_err()
        );
        tokio::time::sleep(Duration::from_millis(1100)).await;
        assert!(
            matches!(listener.accept(),Err(error) if error.kind()==std::io::ErrorKind::WouldBlock)
        );
    }
    #[tokio::test]
    async fn disabled_source_compiles_without_executing_and_stays_unverified() {
        let result=convert(&json!({"source":"throw Error('must not execute disabled source')","id":"disabled","enabled":false}),Default::default()).await.unwrap();
        assert_eq!(result["conversion"]["initializationVerified"], false);
        assert_eq!(result["initializedSources"], json!({}));
        assert!(
            convert(
                &json!({"source":"const = ;","id":"disabled","enabled":false}),
                Default::default()
            )
            .await
            .is_err()
        );
    }
    #[tokio::test]
    async fn rejects_invalid_or_throwing_original_before_publication() {
        for source in [
            "const = ;",
            "throw Error('initialization broken')",
            "lx.send('inited',{sources:[]});",
            "lx.on('request',()=>null);lx.send('inited',{sources:{}})",
        ] {
            assert!(
                convert(&json!({"source":source,"id":"old"}), Default::default())
                    .await
                    .is_err()
            );
        }
    }
}
