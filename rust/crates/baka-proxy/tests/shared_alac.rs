//! Identical native ALAC preparation from authorized originals and HTTP sources.
use axum::{Router, body::Body, extract::State, http::HeaderMap, response::Response, routing::get};
use baka_proxy::MediaProxy;
use serde_json::json;
use sha2::{Digest, Sha256};
use std::sync::Arc;
use tokio::net::TcpListener;

async fn serve(State(bytes): State<Arc<Vec<u8>>>, headers: HeaderMap) -> Response {
    let range = headers
        .get("range")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("bytes=0-");
    let (a, b) = range
        .strip_prefix("bytes=")
        .unwrap()
        .split_once('-')
        .unwrap();
    let a = a.parse::<usize>().unwrap();
    let b = if b.is_empty() {
        bytes.len() - 1
    } else {
        b.parse::<usize>().unwrap().min(bytes.len() - 1)
    };
    Response::builder()
        .status(206)
        .header("content-type", "audio/mpeg")
        .header("etag", "\"original-alac\"")
        .header("content-length", b - a + 1)
        .header("content-range", format!("bytes {a}-{b}/{}", bytes.len()))
        .body(Body::from(bytes[a..=b].to_vec()))
        .unwrap()
}
fn client() -> reqwest::Client {
    baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap()
}
#[tokio::test(flavor = "multi_thread")]
async fn shared_alac_discovers_real_codec_and_preserves_pcm_for_local_online_and_darwin() {
    for bits in [16, 24] {
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join(format!("tests/fixtures/alac/tone{bits}.m4a"));
        let encoded = std::fs::read(&path).unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}/opaque.m4a", listener.local_addr().unwrap());
        let app = Router::new()
            .route("/opaque.m4a", get(serve))
            .with_state(Arc::new(encoded.clone()));
        let server = tokio::spawn(async move {
            axum::serve(listener, app).await.unwrap();
        });
        let proxy = MediaProxy::start().await.unwrap();
        // Metadata-free sources use the same actual codec discovery on both transports.
        let online = proxy
            .prepare_playback_with_policy(json!({"url":url}), false)
            .await
            .unwrap();
        let local = proxy
            .prepare_local_playback(
                json!({"url":"content://music/original/1"}),
                std::fs::File::open(&path).unwrap(),
                false,
            )
            .await
            .unwrap();
        let darwin = proxy
            .prepare_apple_playback(json!({"url":url}))
            .await
            .unwrap();
        assert_eq!(darwin["url"], url);
        assert_eq!(darwin["audioInfo"]["decoder"], "platform");
        assert_eq!(
            darwin["compatibilitySource"]["audioInfo"]["nativePcmFallback"],
            true
        );
        let native = &darwin["compatibilitySource"];
        let mut ios_pro = Vec::new();
        for source in [
            json!({"url":url,"quality":"atmos_pro"}),
            json!({"url":url,"quality":"atmos_pro","codec":"audio/alac"}),
            json!({"url":reqwest::Url::from_file_path(&path).unwrap().as_str(),"quality":"atmos_pro","codec":"alac"}),
        ] {
            let prepared = proxy.prepare_ios_playback(source).await.unwrap();
            assert_eq!(prepared["quality"], "atmos_pro");
            assert!(prepared.get("compatibilitySource").is_none());
            assert_eq!(
                proxy.prepare_ios_playback(prepared.clone()).await.unwrap(),
                prepared
            );
            ios_pro.push(prepared);
        }
        let http = client();
        let full = http
            .get(online["url"].as_str().unwrap())
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap();
        assert_eq!(&full[..4], b"RIFF");
        let expected: serde_json::Value =
            serde_json::from_slice(include_bytes!("fixtures/alac/expected.json")).unwrap();
        assert_eq!(
            hex::encode(Sha256::digest(&full[44..])),
            expected[bits.to_string()]["sha256"].as_str().unwrap()
        );
        for candidate in [&local, &online, native].into_iter().chain(ios_pro.iter()) {
            assert_eq!(candidate["playbackDecoder"], "rust-alac-pcm");
            assert_eq!(candidate["audioInfo"]["sourceBits"], bits);
            assert_eq!(candidate["audioInfo"]["pcmBits"], bits);
            assert_eq!(candidate["audioInfo"]["sourceChannels"], 2);
            assert_eq!(candidate["audioInfo"]["pcmChannels"], 2);
            assert_eq!(candidate["audioInfo"]["outputVerified"], false);
            let url = candidate["url"].as_str().unwrap();
            let body = http.get(url).send().await.unwrap().bytes().await.unwrap();
            assert!(body == full, "Shared ALAC policy changed decoded samples");
            for (a, b) in [
                (0, 43),
                (19, 73),
                (full.len() / 2 + 7, full.len() / 2 + 501),
                (full.len() - 17, full.len() - 1),
            ] {
                let response = http
                    .get(url)
                    .header("range", format!("bytes={a}-{b}"))
                    .send()
                    .await
                    .unwrap();
                assert_eq!(response.status(), 206);
                assert_eq!(response.bytes().await.unwrap().as_ref(), &full[a..=b]);
            }
        }
        let lease = local["_playbackLease"].as_str().unwrap();
        proxy.release_playback(lease);
        assert_eq!(
            http.head(local["url"].as_str().unwrap())
                .send()
                .await
                .unwrap()
                .status(),
            404
        );
        assert_eq!(http.head(lease).send().await.unwrap().status(), 404);
        assert_eq!(std::fs::read(path).unwrap(), encoded);
        server.abort();
    }
}

#[tokio::test]
async fn external_fallback_is_not_certified_as_native_pcm() {
    let proxy = MediaProxy::start().await.unwrap();
    let source = json!({"url":"http://example.invalid/source.m4a", "codec":"aac",
        "compatibilitySource":{"url":"http://example.invalid/fallback.wav", "audioInfo":{"decoder":"rust-alac-pcm","nativePcmFallback":true}}});
    let prepared = proxy
        .prepare_playback_with_policy(source.clone(), false)
        .await
        .unwrap();
    assert_eq!(prepared["url"], source["url"]);
    assert_eq!(
        prepared["compatibilitySource"]["url"],
        source["compatibilitySource"]["url"]
    );
    assert!(
        prepared["compatibilitySource"]["audioInfo"]
            .get("nativePcmFallback")
            .is_none()
    );
}
