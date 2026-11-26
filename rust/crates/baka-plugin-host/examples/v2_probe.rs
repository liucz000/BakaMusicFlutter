//! Execute an independently rendered provider in the actual lean QuickJS host.
//! Input arguments contain paths, never credentials. Raw output stays opt-in.
use baka_plugin_host::PluginHost;
use serde_json::{Value, json};

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<_> = std::env::args().collect();
    if args.len() < 2 {
        return Err("usage: v2_probe SOURCE [CAPABILITY REQUEST_JSON_FILE]".into());
    }
    let source = std::fs::read_to_string(&args[1])?;
    if !source
        .trim_start_matches('\u{feff}')
        .starts_with("// @baka-provider 2")
    {
        return Err("provider marker missing".into());
    }
    let host = PluginHost::new_v2_with_network("pilot-probe", Default::default()).await?;
    let storage = std::env::var("BAKA_PROVIDER_STORAGE")
        .map(std::path::PathBuf::from)
        .unwrap_or_else(|_| std::env::temp_dir().join("baka-provider-probe"));
    host.configure_storage(&storage).await?;
    let settings = std::env::var("BAKA_PROVIDER_SETTINGS_FILE")
        .ok()
        .map(std::fs::read_to_string)
        .transpose()?
        .map(|text| serde_json::from_str::<Value>(&text))
        .transpose()?
        .unwrap_or(json!({}));
    host.eval(&format!("globalThis.env={};", settings)).await?;
    host.load_v2_script(&source).await?;
    host.eval("delete globalThis.env").await?;
    let manifest = host.eval_json("module.exports.manifest").await?;
    let mut summary = json!({"providerId":manifest["id"],"version":manifest["version"],"capabilities":manifest["capabilities"],"lean":host.eval_json("[typeof require,typeof Buffer,typeof axios,typeof process].every(v=>v==='undefined')").await?});
    if let Some(capability) = args.get(2) {
        let request: Value = serde_json::from_str(&std::fs::read_to_string(
            args.get(3).ok_or("request file missing")?,
        )?)?;
        let result = host
            .call_entry(&format!("v2:{capability}"), &[request])
            .await?;
        if let Ok(path) = std::env::var("BAKA_PROVIDER_RESULT_FILE") {
            std::fs::write(path, serde_json::to_vec(&result)?)?;
        }
        summary["items"] = json!(result["items"].as_array().map(Vec::len));
        summary["hasNext"] = json!(result["nextCursor"].is_string());
        summary["hasUrl"] = json!(result["url"].is_string());
        summary["hasLyrics"] = json!(result["rawLrc"].as_str().is_some_and(|s| !s.is_empty()));
    }
    println!("{summary}");
    host.shutdown();
    Ok(())
}
