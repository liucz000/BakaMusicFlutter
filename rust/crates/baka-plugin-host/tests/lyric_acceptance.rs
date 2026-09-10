//! M4 歌词管线验收：真实插件的 getLyric 返回非空、可解析。

use baka_plugin_host::PluginHost;

const SCRIPT_DIR: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/../../../reference/harvested/lx-plugins"
);

#[tokio::test(flavor = "multi_thread")]
async fn kugou_getlyric_returns_parseable_lyric() {
    let source = std::fs::read_to_string(format!("{SCRIPT_DIR}/kg.js")).unwrap();
    let host = PluginHost::new("kg").await.unwrap();
    host.load_script_from(&source, "https://music.cwo.cc.cd/plugins/kg.js")
        .await
        .unwrap();

    let searched = host
        .call_entry(
            "search",
            &[
                serde_json::json!("晴天"),
                serde_json::json!(1),
                serde_json::json!("music"),
            ],
        )
        .await
        .expect("search failed");
    let first = searched["data"][0].clone();
    assert!(first.is_object(), "no search result");

    let lyric = host
        .call_entry("getLyric", &[first, serde_json::json!("128k")])
        .await
        .expect("getLyric failed");

    let raw = lyric["rawLrc"].as_str().unwrap_or_default();
    println!(
        "[kg] rawLrc head: {}",
        raw.chars().take(120).collect::<String>()
    );
    assert!(raw.contains('['), "kugou lyric should carry timestamps");
}
