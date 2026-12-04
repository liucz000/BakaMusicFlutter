//! Manual bounded AVPlayer-style HTTP probe diagnostics; no device equivalence.
use baka_proxy::MediaProxy;
use serde_json::json;
use std::time::{Duration, Instant};

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
#[ignore = "set BAKA_AV3A_PROBE_FIXTURE to accepted edited MP4"]
async fn bounded_cold_prefix_and_tail_probe() {
    let fixture = std::env::var("BAKA_AV3A_PROBE_FIXTURE").unwrap();
    let proxy = MediaProxy::start().await.unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .connect_timeout(Duration::from_secs(3))
        .timeout(Duration::from_secs(8))
        .build()
        .unwrap();
    let started = Instant::now();
    let source = tokio::time::timeout(
        Duration::from_secs(20),
        proxy.prepare_ios_local_playback(json!({
            "url":reqwest::Url::from_file_path(fixture).unwrap().as_str(),"quality":"atmos_pro"
        })),
    )
    .await
    .unwrap()
    .unwrap();
    eprintln!("prepare_ms={}", started.elapsed().as_millis());
    let url = source["url"].as_str().unwrap();
    let head = client.head(url).send().await.unwrap();
    let total = head.headers()["content-length"]
        .to_str()
        .unwrap()
        .parse::<u64>()
        .unwrap();
    eprintln!("head_status={} virtual_bytes={total}", head.status());
    for (label, range) in [
        ("magic", "bytes=0-1".to_owned()),
        ("header_prefix", "bytes=0-4095".to_owned()),
        ("first_pcm", "bytes=80-4095".to_owned()),
        ("cold_tail", format!("bytes={}-{}", total - 4096, total - 1)),
        ("prefix_after_cancel", "bytes=80-4095".to_owned()),
    ] {
        let started = Instant::now();
        let mut response = client.get(url).header("range", range).send().await.unwrap();
        let status = response.status();
        let headers_ms = started.elapsed().as_millis();
        let result = tokio::time::timeout(Duration::from_secs(5), response.chunk()).await;
        match result {
            Ok(Ok(chunk)) => eprintln!(
                "{label}: status={status} headers_ms={headers_ms} first_byte_ms={} chunk={}",
                started.elapsed().as_millis(),
                chunk.as_ref().map_or(0, |b| b.len())
            ),
            Ok(Err(_)) => eprintln!(
                "{label}: status={status} headers_ms={headers_ms} body_error_ms={}",
                started.elapsed().as_millis()
            ),
            Err(_) => {
                eprintln!("{label}: status={status} headers_ms={headers_ms} NO_BYTES_AFTER_5S")
            }
        }
        drop(response);
    }
    proxy.release_playback(source["_playbackLease"].as_str().unwrap());
}
