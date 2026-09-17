//! Generated from Node and the local PC reference, not from our own shim.
use baka_plugin_host::PluginHost;
use serde_json::Value;

#[tokio::test]
async fn web_globals_and_track_conversion_match_desktop_fixtures() {
    let fixture: Value = serde_json::from_str(include_str!("lx_desktop_parity.json")).unwrap();
    let host = PluginHost::new("lx-parity").await.unwrap();
    host.load_lx_script("lx.on('request',()=> 'https://example.test/a'); lx.send('inited',{sources:{tx:{type:'music',actions:['musicUrl'],qualitys:['128k']}}});", "Fixture").await.unwrap();
    for case in fixture["cases"].as_array().unwrap() {
        let result = host.eval_json(case["expression"].as_str().unwrap()).await;
        assert_eq!(
            result.unwrap_or_else(|e| panic!("{}: {e}", case["name"])),
            case["expected"],
            "{}",
            case["name"]
        );
    }
}

#[tokio::test]
async fn abort_signal_timeout_runs_on_native_timer() {
    let host = PluginHost::new("abort-timeout").await.unwrap();
    host.load_script("module.exports={run:()=>new Promise(resolve=> { const signal=AbortSignal.timeout(5); signal.addEventListener('abort',()=>resolve([signal.aborted,signal.reason.name]),{once:true}); })}").await.unwrap();
    assert_eq!(
        host.call_entry("run", &[]).await.unwrap(),
        serde_json::json!([true, "TimeoutError"])
    );
}

#[tokio::test]
async fn lx_media_urls_use_the_same_parser_as_the_desktop() {
    let host = PluginHost::new("lx-media-url").await.unwrap();
    host.load_lx_script("lx.on('request',({info})=>info.musicInfo.name); lx.send('inited',{sources:{tx:{type:'music',actions:['musicUrl'],qualitys:['128k']}}});", "Fixture").await.unwrap();
    for url in [
        "http://".to_owned(),
        "file:///tmp/audio".to_owned(),
        format!("https://example.test/{}", "a".repeat(8192)),
    ] {
        assert!(
            host.call_entry(
                "getMediaSource",
                &[
                    serde_json::json!({"id":1,"title":url}),
                    serde_json::json!("128k"),
                    serde_json::json!("tx")
                ]
            )
            .await
            .is_err()
        );
    }
    let result = host
        .call_entry(
            "getMediaSource",
            &[
                serde_json::json!({"id":1,"title":"HTTP://EXAMPLE.TEST:80/a b"}),
                serde_json::json!("128k"),
                serde_json::json!("tx"),
            ],
        )
        .await
        .unwrap();
    assert_eq!(result["url"], "http://example.test/a%20b");
}
