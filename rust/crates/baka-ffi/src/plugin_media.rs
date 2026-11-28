//! Explicit resolver routing preserves the original provider entity and lease.
use super::*;
use serde_json::{Value, json};
use std::time::Duration;
pub(super) async fn resolve(
    engine: &BakaEngine,
    hosts: &HashMap<String, Arc<RegisteredPlugin>>,
    bindings: &[baka_core::plugin_contract::ResolverBinding],
    provider_id: &str,
    capability: &str,
    request: &Value,
    budget: Duration,
) -> Result<(Value, Arc<RegisteredPlugin>, Value), String> {
    // A deferred LX host must finish its observed inited handshake before it is
    // ready. Keep that one-time budget separate from ordinary media resolution.
    let target_id = bindings
        .iter()
        .find(|b| b.provider_id() == provider_id)
        .map(|b| b.resolver_id())
        .unwrap_or(provider_id);
    let total_budget = if hosts.get(target_id).is_some_and(|target| {
        target.metadata["manifest"]["conversion"]["format"] == "lx-to-v2"
            && target.state()["state"] == "pending"
    }) {
        budget + Duration::from_secs(70)
    } else {
        budget
    };
    tokio::time::timeout(
        total_budget,
        resolve_inner(
            engine,
            hosts,
            bindings,
            provider_id,
            capability,
            request,
            budget,
        ),
    )
    .await
    .map_err(|_| format!("{capability} timed out"))?
}
pub(super) async fn resolve_media(
    engine: &BakaEngine,
    hosts: &HashMap<String, Arc<RegisteredPlugin>>,
    bindings: &[baka_core::plugin_contract::ResolverBinding],
    provider_id: &str,
    request: &Value,
    budget: Duration,
    guard: &baka_plugin_host::workspace_transport::WorkspaceRequestGuard,
) -> Result<(Value, Arc<RegisteredPlugin>, Value), String> {
    for attempt in 0..2 {
        let resolved = resolve(
            engine,
            hosts,
            bindings,
            provider_id,
            "media.resolve",
            request,
            budget,
        )
        .await?;
        if !engine.plugin_network.probes_enabled() || baka_proxy::apple::is_source(&resolved.0) {
            return Ok(resolved);
        }
        match engine
            .plugin_network
            .probe_source_with_guard(&resolved.0, guard)
            .await
        {
            Ok(()) => return Ok(resolved),
            Err((_, true)) if attempt == 0 => continue,
            Err((error, _)) => return Err(error),
        }
    }
    unreachable!("media probe has two bounded attempts")
}

async fn resolve_inner(
    engine: &BakaEngine,
    hosts: &HashMap<String, Arc<RegisteredPlugin>>,
    bindings: &[baka_core::plugin_contract::ResolverBinding],
    provider_id: &str,
    capability: &str,
    request: &Value,
    budget: Duration,
) -> Result<(Value, Arc<RegisteredPlugin>, Value), String> {
    let provider = hosts.get(provider_id).ok_or("provider is unavailable")?;
    if provider.metadata["kind"] != "provider" {
        return Err("entity owner must be a provider".into());
    }
    if !request.is_object() {
        return Err("media requires a named request object".into());
    }
    if let Some(entity) = request.get("entity") {
        if !entity.is_object() {
            return Err("media requires an entity object".into());
        }
        baka_core::plugin_contract::EntityId::try_from(entity["id"].clone())
            .map_err(|e| e.to_string())?;
        if entity.get("providerId").is_some_and(|id| id != provider_id) {
            return Err("entity provider identity mismatch".into());
        }
    }
    let started = std::time::Instant::now();
    let mut named = request.clone();
    named["providerId"] = json!(provider_id);
    named["sourceId"] = provider.metadata["sourceId"].clone();
    let target = if let Some(binding) = bindings.iter().find(|b| b.provider_id() == provider_id) {
        let host = provider.get(engine.rt.clone()).await?;
        let context =
            tokio::time::timeout(budget, host.call_entry("media.prepare", &[named.clone()]))
                .await
                .map_err(|_| "media.prepare timed out")?
                .map_err(|e| e.to_string())?;
        provider.publish(|| Ok(()))?;
        named["context"] = context;
        hosts
            .get(binding.resolver_id())
            .cloned()
            .ok_or("bound resolver is unavailable")?
    } else {
        provider.clone()
    };
    let initialization_started = std::time::Instant::now();
    let host = target.get(engine.rt.clone()).await?;
    let initialization_elapsed =
        if target.metadata["manifest"]["conversion"]["format"] == "lx-to-v2" {
            initialization_started.elapsed()
        } else {
            Duration::ZERO
        };
    let result = tokio::time::timeout(
        budget.saturating_sub(started.elapsed().saturating_sub(initialization_elapsed)),
        host.call_entry(capability, &[named.clone()]),
    )
    .await
    .map_err(|_| format!("{capability} timed out"))?
    .map_err(|e| e.to_string())?;
    target.publish(|| Ok(()))?;
    provider.publish(|| Ok(()))?;
    Ok((result, target, named))
}

