use baka_plugin_host::PluginHost;
use serde_json::json;
use std::time::Duration;

async fn loaded() -> PluginHost {
    let host = PluginHost::new("background").await.unwrap();
    host.load_lx_script(
        r#"
        let ticks=0;
        setInterval(() => { ticks++; console.log('tick'); }, 10);
        lx.on('request', async () => {
            await new Promise(resolve => setTimeout(resolve, 30));
            return 'https://example.test/' + ticks;
        });
        lx.send('inited',{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});
    "#,
        "fixture",
    )
    .await
    .unwrap();
    host
}

#[tokio::test]
async fn intervals_progress_without_calls_and_drop_stops_driver() {
    let host = loaded().await;
    let driver = tokio::spawn(host.background_driver());
    tokio::time::timeout(Duration::from_secs(2), async {
        while host.logs().len() < 3 {
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
    })
    .await
    .unwrap();
    drop(host);
    tokio::time::timeout(Duration::from_secs(1), driver)
        .await
        .unwrap()
        .unwrap();
}

#[tokio::test]
async fn replacement_driver_and_concurrent_calls_do_not_strand_wakers() {
    let host = loaded().await;
    let old = tokio::spawn(host.background_driver());
    let driver = tokio::spawn(host.background_driver());
    tokio::time::timeout(Duration::from_secs(1), old)
        .await
        .unwrap()
        .unwrap();
    let args = [json!({"id":1}), json!("128k"), json!("tx")];
    tokio::time::timeout(Duration::from_secs(2), async {
        let (a, b) = tokio::join!(
            host.call_entry("getMediaSource", &args),
            host.call_entry("getMediaSource", &args)
        );
        assert!(
            a.unwrap()["url"]
                .as_str()
                .unwrap()
                .starts_with("https://example.test/")
        );
        b.unwrap();
    })
    .await
    .unwrap();
    drop(host);
    tokio::time::timeout(Duration::from_secs(1), driver)
        .await
        .unwrap()
        .unwrap();
}

#[tokio::test]
async fn idle_driver_keeps_running_between_observations() {
    let host = loaded().await;
    let driver = tokio::spawn(host.background_driver());
    // A longer no-call period than initialization itself; ticks must continue.
    tokio::time::sleep(Duration::from_millis(80)).await;
    let before = host.logs().len();
    tokio::time::sleep(Duration::from_millis(80)).await;
    assert!(host.logs().len() > before);
    drop(host);
    driver.await.unwrap();
}
