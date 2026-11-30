//! Original caller permits cover initialization, execution and publication.
use super::*;
use baka_core::workspace::{NetworkCapability, Permit};
use serde::Deserialize;
use serde_json::Value;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Envelope {
    args: Vec<Value>,
    #[serde(rename = "workspacePermit")]
    permit: Option<Permit>,
}

pub(super) fn decode(
    provider_id: &str,
    input: &str,
) -> Result<(Vec<Value>, Option<Permit>), String> {
    let value: Value = serde_json::from_str(input).map_err(|e| format!("bad args_json: {e}"))?;
    if value.is_array() {
        return serde_json::from_value(value)
            .map(|args| (args, None))
            .map_err(|e| format!("bad args_json: {e}"));
    }
    if provider_id.is_empty() {
        return Err("bad args_json: expected array".into());
    }
    let envelope: Envelope =
        serde_json::from_value(value).map_err(|_| "workspace_invalid_plugin_call")?;
    Ok((envelope.args, envelope.permit))
}

pub(super) fn call(
    engine: &BakaEngine,
    provider_id: &str,
    entry: &str,
    args: &[Value],
    permit: Option<&Permit>,
) -> Result<*mut c_char, String> {
    let request = engine
        .plugin_network
        .workspace
        .admit_platform(NetworkCapability::Plugin, permit)?;
    let guard = request.guard();
    let result =
        engine
            .rt
            .block_on(request.run(execute(engine, provider_id, entry, args, &guard)))?;
    let json = serde_json::to_string(&result).map_err(|e| e.to_string())?;
    guard.publish(|| to_c_string(json))
}

