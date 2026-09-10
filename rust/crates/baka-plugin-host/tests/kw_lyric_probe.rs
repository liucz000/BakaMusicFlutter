//! kw getLyric 数据存在性核对（Adele Hello 在酷我是否真有歌词）。

use baka_plugin_host::PluginHost;

const SCRIPT_DIR: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/../../../reference/harvested/lx-plugins"
);

#[tokio::test(flavor = "multi_thread")]
async fn kw_getlyric_for_hello() {
    let source = std::fs::read_to_string(format!("{SCRIPT_DIR}/kw.js")).unwrap();
    let host = PluginHost::new("kw").await.unwrap();
    host.load_script_from(&source, "https://music.cwo.cc.cd/plugins/kw.js")
        .await
        .unwrap();

    let searched = host
        .call_entry(
            "search",
            &[
                serde_json::json!("hello"),
                serde_json::json!(1),
                serde_json::json!("music"),
            ],
        )
        .await
        .expect("search failed");
    let first = searched["data"][0].clone();
    println!("[kw] first: {}", first["title"].as_str().unwrap_or("?"));

    let lyric = host
        .call_entry("getLyric", &[first])
        .await
        .expect("getLyric failed");
    let raw = lyric["rawLrc"].as_str().unwrap_or_default();
    println!(
        "[kw] rawLrc len: {} head: {}",
        raw.len(),
        raw.chars().take(400).collect::<String>()
    );
}
