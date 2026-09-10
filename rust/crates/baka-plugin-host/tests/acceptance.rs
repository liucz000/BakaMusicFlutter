//! M0 acceptance: run the six harvested MusicFree-format plugin scripts and
//! get a real, playable media URL out of at least three of them.
//!
//! These tests hit the live public APIs of each platform. They need network
//! access (and honor HTTP(S)_PROXY environment variables). A failure is only
//! a gate failure if the *search* stage also fails; a platform whose
//! getMediaSource endpoint changed prints the stage that broke.
//!
//! # About `requestMusicUrl`
//!
//! The harvested scripts are the baka-plugins serving variants: their
//! `getMediaSource` delegates to a `requestMusicUrl(source, songId, quality)`
//! function that the serving side prepends to the script (generated per
//! configured remote source — see `functions/plugin.js` in baka-plugins).
//! Here we inject the handler for the "quandouyao" configuration (free, no
//! API key), verbatim from the loader, which is exactly what a subscriber's
//! client receives. The host itself is source-agnostic.

use baka_core::MediaSource;
use baka_plugin_host::PluginHost;

const SCRIPT_DIR: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/../../../reference/harvested/lx-plugins"
);

/// Per-platform request handlers, verbatim from the baka-plugins loader
/// (functions/plugin.js, apiType "quandouyao"). Keyed by script file name.
///
/// Most of the newer scripts (kw.js v2.1.8, joox.js, bilibili.js) resolve
/// URLs directly and need no handler at all — only the wy/kg scripts served
/// by the remote-handler variants still do.
const REQUEST_HANDLERS: &[(&str, &str)] = &[
    (
        "wy.js",
        r#"
var _QDY_WY_Q = {"128k":"standard","320k":"exhigh","flac":"lossless","hires":"hires","master":"jymaster"};
async function requestMusicUrl(source, songId, quality) {
  try { var q2 = _QDY_WY_Q[quality] || "lossless"; var r2 = await axios_1.default.get("https://api.bugpk.com/api/163_music?ids=" + songId + "&type=json&level=" + q2, {timeout:10000}); if (r2.data && r2.data.status == 200 && r2.data.url) { var u = r2.data.url.trim(); if (u) return {code:200,url:u}; } } catch(e) {}
  try { var r3 = await axios_1.default.get("https://oiapi.net/api/Music_163?id=" + songId, {timeout:10000}); if (r3.data && r3.data.code === 0 && r3.data.data && r3.data.data[0] && r3.data.data[0].url) { var v = r3.data.data[0].url.trim(); if (v) return {code:200,url:v}; } } catch(e) {}
  throw new Error("网易云接口获取失败");
}"#,
    ),
    (
        "qq.js",
        r#"
// cihedai configuration (free, no key) — the quandouyao vkeys endpoint was
// returning failures; the loader supports several sources, this is another.
var _CHD_KG_Q = {"128k":"standard","320k":"exhigh","flac":"lossless","hires":"hires"};
async function requestMusicUrl(source, songId, quality) {
  try {
    var r2 = await axios_1.default.get("https://tang.api.s01s.cn/music_open_api.php?mid=" + encodeURIComponent(songId), { timeout: 10000 });
    var b2 = r2.data || {};
    var url = null;
    if (quality === "flac") {
      url = b2.song_play_url_sq || b2.song_play_url || b2.song_play_url_hq || b2.song_play_url_standard || b2.song_play_url_fq;
    } else if (quality === "320k") {
      url = b2.song_play_url_hq || b2.song_play_url || b2.song_play_url_sq || b2.song_play_url_standard || b2.song_play_url_fq;
    } else if (quality === "96k") {
      url = b2.song_play_url_fq || b2.song_play_url_standard || b2.song_play_url || b2.song_play_url_hq || b2.song_play_url_sq;
    } else {
      url = b2.song_play_url_standard || b2.song_play_url || b2.song_play_url_hq || b2.song_play_url_fq || b2.song_play_url_sq;
    }
    if (url) return { code: 200, url: url };
  } catch (e) {}
  throw new Error("次合代 QQ 接口获取失败");
}"#,
    ),
    (
        "kg.js",
        r#"
var _QDY_KG_Q = {"128k":"standard","320k":"exhigh","flac":"lossless","hires":"hires"};
async function requestMusicUrl(source, songId, quality) {
  var level = _QDY_KG_Q[quality] || "standard";
  return { code: 200, url: "https://music.haitangw.cc/kgqq/kg.php?type=mp3&id=" + encodeURIComponent(songId) + "&level=" + encodeURIComponent(level) };
}"#,
    ),
];

/// The one question this whole milestone exists to answer.
fn assert_playable(platform: &str, source: &MediaSource) {
    println!("[{platform}] URL: {}", source.url);
    assert!(
        source.looks_playable(),
        "[{platform}] got a non-playable source: {:?}",
        source.url
    );
}

fn read_script(file: &str) -> String {
    let path = format!("{SCRIPT_DIR}/{file}");
    std::fs::read_to_string(&path)
        .unwrap_or_else(|e| panic!("cannot read plugin script {path}: {e}"))
}

