use super::*;
use serde_json::{Value, json};

// Exercise the public C ABI with no plugins or online workspace permit. Only
// the audio sink is absent: indexing, original-file admission and PCM are real.
struct LocalFixture {
    engine: *mut BakaEngine,
    _directory: tempfile::TempDir,
    original: std::path::PathBuf,
    handle: Value,
    source: Value,
    asset: Value,
}

fn call(engine: *mut BakaEngine, entry: &str, args: Value) -> Result<Value, String> {
    let platform = CString::new("").unwrap();
    let entry = CString::new(entry).unwrap();
    let args = CString::new(args.to_string()).unwrap();
    let output = unsafe { baka_call(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) };
    if output.is_null() {
        return Err(take_last_error());
    }
    let output = unsafe { CString::from_raw(output) };
    Ok(serde_json::from_slice(output.as_bytes()).unwrap())
}

impl LocalFixture {
    fn new() -> Self {
        let directory = tempfile::tempdir().unwrap();
        let media = directory.path().join("media");
        std::fs::create_dir(&media).unwrap();
        let original = media.join("original.ogg");
        std::fs::write(
            &original,
            include_bytes!("../../baka-proxy/tests/fixtures/vorbis12.ogg"),
        )
        .unwrap();
        let sources = CString::new("{}").unwrap();
        let engine = unsafe { baka_engine_new(sources.as_ptr()) };
        assert!(!engine.is_null(), "{}", take_last_error());
        let mut fixture = Self {
            engine,
            _directory: directory,
            original,
            handle: Value::Null,
            source: Value::Null,
            asset: Value::Null,
        };
        let native = unsafe { &*fixture.engine };
        let workspace = call(
            fixture.engine,
            "__workspace",
            json!([{"version":1,"command":{"op":"snapshot"}}]),
        )
        .unwrap();
        assert_eq!(workspace["activeMode"], "local");
        assert_eq!(workspace["preferences"]["onlineUnlocked"], false);
        assert!(
            native
                .plugin_network
                .workspace
                .admit(baka_core::workspace::NetworkCapability::Plugin)
                .is_err()
        );
        fixture.handle = fixture.command(json!({
            "op":"open", "directory":fixture._directory.path()
        }))["handle"]
            .clone();
        let source = fixture.action(json!({
            "op":"registerSource", "label":"Original music", "kind":"directory",
            "grantRef":"local-playback-fixture"
        }));
        fixture.source = source["id"].clone();
        let source = fixture.action(json!({
            "op":"setSourceAvailability", "source":fixture.source,
            "generation":source["generation"], "availability":"available"
        }));
        let binding = fixture.command(json!({
            "op":"directoryBind", "handle":fixture.handle, "source":fixture.source,
            "directory":media, "generation":source["generation"],
            "grantRef":"local-playback-fixture"
        }));
        let session = fixture.command(json!({
            "op":"directoryStart", "handle":fixture.handle, "source":fixture.source,
            "directory":binding["directory"]
        }))["session"]
            .clone();
        let mut sequence = json!("0");
        let mut complete = false;
        for _ in 0..20 {
            let step = fixture.command(json!({
                "op":"directoryStep", "handle":fixture.handle, "session":session,
                "budget":8, "sequence":sequence
            }));
            sequence = step["nextSequence"].clone();
            if step["complete"] == true {
                complete = true;
                break;
            }
        }
        assert!(complete, "directory import did not complete");
        fixture.command(json!({
            "op":"directoryRelease", "handle":fixture.handle, "session":session
        }));
        let assets = fixture.action(json!({
            "op":"page", "source":fixture.source, "limit":10
        }));
        assert_eq!(assets.as_array().unwrap().len(), 1);
        fixture.asset = assets[0].clone();
        fixture
    }

    fn command(&self, command: Value) -> Value {
        self.request(json!({"version":1,"command":command}))
            .unwrap()
    }

    fn request(&self, request: Value) -> Result<Value, String> {
        call(self.engine, "__localLibrary", json!([request]))
    }

    fn action(&self, action: Value) -> Value {
        self.command(json!({"op":"execute", "handle":self.handle, "action":action}))
    }

    fn playback_request(&self) -> Value {
        json!({"version":1,"command":{
            "op":"resolvePlayback", "handle":self.handle,
            "assetId":self.asset["id"], "softwareFlac":false
        }})
    }
}

impl Drop for LocalFixture {
    fn drop(&mut self) {
        unsafe { baka_engine_free(self.engine) };
    }
}

