//! Original platform permits cover initialization, execution and publication.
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

pub(super) fn decode(platform: &str, input: &str) -> Result<(Vec<Value>, Option<Permit>), String> {
    let value: Value = serde_json::from_str(input).map_err(|e| format!("bad args_json: {e}"))?;
    if value.is_array() {
        return serde_json::from_value(value)
            .map(|args| (args, None))
            .map_err(|e| format!("bad args_json: {e}"));
    }
    if platform.is_empty() {
        return Err("bad args_json: expected array".into());
    }
    let envelope: Envelope =
        serde_json::from_value(value).map_err(|_| "workspace_invalid_plugin_call")?;
    Ok((envelope.args, envelope.permit))
}

pub(super) fn call(
    engine: &BakaEngine,
    platform: &str,
    entry: &str,
    args: &[Value],
    permit: Option<&Permit>,
) -> Result<*mut c_char, String> {
    let request = engine
        .lx_network
        .workspace
        .admit_platform(NetworkCapability::Plugin, permit)?;
    let guard = request.guard();
    let result = engine
        .rt
        .block_on(request.run(execute(engine, platform, entry, args, &guard)))?;
    let json = serde_json::to_string(&result).map_err(|e| e.to_string())?;
    guard.publish(|| to_c_string(json))
}

async fn execute(
    engine: &BakaEngine,
    platform: &str,
    entry: &str,
    args: &[Value],
    guard: &baka_plugin_host::workspace_transport::WorkspaceRequestGuard,
) -> Result<Value, String> {
    if entry == "__musicShare" {
        let host = guard.publish(|| {
            Ok(engine
                .hosts
                .lock()
                .unwrap_or_else(|p| p.into_inner())
                .get(platform)
                .cloned())
        })?;
        let host = match host {
            Some(slot) => Some(slot.get(engine.rt.clone()).await?),
            None => None,
        };
        let result = music_identity::resolve_share(
            host.as_deref(),
            args.first().unwrap_or(&serde_json::Value::Null),
        )
        .await;
        return Ok(result);
    }
    let host = guard.publish(|| {
        let hosts = engine.hosts.lock().unwrap_or_else(|p| p.into_inner());
        hosts
            .get(platform)
            .cloned()
            .ok_or_else(|| format!("platform `{platform}` is not loaded"))
    })?;

    let slot = host;
    let is_lx = slot.metadata["kind"] == "lx";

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
                            std::slice::from_ref(track),
                            guard,
                        )
                        .await
                    } else {
                        metadata_request::enriched(
                            &slot,
                            engine.rt.clone(),
                            std::slice::from_ref(track),
                            guard,
                        )
                        .await
                    }
                },
            )
            .await;
        return slot.publish(|| result);
    }
    if entry == "getMusicInfo" {
        return metadata_request::get(&slot, engine.rt.clone(), args, guard).await;
    }
    if entry == "__musicInfo" {
        return metadata_request::enriched(&slot, engine.rt.clone(), args, guard).await;
    }
    if entry == "__lyric" {
        return lyric_request::shared(&slot, engine.rt.clone(), args, guard).await;
    }
    let host = slot.get(engine.rt.clone()).await?;
    let result = if entry == "getMediaSource" && is_lx {
        host.resolve_lx_media(args)
            .await
            .map_err(|e| e.to_string())?
    } else if entry == "__importMusicSheet" {
        music_input::import(&host, platform, args).await?
    } else if entry == "__playById" {
        let music_platform = slot.metadata["platform"]
            .as_str()
            .ok_or("missing plugin platform")?;
        music_input::resolve_id(&host, music_platform, args).await?
    } else if entry == "__qualityChoices" {
        quality_request::resolve(&host, args).await?
    } else if entry == "getMusicComments" {
        comment_request::resolve(&host, args).await?
    } else if entry == "getMvSource" {
        video_request::resolve(&host, args).await?
    } else if entry == "__mvDownloadSource" {
        video_request::resolve_download(&host, args).await?
    } else if entry == "__mvQualityChoices" {
        video_request::discover(&host, args).await?
    } else if entry == "getLyric" {
        lyric_request::get_lyric(&host, args).await?
    } else {
        host.call_entry(entry, args)
            .await
            .map_err(|e| e.to_string())?
    };

    let result = if entry == "getMediaSource" && baka_proxy::apple::is_source(&result) {
        super::apple_playback::resolve(engine, slot.clone(), result, args, guard).await?
    } else if entry == "getMediaSource" && baka_proxy::MediaProxy::needs_proxy(&result) {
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

    slot.publish(|| Ok(result))
}