async fn run_search_and_play(file: &str, platform: &str, query: &str) -> MediaSource {
    let source_text = read_script(file);
    let host = PluginHost::new(platform)
        .await
        .expect("host creation failed");

    // Loader contract: UPDATE_URL + the configured remote handler. Scripts
    // without remote delegation (bilibili) only need the constant.
    let handler = REQUEST_HANDLERS
        .iter()
        .find(|(f, _)| *f == file)
        .map(|(_, code)| code.to_string())
        .unwrap_or_default();
    let update_url = format!("https://music.cwo.cc.cd/plugins/{file}");
    let prelude = format!(
        "const UPDATE_URL = {update_url_json};\n{handler}",
        update_url_json = serde_json::to_string(&update_url).unwrap()
    );
    host.load_script_with_prelude(&source_text, &prelude)
        .await
        .unwrap_or_else(|e| {
            let logs = host.logs().join("\n");
            panic!("[{platform}] load failed: {e}\nplugin logs:\n{logs}")
        });

    let searched = match host
        .call_entry(
            "search",
            &[
                serde_json::json!(query),
                serde_json::json!(1),
                serde_json::json!("music"),
            ],
        )
        .await
    {
        Ok(v) => v,
        Err(e) => {
            let logs = host.logs().join("\n");
            panic!("[{platform}] search failed: {e}\nplugin logs:\n{logs}")
        }
    };

    let items = searched
        .get("data")
        .and_then(|d| d.as_array())
        .unwrap_or_else(|| panic!("[{platform}] search returned no data list: {searched}"));
    if items.is_empty() {
        // Observed once on QQ musicu.fcg: a momentarily empty result list for
        // a query that returns 20 hits on the next call. One retry, empty
        // results only — real failures still surface.
        let retried = host
            .call_entry(
                "search",
                &[
                    serde_json::json!(query),
                    serde_json::json!(1),
                    serde_json::json!("music"),
                ],
            )
            .await
            .unwrap_or_else(|e| panic!("[{platform}] search retry failed: {e}"));
        let retried_items = retried
            .get("data")
            .and_then(|d| d.as_array())
            .unwrap_or_else(|| {
                panic!("[{platform}] search retry returned no data list: {retried}")
            });
        panic_if_empty_after_retry(platform, query, retried_items);
        println!(
            "[{platform}] search hits: {} (after retry)",
            retried_items.len()
        );
        return finish_with_media_source(&host, platform, retried_items[0].clone()).await;
    }
    println!(
        "[{platform}] search hits: {} (first: {:?})",
        items.len(),
        items[0].get("title")
    );

    finish_with_media_source(&host, platform, items[0].clone()).await
}

fn panic_if_empty_after_retry(platform: &str, query: &str, items: &[serde_json::Value]) {
    assert!(
        !items.is_empty(),
        "[{platform}] search({query}) returned zero results twice"
    );
}

async fn finish_with_media_source(
    host: &PluginHost,
    platform: &str,
    first: serde_json::Value,
) -> MediaSource {
    let source_value = match host
        .call_entry("getMediaSource", &[first, serde_json::json!("128k")])
        .await
    {
        Ok(v) => v,
        Err(e) => {
            let logs = host.logs().join("\n");
            panic!("[{platform}] getMediaSource failed: {e}\nplugin logs:\n{logs}")
        }
    };

    let source: MediaSource = serde_json::from_value(source_value.clone()).unwrap_or_else(|e| {
        panic!("[{platform}] getMediaSource returned unexpected shape {source_value}: {e}")
    });
    source
}

#[tokio::test(flavor = "multi_thread")]
async fn netease_returns_playable_url() {
    let src = run_search_and_play("wy.js", "netease", "晴天").await;
    assert_playable("netease", &src);
}

#[tokio::test(flavor = "multi_thread")]
async fn tencent_returns_playable_url() {
    let src = run_search_and_play("qq.js", "tencent", "晴天").await;
    assert_playable("tencent", &src);
}

#[tokio::test(flavor = "multi_thread")]
async fn kugou_returns_playable_url() {
    let src = run_search_and_play("kg.js", "kugou", "晴天").await;
    assert_playable("kugou", &src);
}

#[tokio::test(flavor = "multi_thread")]
async fn kuwo_returns_playable_url() {
    let src = run_search_and_play("kw.js", "kuwo", "晴天").await;
    assert_playable("kuwo", &src);
}

#[tokio::test(flavor = "multi_thread")]
async fn migu_returns_playable_url() {
    let src = run_search_and_play("mg.js", "migu", "晴天").await;
    assert_playable("migu", &src);
}

#[tokio::test(flavor = "multi_thread")]
async fn bilibili_returns_playable_url() {
    let src = run_search_and_play("bilibili.js", "bilibili", "晴天").await;
    assert_playable("bilibili", &src);
}

/// JOOX resolves URLs directly (music_express vkey chain, AES + zlib decode);
/// no loader handler involved.
#[tokio::test(flavor = "multi_thread")]
async fn joox_returns_playable_url() {
    let src = run_search_and_play("joox.js", "joox", "晴天").await;
    assert_playable("joox", &src);
}
