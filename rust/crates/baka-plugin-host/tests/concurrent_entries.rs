use baka_plugin_host::PluginHost;
use serde_json::json;
use std::time::{Duration, Instant};

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn contended_entries_and_cancelled_waiters_do_not_lose_progress() {
    let host = std::sync::Arc::new(PluginHost::new("contended").await.unwrap());
    host.load_script(
        r#"let calls=0;module.exports={
        value:async n=>{calls++;await new Promise(r=>setTimeout(r,1));return n},
        count:()=>calls};"#,
    )
    .await
    .unwrap();
    tokio::time::timeout(Duration::from_secs(10), async {
        for round in 0..32 {
            let mut tasks = Vec::new();
            for index in 0..8 {
                let host = host.clone();
                tasks.push(tokio::spawn(async move {
                    let value = round * 8 + index;
                    assert_eq!(
                        host.call_entry("value", &[json!(value)]).await.unwrap(),
                        value
                    );
                }));
            }
            let args = [json!(-1)];
            let cancelled = host.call_entry("value", &args);
            let _ = tokio::time::timeout(Duration::ZERO, cancelled).await;
            for _ in 0..8 {
                assert!(host.call_entry("count", &[]).await.unwrap().is_number());
            }
            for task in tasks {
                task.await.unwrap();
            }
        }
    })
    .await
    .expect("contended entry progress was stranded");
}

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
