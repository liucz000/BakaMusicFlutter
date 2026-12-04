//! Opt-in macOS AVFoundation request tracing over synthetic AV3A only.
use super::*;
use serde_json::json;
use std::process::{Command, Stdio};

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
#[ignore = "requires macOS AVFoundation and the compiled synthetic native probe"]
async fn synthetic_avplayer_range_trace() {
    let executable = std::env::var_os("BAKA_AV3A_NATIVE_PROBE").expect("native probe executable");
    let original = tempfile::NamedTempFile::new().unwrap();
    // Long enough that a genuine tail request must reconstruct substantial
    // history. Uses generated valid silent frames, no licensed media or network.
    std::fs::write(original.path(), super::tests::packet().repeat(11_000)).unwrap();
    let proxy = MediaProxy::start().await.unwrap();
    let source = proxy
        .prepare_av3a_playback(json!({
            "url": Url::from_file_path(original.path()).unwrap().as_str(), "codec":"av3a"
        }))
        .await
        .unwrap();
    let url = source["url"].as_str().unwrap();
    for seek in [0, 10] {
        baka_logging::command(&json!({"op":"clear"})).unwrap();
        println!("native_probe_start seek_seconds={seek}");
        let mut child = Command::new(&executable)
            .args([url, &seek.to_string()])
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        let deadline = std::time::Instant::now() + Duration::from_secs(35);
        let mut killed = false;
        loop {
            if child.try_wait().unwrap().is_some() {
                break;
            }
            if std::time::Instant::now() >= deadline {
                child.kill().unwrap();
                killed = true;
                break;
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        let output = child.wait_with_output().unwrap();
        // Swift emits only a fixed vocabulary and numbers. Do not print raw
        // platform stderr, which can contain localhost URLs or user paths.
        for line in String::from_utf8_lossy(&output.stdout).lines() {
            if line.starts_with("native_")
                && line
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"_= -".contains(&b))
            {
                println!("{line}");
            }
        }
        println!("native_probe_killed={killed}");
        tokio::time::sleep(Duration::from_millis(200)).await;
        let logs =
            baka_logging::command(&json!({"op":"read","tag":"Av3aPCM","limit":300})).unwrap();
        // Only the typed producer's sanitized numerical detail enters CI logs.
        if let Some(entries) = logs["entries"].as_array() {
            for entry in entries {
                if entry["tag"] == "Av3aPCM" {
                    println!("pcm_trace={}", entry["detail"]);
                }
            }
        }
        assert!(!killed, "native probe exceeded hard deadline");
        assert!(output.status.success(), "native probe process failed");
    }
}