async fn execute(
    engine: &BakaEngine,
    provider_id: &str,
    entry: &str,
    args: &[Value],
    guard: &baka_plugin_host::workspace_transport::WorkspaceRequestGuard,
) -> Result<Value, String> {
    let (hosts, bindings) = {
        let _registry = engine.operation.lock().unwrap_or_else(|p| p.into_inner());
        guard.publish(|| {
            Ok((
                engine
                    .hosts
                    .lock()
                    .unwrap_or_else(|p| p.into_inner())
                    .clone(),
                engine
                    .bindings
                    .lock()
                    .unwrap_or_else(|p| p.into_inner())
                    .clone(),
            ))
        })?
    };
    if entry == "__musicShare" {
        let host = if let Some(slot) = hosts.get(provider_id) {
            Some(slot.get(engine.rt.clone()).await?)
        } else {
            None
        };
        return Ok(music_identity::resolve_share(
            host.as_deref(),
            args.first().unwrap_or(&Value::Null),
        )
        .await);
    }
    let host = hosts
        .get(provider_id)
        .cloned()
        .ok_or_else(|| format!("provider `{provider_id}` is not loaded"))?;

    let slot = host;

    // Block until the entry (and everything it awaits) resolves. This holds
    // the calling thread for as long as the plugin works — Dart callers must
    // stay off the UI isolate.
    if entry == "__hostLogs" {
        let host = slot.get(engine.rt.clone()).await?;
        return slot.publish(|| serde_json::to_value(host.logs()).map_err(|e| e.to_string()));
    }
    if entry == "__playbackMusicInfo" || entry == "__playbackLyric" {
        let input = args.first().ok_or("missing playback metadata request")?;
        let token = input["token"].as_u64().ok_or("missing playback token")?;
        let track = input
            .get("track")
            .filter(|v| v.is_object())
            .ok_or("missing track")?;
        let lyric = entry == "__playbackLyric";
        let result = engine
            .playback
            .selected(
                token,
                std::time::Duration::from_secs(if lyric { 30 } else { 3 }),
                if lyric {
                    "Playback lyrics timed out"
                } else {
                    "Playback metadata timed out"
                },
                async {
                    if lyric {
                        lyric_request::shared(
                            &slot,
                            engine.rt.clone(),
                            &[
                                track.clone(),
                                serde_json::json!({"cachePolicy": input["cachePolicy"]}),
                            ],
                            guard,
                        )
                        .await
                    } else {
                        metadata_request::enriched(
                            &slot,
                            engine.rt.clone(),
                            &[
                                track.clone(),
                                serde_json::json!({"cachePolicy": input["cachePolicy"]}),
                            ],
                            guard,
                        )
                        .await
                    }
                },
            )
            .await;
        return slot.publish(|| result);
    }
    if entry == "__remoteRead" {
        return remote_read::execute(&slot, engine.rt.clone(), args, guard).await;
    }
    if entry == "__qualityChoices" {
        return quality_request::resolve_shared(&slot, engine.rt.clone(), args, guard).await;
    }
    if remote_read::allowed(entry) {
        return remote_read::read(
            &slot,
            engine.rt.clone(),
            entry,
            args,
            read_cache::Policy::PreferCache,
            guard,
        )
        .await;
    }
    if entry == "__musicInfo" {
        return metadata_request::enriched(&slot, engine.rt.clone(), args, guard).await;
    }
    if entry == "__lyric" {
        return lyric_request::shared(&slot, engine.rt.clone(), args, guard).await;
    }
    let host = slot.get(engine.rt.clone()).await?;
    let mut media_target = slot.clone();
    let mut media_args = args.to_vec();
    let account_before = host.account_revision();
    let result = if entry == "media.video" {
        if args.len() != 1 || !args[0].is_object() {
            return Err("media.video requires one named request".into());
        }
        super::plugin_media::video(engine, &hosts, &bindings, provider_id, &args[0], false).await?
    } else if matches!(entry, "media.resolve" | "media.license") {
        if args.len() != 1 || !args[0].is_object() {
            return Err("plugin capability requires one named request object".into());
        }
        let (result, target, named) = if entry == "media.resolve" {
            super::plugin_media::resolve_media(
                engine,
                &hosts,
                &bindings,
                provider_id,
                &args[0],
                std::time::Duration::from_secs(30),
                guard,
            )
            .await?
        } else {
            super::plugin_media::resolve(
                engine,
                &hosts,
                &bindings,
                provider_id,
                entry,
                &args[0],
                std::time::Duration::from_secs(30),
            )
            .await?
        };
        media_target = target;
        media_args = vec![named];
        result
    } else if entry == "__importMusicSheet" {
        music_input::import(&host, provider_id, args).await?
    } else if entry == "__playById" {
        let music_platform = slot.metadata["id"]
            .as_str()
            .ok_or("missing plugin providerId")?;
        music_input::resolve_id(&host, music_platform, args).await?
    } else if entry == "__qualityChoices" {
        quality_request::resolve(&host, args).await?
    } else if entry == "comments.list" {
        comment_request::resolve(&host, args).await?
    } else if entry == "__mvDownloadSource" {
        super::plugin_media::video(engine,&hosts,&bindings,provider_id,&serde_json::json!({"entity":args.first().filter(|v|v.is_object()).ok_or("missing video entity")?,"quality":args.get(1)}),true).await?
    } else if entry == "__mvQualityChoices" {
        super::plugin_media::video_choices(engine, &hosts, &bindings, provider_id, args).await?
    } else {
        if args.len() != 1 || !args[0].is_object() {
            return Err("plugin capability requires one named request object".into());
        }
        host.call_entry(entry, args)
            .await
            .map_err(|e| e.to_string())?
    };

    let result = if entry == "media.resolve" && baka_proxy::apple::is_source(&result) {
        super::apple_playback::resolve(engine, media_target, result, &media_args, guard).await?
    } else if entry == "media.resolve" && baka_proxy::MediaProxy::needs_proxy(&result) {
        async {
            let proxy = engine
                .media_proxy
                .get_or_try_init(baka_proxy::MediaProxy::start)
                .await?;
            proxy.resolve(result).await
        }
        .await?
    } else {
        result
    };

    if host.account_revision() != account_before {
        let _operation = engine.operation.lock().unwrap_or_else(|p| p.into_inner());
        slot.account_changed();
        super::download_source::registry_changed(engine)?;
    }
    slot.publish(|| Ok(result))
}
