use super::*;

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn download_retains_encoded_alac_ranges_and_task_revocation() {
    let gate = WorkspaceTransport::default();
    let command = |v| gate.command(json!({"version":1,"command":v})).unwrap();
    command(json!({"op":"restore","preferences":null}));
    for transition in [
        json!({"type":"unlock","confirmed":true}),
        json!({"type":"switch","mode":"online"}),
    ] {
        let revision = command(json!({"op":"snapshot"}))["revision"].clone();
        command(json!({"op":"commit","revision":revision,"transition":transition}));
    }
    let permit =
        serde_json::from_value(command(json!({"op":"permit","capability":"download"}))).unwrap();
    let guard = gate
        .admit_download_task(&permit, "apple-download".into(), 0)
        .unwrap()
        .guard();
    let server = server(fixture("tone16.m4a", 8)).await;
    let proxy = MediaProxy::start().await.unwrap();
    let source = proxy
        .resolve_apple_download(
            descriptor(&format!("{}/p.m3u8", server.url)),
            provider(&server),
            &guard,
        )
        .await
        .unwrap();
    proxy.bind_playback_policy(&source, &guard).unwrap();
    assert!(source["url"].as_str().unwrap().ends_with(".m4a"));
    assert_eq!(source["audioInfo"]["codec"], "alac");
    let client = baka_plugin_host::http_client_builder().build().unwrap();
    let url = source["url"].as_str().unwrap();
    let complete = client.get(url).send().await.unwrap().bytes().await.unwrap();
    assert_eq!(&complete[4..8], b"ftyp");
    let resumed = client
        .get(url)
        .header("Range", "bytes=123-")
        .send()
        .await
        .unwrap();
    assert_eq!(resumed.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(&resumed.bytes().await.unwrap()[..], &complete[123..]);
    let tmp = tempfile::tempdir().unwrap();
    let clear = tmp.path().join("clear.m4a");
    std::fs::write(&clear, &complete).unwrap();
    tokio::task::spawn_blocking(move || {
        let mut actual =
            crate::local_alac::AlacReader::open(std::fs::File::open(clear).unwrap(), 0, None)
                .unwrap()
                .unwrap();
        let original =
            std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/alac/tone16.m4a");
        let mut expected =
            crate::local_alac::AlacReader::open(std::fs::File::open(original).unwrap(), 0, None)
                .unwrap()
                .unwrap();
        let mut a = vec![0; actual.len() as usize];
        let mut b = vec![0; expected.len() as usize];
        actual.read_at(0, &mut a).unwrap();
        expected.read_at(0, &mut b).unwrap();
        assert_eq!(a, b);
    })
    .await
    .unwrap();
    guard.retire_download_task().unwrap();
    assert_eq!(
        client.head(url).send().await.unwrap().status(),
        StatusCode::FORBIDDEN
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn refreshed_segmentation_must_match_even_when_flat_mp4_header_is_identical() {
    let original = server(fixture("tone-aac.m4a", 8)).await;
    let replacement = server(fixture("tone-aac.m4a", 12)).await;
    let provider = Arc::new(Provider {
        value: template_json(),
        descriptor: descriptor(&format!("{}/fresh.m3u8", replacement.url)),
        calls: Mutex::new(vec![]),
        refreshes: AtomicUsize::new(0),
        active: AtomicBool::new(true),
    });
    let proxy = MediaProxy::start().await.unwrap();
    let source = proxy
        .resolve_apple(
            descriptor(&format!("{}/p.m3u8", original.url)),
            provider.clone(),
            &guard(),
        )
        .await
        .unwrap();
    original.origin.expired.store(true, Ordering::SeqCst);
    let response = baka_plugin_host::http_client_builder()
        .build()
        .unwrap()
        .get(source["url"].as_str().unwrap())
        .send()
        .await;
    if let Ok(response) = response {
        let success = response.status().is_success();
        assert!(!success || response.bytes().await.is_err());
    }
    assert_eq!(provider.refreshes.load(Ordering::SeqCst), 1);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn apple_workspace_revocation_blocks_head_ranges_and_key_callbacks() {
    let gate = WorkspaceTransport::default();
    let command = |value| gate.command(json!({"version":1,"command":value})).unwrap();
    command(json!({"op":"restore","preferences":null}));
    let revision = command(json!({"op":"snapshot"}))["revision"].clone();
    command(
        json!({"op":"commit","revision":revision,"transition":{"type":"unlock","confirmed":true}}),
    );
    let revision = command(json!({"op":"snapshot"}))["revision"].clone();
    command(
        json!({"op":"commit","revision":revision,"transition":{"type":"switch","mode":"online"}}),
    );
    let guard = gate.admit(NetworkCapability::Stream).unwrap().guard();
    let server = server(fixture("tone-aac.m4a", 8)).await;
    let proxy = MediaProxy::start().await.unwrap();
    let provider = provider(&server);
    let source = proxy
        .resolve_apple(
            descriptor(&format!("{}/p.m3u8", server.url)),
            provider.clone(),
            &guard,
        )
        .await
        .unwrap();
    proxy.bind_playback_policy(&source, &guard).unwrap();
    let before = provider.calls.lock().unwrap().len();
    let revision = command(json!({"op":"snapshot"}))["revision"].clone();
    command(
        json!({"op":"commit","revision":revision,"transition":{"type":"switch","mode":"local"}}),
    );
    let client = baka_plugin_host::http_client_builder().build().unwrap();
    let url = source["url"].as_str().unwrap();
    assert_eq!(
        client.head(url).send().await.unwrap().status(),
        StatusCode::FORBIDDEN
    );
    assert_eq!(
        client
            .get(url)
            .header("Range", "bytes=100-200")
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::FORBIDDEN
    );
    assert_eq!(provider.calls.lock().unwrap().len(), before);
}
