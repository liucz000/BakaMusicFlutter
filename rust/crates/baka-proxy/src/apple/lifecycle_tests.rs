use super::*;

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
