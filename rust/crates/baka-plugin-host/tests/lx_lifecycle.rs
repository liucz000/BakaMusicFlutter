use baka_plugin_host::PluginHost;
use serde_json::json;
use std::time::Duration;

#[tokio::test]
async fn async_initialization_finishes_despite_background_timers_and_preserves_handler_this() {
    let host = PluginHost::new("lx-lifecycle").await.unwrap();
    tokio::time::timeout(Duration::from_secs(2), host.load_lx_script(r#"/**
     * @name Async Fixture
     * @homepage https://example.test/home
     */
    const never = setTimeout(() => { throw Error('unrelated'); }, 120000);
    const interval = setInterval(() => {}, 1000);
    lx.on('request', async function ({info}) {
        if (this !== lx || self !== window || global !== globalThis) throw Error('bad context');
        clearTimeout(never);
        clearInterval(interval);
        return 'https://example.test/' + info.type;
    });
    setTimeout(() => lx.send('inited', {sources:{tx:{type:'music',actions:['musicUrl'],qualitys:['128k']}}}), 5);
    "#, "fallback")).await.unwrap().unwrap();
    assert_eq!(
        host.eval_json("module.exports.homepage").await.unwrap(),
        "https://example.test/home"
    );
    assert_eq!(
        host.call_entry(
            "getMediaSource",
            &[json!({"id":1}), json!("128k"), json!("tx")]
        )
        .await
        .unwrap(),
        json!({"url":"https://example.test/128k"})
    );
}

#[tokio::test]
async fn timers_forward_arguments_cancel_instantly_and_intervals_can_cancel_themselves() {
    let host = PluginHost::new("timers").await.unwrap();
    tokio::time::timeout(
        Duration::from_secs(2),
        host.load_script(
            r#"
        globalThis.events = [];
        const first = setTimeout(() => events.push('cancelled'), 120000);
        const second = setTimeout((a,b) => events.push(a+b), 1, 'arg', 2);
        if (first === second) throw Error('timer IDs must be unique');
        clearInterval(first); clearTimeout(first); clearTimeout(undefined);
        let count = 0;
        const repeating = setInterval(value => {
            events.push(value + ++count);
            if (count === 3) clearTimeout(repeating);
        }, 5, 'tick');
        module.exports = {events: () => events};
    "#,
        ),
    )
    .await
    .unwrap()
    .unwrap();
    assert_eq!(
        host.call_entry("events", &[]).await.unwrap(),
        json!(["arg2", "tick1", "tick2", "tick3"])
    );
}

#[tokio::test]
async fn synchronous_init_requires_a_request_handler_and_rejects_script_errors() {
    for source in [
        "throw Error('fixture error')",
        "lx.send('inited', {sources:{tx:{type:'music',actions:['musicUrl'],qualitys:['128k']}}})",
    ] {
        let host = PluginHost::new("lx-invalid").await.unwrap();
        assert!(
            tokio::time::timeout(
                Duration::from_secs(1),
                host.load_lx_script(source, "fixture")
            )
            .await
            .unwrap()
            .is_err()
        );
    }
}

#[tokio::test]
async fn plugin_timer_handles_are_context_local() {
    let a = PluginHost::new("a").await.unwrap();
    let b = PluginHost::new("b").await.unwrap();
    a.load_script("module.exports={run:()=>new Promise(resolve => setTimeout(resolve,20,'kept'))}")
        .await
        .unwrap();
    b.load_script("clearTimeout(1)").await.unwrap();
    assert_eq!(a.call_entry("run", &[]).await.unwrap(), "kept");
}
