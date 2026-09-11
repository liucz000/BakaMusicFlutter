//! Run a local plugin through the real host without printing signed URLs/keys.
//! cargo run -p baka-plugin-host --example diagnose_media_source -- PLUGIN TRACK_JSON
use baka_plugin_host::PluginHost;
use serde_json::{Value, json};
use std::time::{Duration, Instant};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<_> = std::env::args().collect();
    if args.len() != 3 {
        return Err("usage: diagnose_media_source PLUGIN TRACK_JSON".into());
    }
    let script = std::fs::read_to_string(&args[1])?;
    let track: Value = serde_json::from_str(&std::fs::read_to_string(&args[2])?)?;
    let host = PluginHost::new("media-diagnostic").await?;
    host.load_script(&script).await?;
    for quality in ["master", "flac", "atmos"] {
        let started = Instant::now();
        let result = tokio::time::timeout(
            Duration::from_secs(12),
            host.call_entry("getMediaSource", &[track.clone(), json!(quality)]),
        )
        .await;
        let (state, has_url) = match result {
            Ok(Ok(source)) => (
                "returned",
                source["url"].as_str().is_some_and(|s| !s.is_empty()),
            ),
            Ok(Err(_)) => ("plugin_error", false),
            Err(_) => ("timeout", false),
        };
        println!(
            "{}",
            json!({"quality":quality,"elapsedMs":started.elapsed().as_millis(),"state":state,"hasUrl":has_url})
        );
    }
    Ok(())
}
