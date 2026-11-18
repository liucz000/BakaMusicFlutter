//! Exercise an installed plugin contract through the real host.
//! cargo run -p baka-plugin-host --example diagnose_plugin_entry -- SCRIPT ENTRY ARGS_JSON
use baka_plugin_host::PluginHost;
use serde_json::{Value, json};
use std::time::Duration;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<_> = std::env::args().collect();
    if !(4..=5).contains(&args.len()) {
        return Err("usage: diagnose_plugin_entry SCRIPT ENTRY ARGS_JSON [STORAGE_ROOT]".into());
    }
    let source = std::fs::read_to_string(&args[1])?;
    let parameters: Vec<Value> = serde_json::from_str(&std::fs::read_to_string(&args[3])?)?;
    let host = PluginHost::new("entry-diagnostic").await?;
    if let Some(root) = args.get(4) {
        host.configure_storage(std::path::Path::new(root)).await?;
    }
    host.load_script(&source).await?;
    let result = tokio::time::timeout(
        Duration::from_secs(30),
        host.call_entry(&args[2], &parameters),
    )
    .await??;
    let items = result["data"]
        .as_array()
        .or_else(|| result["musicList"].as_array());
    println!(
        "{}",
        json!({"entry": args[2], "state": "returned", "items": items.map(Vec::len),
            "isEnd": result["isEnd"], "firstHasId": items.and_then(|v| v.first()).is_some_and(|v| v["id"].is_string())})
    );
    Ok(())
}