pub(super) async fn video(
    engine: &BakaEngine,
    hosts: &HashMap<String, Arc<RegisteredPlugin>>,
    bindings: &[baka_core::plugin_contract::ResolverBinding],
    provider_id: &str,
    request: &Value,
    download: bool,
) -> Result<Value, String> {
    let target_id = bindings
        .iter()
        .find(|b| b.provider_id() == provider_id)
        .map(|b| b.resolver_id())
        .unwrap_or(provider_id);
    let target = hosts.get(target_id).ok_or("video resolver unavailable")?;
    let declared = target.metadata["supportedVideoQualities"]
        .as_array()
        .map(Vec::as_slice)
        .unwrap_or(&[]);
    let quality = request["quality"]
        .as_str()
        .filter(|q| !q.is_empty())
        .or_else(|| request["entity"]["videoQuality"].as_str())
        .or_else(|| {
            declared
                .iter()
                .filter_map(Value::as_str)
                .max_by_key(|q| super::video_request::height(&json!({"key":q})))
        })
        .unwrap_or("1080p");
    let mut request = request.clone();
    request["quality"] = json!(quality);
    let quality = quality.to_owned();
    let (source, _, _) = resolve(
        engine,
        hosts,
        bindings,
        provider_id,
        "media.video",
        &request,
        Duration::from_secs(25),
    )
    .await?;
    let mut source = super::video_request::normalize(source, &quality, declared)?;
    if download
        && reqwest::Url::parse(source["url"].as_str().unwrap_or(""))
            .ok()
            .is_some_and(|u| u.path().to_ascii_lowercase().ends_with(".m4s"))
        && !source["audioSource"].is_object()
    {
        request["quality"] = json!("320k");
        let (audio, _, _) = resolve(
            engine,
            hosts,
            bindings,
            provider_id,
            "media.resolve",
            &request,
            Duration::from_secs(15),
        )
        .await?;
        source["audioSource"] = super::video_request::normalize(audio, "320k", &[])?;
    }
    Ok(source)
}
pub(super) async fn video_choices(
    engine: &BakaEngine,
    hosts: &HashMap<String, Arc<RegisteredPlugin>>,
    bindings: &[baka_core::plugin_contract::ResolverBinding],
    provider_id: &str,
    args: &[Value],
) -> Result<Value, String> {
    let entity = args
        .first()
        .filter(|v| v.is_object())
        .ok_or("missing video entity")?;
    let initial = args.get(1).ok_or("missing video source")?;
    let mut choices = initial["availableVideoQualities"]
        .as_array()
        .cloned()
        .unwrap_or_default();
    let target_id = bindings
        .iter()
        .find(|b| b.provider_id() == provider_id)
        .map(|b| b.resolver_id())
        .unwrap_or(provider_id);
    let target = hosts.get(target_id).ok_or("video resolver unavailable")?;
    let deadline = tokio::time::Instant::now() + Duration::from_secs(30);
    for quality in target.metadata["supportedVideoQualities"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .take(16)
    {
        if choices.iter().any(|v| v["key"] == quality) {
            continue;
        }
        let Some(remaining) = deadline.checked_duration_since(tokio::time::Instant::now()) else {
            break;
        };
        if let Ok(Ok(source)) = tokio::time::timeout(
            remaining.min(Duration::from_secs(8)),
            video(
                engine,
                hosts,
                bindings,
                provider_id,
                &json!({"entity":entity,"quality":quality}),
                false,
            ),
        )
        .await
        {
            for choice in source["availableVideoQualities"]
                .as_array()
                .into_iter()
                .flatten()
            {
                if !choices.iter().any(|v| v["key"] == choice["key"]) {
                    choices.push(choice.clone());
                }
            }
        }
    }
    choices.sort_by_key(|v| std::cmp::Reverse(super::video_request::height(v)));
    Ok(json!(choices))
}

#[cfg(test)]
mod tests {
    use super::*;
    fn package(id: &str, kind: &str, handlers: &str) -> Value {
        let mut manifest = json!({"apiVersion":2,"kind":kind,"id":id,"name":"Same display name","author":"Tests","version":"1.0.0","capabilities":if kind=="provider" {vec!["media.prepare","media.resolve","search"]} else {vec!["media.resolve","media.video","media.license"]},"supportedQualities":["128k"]});
        if kind == "provider" {
            manifest["sourceId"] = json!("qq.v1");
        } else {
            manifest["sources"] = json!(["qq.v1"]);
        }
        let source = "// @baka-provider 2\nmodule.exports={manifest:".to_owned()
            + &manifest.to_string()
            + ",handlers:"
            + handlers
            + "};";
        json!({"id":id,"enabled":true,"variables":{},"source":source})
    }
    fn plugins() -> Value {
        json!([
            package(
                "cc.baka.qq",
                "provider",
                "{media:{prepare:({entity,quality})=>({raw:entity.id,quality,secret:entity.secret}),resolve:()=>{throw Error('provider substitution forbidden')}},search:()=>{throw Error('search fallback forbidden')}}"
            ),
            package(
                "test.first",
                "resolver",
                "{media:{resolve:({entity,sourceId,providerId,context,quality})=>{if(entity.fail)throw Error('selected resolver failed');if(sourceId!=='qq.v1'||providerId!=='cc.baka.qq'||context.raw!==entity.id||context.secret!=='private'||context.quality!==quality)throw Error('context lost');return {url:'https://example.test/first.mp3',quality}},video:request=>({...request,url:'https://example.test/first.m4s',videoQuality:request.quality}),license:request=>request}}"
            ),
            package(
                "test.second",
                "resolver",
                "{media:{resolve:()=>({url:'https://example.test/second.mp3',quality:'128k'}),video:request=>request,license:request=>request}}"
            )
        ])
    }
    struct Fixture(*mut BakaEngine);
    impl Drop for Fixture {
        fn drop(&mut self) {
            unsafe { baka_engine_free(self.0) }
        }
    }
    impl Fixture {
        fn new() -> Self {
            let source = CString::new("{}").unwrap();
            let ptr = unsafe { baka_engine_new(source.as_ptr()) };
            assert!(!ptr.is_null());
            Self(ptr)
        }
        fn bind(&self, resolver: &str) -> Result<(), String> {
            let input=CString::new(json!({"plugins":plugins(),"bindings":[{"providerId":"cc.baka.qq","resolverId":resolver}]}).to_string()).unwrap();
            let output = unsafe { reload_plugins_impl(self.0, input.as_ptr(), false) }?;
            drop(unsafe { CString::from_raw(output) });
            Ok(())
        }
    }
    #[test]
    fn unbound_internal_provider_resolves_its_own_media() {
        let fixture = Fixture::new();
        let plugins = json!([package(
            "lyra.mesh.qq",
            "provider",
            "{media:{prepare:()=>{throw Error('prepare must not run')},resolve:()=>({url:'https://example.test/internal.mp3',quality:'128k'})},search:()=>[]}",
        )]);
        let input = CString::new(json!({"plugins":plugins,"bindings":[]}).to_string()).unwrap();
        let output = unsafe { reload_plugins_impl(fixture.0, input.as_ptr(), false) }.unwrap();
        drop(unsafe { CString::from_raw(output) });
        let engine = unsafe { &*fixture.0 };
        let hosts = engine.hosts.lock().unwrap().clone();
        let bindings = engine.bindings.lock().unwrap().clone();
        let (value, target, _) = engine
            .rt
            .block_on(resolve(
                engine,
                &hosts,
                &bindings,
                "lyra.mesh.qq",
                "media.resolve",
                &json!({"entity":{"id":42},"quality":"128k"}),
                Duration::from_secs(1),
            ))
            .unwrap();
        assert_eq!(target.metadata["id"], "lyra.mesh.qq");
        assert_eq!(value["url"], "https://example.test/internal.mp3");
    }
    #[test]
    fn binding_context_canonical_media_and_owner_never_substitute() {
        let fixture = Fixture::new();
        fixture.bind("test.first").unwrap();
        let engine = unsafe { &*fixture.0 };
        let hosts = engine.hosts.lock().unwrap().clone();
        let bindings = engine.bindings.lock().unwrap().clone();
        engine.rt.block_on(async {
            let input=json!({"entity":{"id":42,"providerId":"cc.baka.qq","secret":"private"},"quality":"128k"});
            for capability in ["media.resolve","media.video","media.license"] {
                let (value,target,named)=resolve(engine,&hosts,&bindings,"cc.baka.qq",capability,&input,Duration::from_secs(1)).await.unwrap();
                assert_eq!(target.metadata["id"],"test.first");assert_eq!(named["entity"],input["entity"]);assert_eq!(named["context"]["raw"],42);
                if capability=="media.license" {assert_eq!(value,named);} else if capability=="media.video" {assert_eq!(value["context"],named["context"]);}
            }
            let error=resolve(engine,&hosts,&bindings,"cc.baka.qq","media.resolve",&json!({"entity":{"id":42,"providerId":"test.second"},"quality":"128k"}),Duration::from_secs(1)).await.err().unwrap();assert!(error.contains("identity mismatch"));
            let error=resolve(engine,&hosts,&bindings,"cc.baka.qq","media.resolve",&json!({"entity":{"id":42,"fail":true,"secret":"private"},"quality":"128k"}),Duration::from_secs(1)).await.err().unwrap();assert!(error.contains("selected resolver failed"));
        });
    }
    #[test]
    fn bound_video_download_resolves_companion_audio_with_same_provider_context() {
        let fixture = Fixture::new();
        fixture.bind("test.first").unwrap();
        let engine = unsafe { &*fixture.0 };
        let hosts = engine.hosts.lock().unwrap().clone();
        let bindings = engine.bindings.lock().unwrap().clone();
        engine.rt.block_on(async {
            let entity = json!({"id":42,"secret":"private"});
            let result = video(
                engine,
                &hosts,
                &bindings,
                "cc.baka.qq",
                &json!({"entity":entity,"quality":"1080p"}),
                true,
            )
            .await
            .unwrap();
            assert_eq!(result["url"], "https://example.test/first.m4s");
            assert_eq!(result["entity"], entity);
            assert_eq!(result["context"]["raw"], 42);
            assert_eq!(
                result["audioSource"]["url"],
                "https://example.test/first.mp3"
            );
            assert_eq!(result["audioSource"]["quality"], "320k");
        });
    }
    #[test]
    fn binding_change_invalidates_cached_sources_and_retains_provider_entity() {
        let fixture = Fixture::new();
        fixture.bind("test.first").unwrap();
        let engine = unsafe { &*fixture.0 };
        let args = [
            json!({"providerId":"cc.baka.qq","track":{"providerId":"cc.baka.qq","kind":"music","id":"0042","secret":"private"},"preferred":"128k","fallback":true}),
        ];
        let first = engine
            .rt
            .block_on(playback::resolve(engine, &args))
            .unwrap();
        assert_eq!(first["source"]["url"], "https://example.test/first.mp3");
        assert_eq!(first["track"]["id"], "0042");
        assert_eq!(
            engine
                .rt
                .block_on(playback::resolve(engine, &args))
                .unwrap()["cacheHit"],
            true
        );
        let explicit_default = [
            json!({"providerId":"cc.baka.qq","track":{"providerId":"cc.baka.qq","kind":"music","id":"0042","secret":"private"},"preferred":"128k"}),
        ];
        assert_eq!(
            engine
                .rt
                .block_on(playback::resolve(engine, &explicit_default))
                .unwrap()["cacheHit"],
            true
        );
        let restricted = [
            json!({"providerId":"cc.baka.qq","track":{"providerId":"cc.baka.qq","kind":"music","id":"0042","secret":"private"},"preferred":"128k","fallback":false}),
        ];
        assert_eq!(
            engine
                .rt
                .block_on(playback::resolve(engine, &restricted))
                .unwrap()["cacheHit"],
            false
        );
        fixture.bind("test.second").unwrap();
        let second = engine
            .rt
            .block_on(playback::resolve(engine, &args))
            .unwrap();
        assert_eq!(second["cacheHit"], false);
        assert_eq!(second["source"]["url"], "https://example.test/second.mp3");
        assert_eq!(second["providerId"], "cc.baka.qq");
        assert_eq!(second["track"], args[0]["track"]);
        let unavailable = [
            json!({"providerId":"test.missing","track":{"providerId":"test.missing","kind":"music","id":42},"preferred":"128k","fallback":true}),
        ];
        assert!(
            engine
                .rt
                .block_on(playback::resolve(engine, &unavailable))
                .unwrap_err()
                .contains("provider is unavailable")
        );
    }
}
