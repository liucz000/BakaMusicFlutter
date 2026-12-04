use baka_proxy::MediaProxy;
use reqwest::Url;
use serde_json::json;

const AC4: &[u8] = include_bytes!("../../baka-ac4-core/tests/fixtures/p83_iframe_plus5.ac4");

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn ios_ac4_uses_native_primary_for_known_and_opaque_originals() {
    let proxy = MediaProxy::start().await.unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let dir = tempfile::tempdir().unwrap();
    for (name, codec) in [("known.ac4", Some("ac-4")), ("opaque.bin", None)] {
        let path = dir.path().join(name);
        std::fs::write(&path, AC4).unwrap();
        let original = Url::from_file_path(&path).unwrap();
        let source = json!({"url":original.as_str(), "codec":codec, "quality":"dolby"});
        let prepared = proxy.prepare_ios_playback(source).await.unwrap();
        assert_eq!(prepared["playbackDecoder"], "baka-ac4-rust");
        assert_eq!(prepared["audioInfo"]["decoder"], "baka-ac4-rust");
        assert_eq!(prepared["audioInfo"]["pcmBits"], 32);
        assert!(prepared["audioInfo"]["pcmChannels"].as_u64().unwrap() > 0);
        assert!(prepared.get("compatibilitySource").is_none());
        assert_eq!(
            proxy.prepare_ios_playback(prepared.clone()).await.unwrap(),
            prepared
        );
        let url = prepared["url"].as_str().unwrap();
        let wave = client.get(url).send().await.unwrap().bytes().await.unwrap();
        assert_eq!(&wave[..4], b"RIFF");
        let subset = client
            .get(url)
            .header("range", "bytes=81-311")
            .send()
            .await
            .unwrap();
        assert_eq!(subset.bytes().await.unwrap(), &wave[81..=311]);
        if let Some(lease) = prepared["_playbackLease"].as_str() {
            proxy.release_playback(lease);
            assert_eq!(client.get(url).send().await.unwrap().status(), 404);
        }
        assert_eq!(std::fs::read(path).unwrap(), AC4);
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn platform_and_macos_ac4_policies_remain_distinct_from_ios() {
    let proxy = MediaProxy::start().await.unwrap();
    let file = tempfile::NamedTempFile::new().unwrap();
    std::fs::write(file.path(), AC4).unwrap();
    let url = Url::from_file_path(file.path()).unwrap();
    let source = json!({"url":url.as_str(),"codec":"ac4"});
    let macos = proxy.prepare_apple_playback(source.clone()).await.unwrap();
    assert_eq!(macos["url"], source["url"]);
    assert_eq!(
        macos["compatibilitySource"]["playbackDecoder"],
        "baka-ac4-rust"
    );
    let ios = proxy.prepare_ios_playback(source).await.unwrap();
    assert_eq!(ios["playbackDecoder"], "baka-ac4-rust");
    assert!(ios.get("compatibilitySource").is_none());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn ios_known_native_formats_never_fall_through_to_system_on_failure() {
    let proxy = MediaProxy::start().await.unwrap();
    for codec in ["ac4", "av3a"] {
        let source = json!({"url":"https://example.test/media.m3u8","codec":codec});
        assert!(proxy.prepare_ios_playback(source).await.is_err());
        let file = tempfile::NamedTempFile::new().unwrap();
        std::fs::write(file.path(), b"invalid compressed media").unwrap();
        let url = Url::from_file_path(file.path()).unwrap();
        assert!(
            proxy
                .prepare_ios_playback(json!({"url":url.as_str(),"codec":codec}))
                .await
                .is_err()
        );
    }
    for codec in ["aac", "mp3"] {
        let source = json!({"url":"https://example.test/media","codec":codec});
        assert_eq!(
            proxy.prepare_ios_playback(source.clone()).await.unwrap(),
            source
        );
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn ios_pro_eac3_uses_native_primary_for_known_and_misleading_originals() {
    let proxy = MediaProxy::start().await.unwrap();
    let dir = tempfile::tempdir().unwrap();
    let data = include_bytes!("../src/eac3/stereo.m4a");
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let mut reference = None;
    for (name, codec) in [("known.m4a", Some("eac3")), ("opaque.aac", None)] {
        let path = dir.path().join(name);
        std::fs::write(&path, data).unwrap();
        let url = Url::from_file_path(&path).unwrap();
        let source = json!({"url":url.as_str(), "quality":"atmos_pro", "codec":codec});
        let prepared = proxy.prepare_ios_playback(source).await.unwrap();
        assert_eq!(prepared["playbackDecoder"], "rust-eac3-pcm");
        assert_eq!(prepared["quality"], "atmos_pro");
        assert!(prepared.get("compatibilitySource").is_none());
        assert_eq!(
            proxy.prepare_ios_playback(prepared.clone()).await.unwrap(),
            prepared
        );
        let wav = client
            .get(prepared["url"].as_str().unwrap())
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap();
        assert_eq!(&wav[..4], b"RIFF");
        if let Some(expected) = &reference {
            assert_eq!(&wav, expected);
        }
        reference = Some(wav);
    }
}
