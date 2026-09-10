use baka_plugin_host::PluginHost;
use serde_json::json;
use std::time::{Duration, Instant};

#[tokio::test]
async fn fast_entry_does_not_wait_for_slow_entry_or_clobber_its_result() {
    let host = PluginHost::new("concurrency").await.unwrap();
    host.load_script(
        r#"module.exports = {
        platform:'Test',
        slow: async () => { await new Promise(r => setTimeout(r, 400)); return 'slow'; },
        fast: async () => 'fast',
        fail: async () => { throw Error('expected rejection'); }
    };"#,
    )
    .await
    .unwrap();
    let (slow, fast) = tokio::join!(host.call_entry("slow", &[]), async {
        tokio::time::sleep(Duration::from_millis(30)).await;
        let start = Instant::now();
        let fast = host.call_entry("fast", &[]).await.unwrap();
        assert!(start.elapsed() < Duration::from_millis(200));
        assert_eq!(
            host.eval_json("module.exports.platform").await.unwrap(),
            "Test"
        );
        assert!(host.call_entry("fail", &[]).await.is_err());
        fast
    });
    assert_eq!(slow.unwrap(), json!("slow"));
    assert_eq!(fast, json!("fast"));
}

#[tokio::test]
async fn timed_out_entry_cannot_overwrite_a_later_result() {
    let host = PluginHost::new("timeout").await.unwrap();
    host.load_script(
        r#"module.exports={platform:'Test',value:async (n,delay)=>{
        await new Promise(r=>setTimeout(r,delay)); return n;
    }};"#,
    )
    .await
    .unwrap();
    assert!(
        tokio::time::timeout(
            Duration::from_millis(20),
            host.call_entry("value", &[json!(1), json!(100)])
        )
        .await
        .is_err()
    );
    let result = host
        .call_entry("value", &[json!(2), json!(150)])
        .await
        .unwrap();
    assert_eq!(result, 2);
}