#[test]
fn local_playback_ffi_prepares_original_multichannel_without_online_permission() {
    let fixture = LocalFixture::new();
    let resolved = fixture.request(fixture.playback_request()).unwrap();
    assert_eq!(resolved["assetId"], fixture.asset["id"]);
    assert_eq!(resolved["trackId"], fixture.asset["trackId"]);
    assert_eq!(resolved["sourceId"], fixture.source);
    let original = reqwest::Url::parse(resolved["uri"].as_str().unwrap())
        .unwrap()
        .to_file_path()
        .unwrap();
    assert_eq!(
        original.canonicalize().unwrap(),
        fixture.original.canonicalize().unwrap()
    );
    let source = &resolved["playbackSource"];
    assert_ne!(source["url"], resolved["uri"]);
    assert_eq!(source["playbackDecoder"], "rust-vorbis-pcm");
    assert_eq!(source["audioInfo"]["sourceChannels"], 12);
    assert_eq!(source["audioInfo"]["pcmChannels"], 12);
    assert_eq!(source["audioInfo"]["layoutEvidence"], "unknown");
    assert_eq!(source["audioInfo"]["outputVerified"], false);
    let fallback = &source["compatibilitySource"];
    assert_eq!(fallback["audioInfo"]["sourceChannels"], 12);
    assert_eq!(fallback["audioInfo"]["pcmChannels"], 2);
    let urls = [
        source["url"].as_str().unwrap(),
        fallback["url"].as_str().unwrap(),
    ];
    let native = unsafe { &*fixture.engine };
    native.rt.block_on(async {
        let client = baka_plugin_host::http_client_builder()
            .no_proxy()
            .build()
            .unwrap();
        for (url, channels) in urls.iter().zip([12u16, 2]) {
            let response = client
                .get(*url)
                .header("range", "bytes=0-103")
                .send()
                .await
                .unwrap();
            assert_eq!(response.status(), 206);
            let pcm = response.bytes().await.unwrap();
            assert_eq!(pcm.len(), 104);
            assert_eq!(&pcm[..4], b"RIFF");
            assert_eq!(&pcm[22..24], &channels.to_le_bytes());
        }
    });
    let lease = source["_playbackLease"].as_str().unwrap();
    assert!(!lease.is_empty());
    call(fixture.engine, "__releasePlaybackSource", json!([lease])).unwrap();
    native.rt.block_on(async {
        let client = baka_plugin_host::http_client_builder()
            .no_proxy()
            .build()
            .unwrap();
        for url in urls {
            let response = client.get(url).send().await.unwrap();
            assert!(response.status().is_client_error());
        }
    });
    // No music copy or replacement identity is introduced during preparation.
    assert_eq!(
        std::fs::read(&fixture.original).unwrap(),
        include_bytes!("../../baka-proxy/tests/fixtures/vorbis12.ogg")
    );
}

#[test]
fn local_playback_ffi_direct_file_uses_shared_policy_and_preserves_identity() {
    let fixture = LocalFixture::new();
    for url in [
        "https://example.test/audio.ogg",
        "http://127.0.0.1/audio.ogg",
        "content://media/audio/1",
        "invalid-url",
    ] {
        assert!(
            call(
                fixture.engine,
                "__preparePlaybackSource",
                json!([{"url":url}]),
            )
            .is_err()
        );
    }
    assert!(unsafe { &*fixture.engine }.media_proxy.get().is_none());
    let uri = reqwest::Url::from_file_path(&fixture.original).unwrap();
    for policy in [json!("false"), json!(0), Value::Null] {
        assert!(
            call(
                fixture.engine,
                "__preparePlaybackSource",
                json!([{"url":uri.as_str(),"softwareFlac":policy}]),
            )
            .is_err()
        );
    }
    let prepared = call(
        fixture.engine,
        "__preparePlaybackSource",
        json!([{
            "url":uri.as_str(),"softwareFlac":false,
            "assetId":fixture.asset["id"],"trackId":fixture.asset["trackId"],
            "sourceId":fixture.source
        }]),
    )
    .unwrap();
    assert_eq!(prepared["assetId"], fixture.asset["id"]);
    assert_eq!(prepared["trackId"], fixture.asset["trackId"]);
    assert_eq!(prepared["sourceId"], fixture.source);
    assert_eq!(prepared["playbackDecoder"], "rust-vorbis-pcm");
    assert_eq!(prepared["audioInfo"]["sourceChannels"], 12);
    assert_eq!(prepared["audioInfo"]["pcmChannels"], 12);
    assert_eq!(
        prepared["compatibilitySource"]["audioInfo"]["pcmChannels"],
        2
    );
    call(
        fixture.engine,
        "__releasePlaybackSource",
        json!([prepared["_playbackLease"]]),
    )
    .unwrap();
    let native = unsafe { &*fixture.engine };
    native.rt.block_on(async {
        let client = baka_plugin_host::http_client_builder()
            .no_proxy()
            .build()
            .unwrap();
        for candidate in [&prepared, &prepared["compatibilitySource"]] {
            assert!(
                client
                    .get(candidate["url"].as_str().unwrap())
                    .send()
                    .await
                    .unwrap()
                    .status()
                    .is_client_error()
            );
        }
    });
}

#[test]
fn local_playback_ffi_rejects_invalid_protocol_and_stale_or_removed_originals() {
    let fixture = LocalFixture::new();
    let request = fixture.playback_request();
    for (field, value) in [("version", json!(2)), ("unexpected", json!(true))] {
        let mut invalid = request.clone();
        invalid[field] = value;
        assert!(fixture.request(invalid).is_err());
    }
    for (field, value) in [
        ("softwareFlac", json!("false")),
        ("unexpected", json!(true)),
        ("handle", json!("stale-handle")),
        ("assetId", json!("removed-asset")),
    ] {
        let mut invalid = request.clone();
        invalid["command"][field] = value;
        assert!(fixture.request(invalid).is_err());
    }
    std::fs::remove_file(&fixture.original).unwrap();
    assert!(fixture.request(request.clone()).is_err());
    let source = fixture.action(json!({"op":"source", "source":fixture.source}));
    fixture.action(json!({
        "op":"setSourceAvailability", "source":fixture.source,
        "generation":source["generation"], "availability":"permissionRequired"
    }));
    assert!(fixture.request(request.clone()).is_err());
    fixture.action(json!({"op":"removeSource", "source":fixture.source}));
    assert!(fixture.request(request.clone()).is_err());
    fixture.command(json!({"op":"close", "handle":fixture.handle}));
    assert!(fixture.request(request).is_err());
    assert!(unsafe { &*fixture.engine }.media_proxy.get().is_none());
}
