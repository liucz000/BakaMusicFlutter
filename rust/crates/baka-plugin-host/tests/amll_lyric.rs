use baka_plugin_host::PluginHost;

#[tokio::test(flavor = "multi_thread")]
async fn native_parser_through_plugin_boundary() {
    let host = PluginHost::new("lyric-fixture").await.unwrap();
    host.load_script("module.exports={getLyric:async(t)=>t};")
        .await
        .unwrap();
    for raw in [
        "[00:01.00][00:03.00]repeat\n[00:05.00]end",
        "[1000,2000]Hello(1000,1000) world(2000,1000)",
        "[1000,2000](1000,1000,0)Hello (2000,1000,0)world",
        "<tt xmlns=\"http://www.w3.org/ns/ttml\"><body><div><p begin=\"1s\" end=\"3s\"><span begin=\"1s\" end=\"2s\">Hello</span><span begin=\"2s\" end=\"3s\"> world</span></p></div></body></tt>",
    ] {
        let result = host
            .call_entry("getLyric", &[serde_json::json!({"rawLrc":raw})])
            .await
            .unwrap();
        assert_eq!(result["parserBackend"], "rust");
        assert!(result["parseError"].is_null(), "{result}");
        assert!(
            !result["parsedLines"].as_array().unwrap().is_empty(),
            "{result}"
        );
    }
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "live QQ endpoint smoke test"]
async fn qq_live_lyrics_decode_and_parse() {
    let host = PluginHost::new("qq").await.unwrap();
    let source = include_str!("../../../../reference/harvested/lx-plugins/qq.js");
    host.load_script_from(source, "https://music.cwo.cc.cd/plugins/qq.js")
        .await
        .unwrap();
    let results = host
        .call_entry(
            "search",
            &[
                serde_json::json!("晴天"),
                serde_json::json!(1),
                serde_json::json!("music"),
            ],
        )
        .await
        .unwrap();
    let track = results["data"][0].clone();
    assert!(track.is_object(), "no search results");
    let lyric = host.call_entry("getLyric", &[track]).await.unwrap();
    assert_eq!(lyric["decryptBackend"], "rust");
    assert!(lyric["parseError"].is_null(), "{}", lyric["parseError"]);
    let lines = lyric["parsedLines"].as_array().unwrap();
    assert!(lines.len() > 10, "lyric result: {lyric}");
    let timed = lines
        .iter()
        .filter(|line| line["hasWordTimeline"] == true)
        .count();
    assert!(timed > 0, "QQ song should have word timing");
    println!(
        "QQ live decoded {} lyric lines, {} word-timed",
        lines.len(),
        timed
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn simple_lyric_does_not_load_desktop_bundle() {
    let host = PluginHost::new("native-fixture").await.unwrap();
    host.load_script("module.exports={getLyric:async()=>({rawLrc:'[00:01.00]hello'})};")
        .await
        .unwrap();
    let result = host.call_entry("getLyric", &[]).await.unwrap();
    assert_eq!(result["parserBackend"], "rust");
    assert_eq!(
        host.eval_json("typeof globalThis.__bakaParseLyric")
            .await
            .unwrap(),
        "undefined"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn encrypted_lyrics_export_after_native_decryption_and_parsing() {
    let host = PluginHost::new("download-encrypted").await.unwrap();
    host.load_script("module.exports={getLyric:async(t)=>t};")
        .await
        .unwrap();
    let vectors: serde_json::Value =
        serde_json::from_str(include_str!("qrc_vectors.json")).unwrap();
    for vector in vectors.as_array().unwrap() {
        let cipher = vector["encrypted"].as_str().unwrap();
        let result = host
            .call_entry("getLyric", &[serde_json::json!({"rawLrc": cipher})])
            .await
            .unwrap();
        assert!(result["parseError"].is_null(), "{result}");
        let output = result["downloadLrc"].as_str().unwrap();
        assert!(!output.contains(cipher));
        assert!(!output.contains("LyricContent="));
        assert!(output.starts_with('['), "{result}");
        let parsed = baka_plugin_host::lyric_native::parse_core(output).unwrap();
        assert!(!parsed.is_empty());
        for source in result["parsedLines"].as_array().unwrap() {
            let text = source["lrc"].as_str().unwrap();
            assert!(
                parsed.iter().any(|line| line.lrc == text),
                "lost text: {text}, output: {output}"
            );
        }
        if result["parsedLines"]
            .as_array()
            .unwrap()
            .iter()
            .any(|l| l["hasWordTimeline"] == true)
        {
            assert!(output.contains('<'), "{result}");
        }
    }
    assert!(
        host.call_entry("getLyric", &[serde_json::json!({"rawLrc": "0".repeat(32)})])
            .await
            .is_err()
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn download_export_includes_auxiliary_only_and_ttml_lyrics() {
    let host = PluginHost::new("download-formats").await.unwrap();
    host.load_script("module.exports={getLyric:async(t)=>t};")
        .await
        .unwrap();
    for source in [
        serde_json::json!({"translation":"[00:01.00]translation only"}),
        serde_json::json!({"rawLrc":"<tt xmlns=\"http://www.w3.org/ns/ttml\"><body><div><p begin=\"1s\" end=\"3s\"><span begin=\"1s\" end=\"2s\">Hello</span><span begin=\"2s\" end=\"3s\"> world</span></p></div></body></tt>"}),
        serde_json::json!({"rawLrc":"[1000,2000]Hello(1000,1000) world(2000,1000)", "translation":"[00:01.00]你好", "romanization":"[00:01.00]hello"}),
    ] {
        let result = host.call_entry("getLyric", &[source]).await.unwrap();
        assert!(result["parseError"].is_null(), "{result}");
        let lrc = result["downloadLrc"].as_str().unwrap();
        assert!(lrc.starts_with("[00:01.000]"), "{result}");
        assert!(!lrc.contains("<tt"));
    }
}
