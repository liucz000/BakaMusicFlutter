use axum::{
    Router,
    body::Body,
    extract::{Path, State},
    http::{HeaderMap, StatusCode},
    response::Response,
    routing::get,
};
use baka_proxy::MediaProxy;
use reqwest::Client;
use serde_json::{Value, json};
use std::sync::{
    Arc,
    atomic::{AtomicUsize, Ordering},
};
use tokio::{net::TcpListener, task::JoinHandle};

fn vectors() -> Value {
    serde_json::from_str(include_str!("../../baka-crypto/tests/vectors.json")).unwrap()
}
fn bytes(v: &Value) -> Vec<u8> {
    hex::decode(v.as_str().unwrap()).unwrap()
}

#[derive(Clone)]
struct Origin {
    bytes: Arc<Vec<u8>>,
    calls: Arc<AtomicUsize>,
}
struct Server {
    url: String,
    task: JoinHandle<()>,
    calls: Arc<AtomicUsize>,
}
impl Drop for Server {
    fn drop(&mut self) {
        self.task.abort();
    }
}

async fn start(data: Vec<u8>) -> Server {
    let calls = Arc::new(AtomicUsize::new(0));
    let origin = Origin {
        bytes: Arc::new(data),
        calls: calls.clone(),
    };
    let app = Router::new()
        .route("/{mode}", get(origin_get))
        .with_state(origin);
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    let task = tokio::spawn(async move {
        axum::serve(listener, app).await.unwrap();
    });
    Server { url, task, calls }
}

async fn origin_get(
    State(origin): State<Origin>,
    Path(mode): Path<String>,
    headers: HeaderMap,
) -> Response {
    let call = origin.calls.fetch_add(1, Ordering::SeqCst);
    if headers.get("x-media-token").and_then(|v| v.to_str().ok()) != Some("fixture-secret") {
        return Response::builder().status(403).body(Body::empty()).unwrap();
    }
    assert_eq!(headers["accept-encoding"], "identity");
    let len = origin.bytes.len();
    let value = headers["range"]
        .to_str()
        .unwrap()
        .strip_prefix("bytes=")
        .unwrap();
    let (a, b) = value.split_once('-').unwrap();
    let a = a.parse::<usize>().unwrap();
    let b = b.parse::<usize>().unwrap().min(len - 1);
    let ignore = mode.starts_with("ignore");
    let (a, b) = if ignore { (0, len - 1) } else { (a, b) };
    let mut response = Response::builder().status(if ignore { 200 } else { 206 });
    if !ignore {
        response = response.header(
            "content-range",
            format!(
                "bytes {}-{b}/{len}",
                if mode == "wrong" { a + 1 } else { a }
            ),
        );
    }
    let body = origin.bytes[a..=b].to_vec();
    let length = body.len();
    let prefix = if mode == "fragmented.m4a" && call == 0 {
        Some(3)
    } else if mode == "stalled.m4a" && length > 8192 {
        Some(8192)
    } else {
        None
    };
    let body = if let Some(prefix) = prefix {
        Body::from_stream(async_stream::stream! {
            yield Ok::<_, std::io::Error>(axum::body::Bytes::copy_from_slice(&body[..prefix]));
            std::future::pending::<()>().await;
        })
    } else {
        Body::from(body)
    };
    response
        .header("content-length", length)
        .body(body)
        .unwrap()
}

fn source(server: &Server, mode: &str) -> Value {
    json!({"url":format!("{}/{mode}", server.url), "headers":{"X-Media-Token":"fixture-secret"}, "quality":"flac"})
}

async fn verify(client: &Client, url: &str, expected: &[u8]) {
    let response = client.get(url).send().await.unwrap();
    assert_eq!(response.status(), StatusCode::OK);
    assert_eq!(response.content_length(), Some(expected.len() as u64));
    assert_eq!(&response.bytes().await.unwrap()[..], expected);
    for range in [
        "bytes=0-15".to_string(),
        "bytes=7-".into(),
        "bytes=-29".into(),
        format!("bytes={}-999999", expected.len() - 31),
    ] {
        let response = client
            .get(url)
            .header("range", &range)
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT, "{range}");
        let value = response.headers()["content-range"].to_str().unwrap();
        let (span, total) = value
            .strip_prefix("bytes ")
            .unwrap()
            .split_once('/')
            .unwrap();
        assert_eq!(total.parse::<usize>().unwrap(), expected.len());
        let (a, b) = span.split_once('-').unwrap();
        let (a, b) = (a.parse::<usize>().unwrap(), b.parse::<usize>().unwrap());
        assert_eq!(
            &response.bytes().await.unwrap()[..],
            &expected[a..=b],
            "{range}"
        );
    }
    for range in [
        "bytes=-0",
        "bytes=5-4",
        "bytes=0-1,4-5",
        "garbage",
        "bytes=18446744073709551615-",
    ] {
        let response = client.get(url).header("range", range).send().await.unwrap();
        assert_eq!(response.status(), StatusCode::RANGE_NOT_SATISFIABLE);
        assert_eq!(
            response.headers()["content-range"],
            format!("bytes */{}", expected.len())
        );
    }
    assert_eq!(
        client.post(url).send().await.unwrap().status(),
        StatusCode::METHOD_NOT_ALLOWED
    );
    assert_eq!(
        client
            .request(reqwest::Method::OPTIONS, url)
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::NO_CONTENT
    );
}

#[tokio::test]
async fn qmc_mapl_rc4_range_ignored_range_and_concurrent_seek() {
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let proxy = MediaProxy::start().await.unwrap();
    let fixture = vectors();
    for name in ["mapl-medium", "rc4-320"] {
        let row = fixture["qmc2"]
            .as_array()
            .unwrap()
            .iter()
            .find(|v| v["key"] == name && v["off"] == 0 && v["len"] == 128)
            .unwrap();
        let server = start(bytes(&row["cipher"])).await;
        let expected = bytes(&row["out"]);
        for mode in ["range.mflac", "ignore.mflac"] {
            let mut input = source(&server, mode);
            input["ekey"] = row["ekey"].clone();
            let output = proxy.resolve(input).await.unwrap();
            assert!(output.get("ekey").is_none());
            assert_eq!(output["headers"], json!({}));
            assert_eq!(output["quality"], "flac");
            let url = output["url"].as_str().unwrap();
            verify(&client, url, &expected).await;
            let calls = server.calls.load(Ordering::SeqCst);
            let head = client.head(url).send().await.unwrap();
            assert_eq!(head.headers()["content-length"], expected.len().to_string());
            assert!(head.bytes().await.unwrap().is_empty());
            assert_eq!(server.calls.load(Ordering::SeqCst), calls);
            let (a, b) = tokio::join!(
                client.get(url).header("range", "bytes=3-19").send(),
                client.get(url).header("range", "bytes=64-99").send()
            );
            assert_eq!(&a.unwrap().bytes().await.unwrap()[..], &expected[3..20]);
            assert_eq!(&b.unwrap().bytes().await.unwrap()[..], &expected[64..100]);
        }
    }
}

fn cenc_file(row: &Value, tail_moov: bool) -> (Vec<u8>, Vec<u8>) {
    let ftyp = bytes(&row["ftyp"]);
    let moov = bytes(&row["moov"]);
    let offset = row["mdatPayloadOffset"].as_u64().unwrap() as usize;
    let full = row["decryptRegions"]
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["len"] == row["mdatPayloadSize"])
        .unwrap();
    let cipher = bytes(&full["cipher"]);
    let mut file = ftyp;
    if !tail_moov {
        file.extend_from_slice(&moov);
    }
    let padding = offset - 8 - file.len();
    file.extend_from_slice(&(padding as u32).to_be_bytes());
    file.extend_from_slice(b"free");
    file.resize(offset - 8, 0);
    file.extend_from_slice(&((cipher.len() + 8) as u32).to_be_bytes());
    file.extend_from_slice(b"mdat");
    file.extend_from_slice(&cipher);
    if tail_moov {
        file.extend_from_slice(&moov);
    }
    let mut expected = bytes(&row["header"]);
    expected.extend_from_slice(&bytes(&full["out"]));
    (file, expected)
}

#[tokio::test]
async fn cenc_discovery_finishes_before_origin_fills_the_probe_window() {
    let proxy = MediaProxy::start().await.unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let row = &vectors()["cenc"][0];
    for tail in [false, true] {
        let (mut file, expected) = cenc_file(row, tail);
        // All required boxes fit in the immediate 8 KiB prefix. The rest is
        // unrelated padding that a slow CDN deliberately never delivers.
        file.extend_from_slice(&(256u32 * 1024).to_be_bytes());
        file.extend_from_slice(b"free");
        file.resize(file.len() + 256 * 1024 - 8, 0);
        for mode in ["stalled.m4a", "fragmented.m4a"] {
            let server = start(file.clone()).await;
            let mut input = source(&server, mode);
            input["cek"] = row["cek"].clone();
            let resolved =
                tokio::time::timeout(std::time::Duration::from_secs(2), proxy.resolve(input))
                    .await
                    .expect("CENC discovery waited for unrelated media/padding")
                    .unwrap();
            verify(&client, resolved["url"].as_str().unwrap(), &expected).await;
        }
    }
}

#[tokio::test]
async fn luna_header_payload_crossing_subsamples_constant_iv_and_tail_moov() {
    let proxy = MediaProxy::start().await.unwrap();
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    for row in vectors()["cenc"].as_array().unwrap() {
        for tail in [false, true] {
            let (file, expected) = cenc_file(row, tail);
            let server = start(file).await;
            for mode in ["range.m4a", "ignore.m4a"] {
                let mut input = source(&server, mode);
                input["cek"] = row["cek"].clone();
                let output = proxy.resolve(input).await.unwrap();
                assert!(output.get("cek").is_none());
                let url = output["url"].as_str().unwrap();
                verify(&client, url, &expected).await;
                let header = bytes(&row["header"]).len();
                let response = client
                    .get(url)
                    .header("range", format!("bytes={}-{}", header - 9, header + 27))
                    .send()
                    .await
                    .unwrap();
                assert_eq!(
                    &response.bytes().await.unwrap()[..],
                    &expected[header - 9..header + 28]
                );
            }
        }
    }
}

#[tokio::test]
async fn invalid_keys_and_upstream_metadata_fail_closed() {
    let proxy = MediaProxy::start().await.unwrap();
    let plain = json!({"url":"https://example.test/file.mp3", "headers":{"Referer":"example"}});
    assert_eq!(proxy.resolve(plain.clone()).await.unwrap(), plain);
    for field in ["ekey", "cek"] {
        let mut source = plain.clone();
        source[field] = json!("invalid");
        assert!(proxy.resolve(source).await.is_err());
    }
    let fixture = vectors();
    let row = &fixture["qmc2"][0];
    let server = start(bytes(&row["cipher"])).await;
    let mut input = source(&server, "wrong");
    input["ekey"] = row["ekey"].clone();
    assert!(
        proxy
            .resolve(input)
            .await
            .unwrap_err()
            .contains("Content-Range")
    );
    let client = baka_plugin_host::http_client_builder()
        .no_proxy()
        .build()
        .unwrap();
    let mut input = source(&server, "range");
    input["ekey"] = row["ekey"].clone();
    let output = proxy.resolve(input).await.unwrap();
    let url = output["url"].as_str().unwrap();
    let unknown = format!(
        "{}/stream/00000000000000000000000000000000",
        url.split("/stream/").next().unwrap()
    );
    assert_eq!(
        client.get(unknown).send().await.unwrap().status(),
        StatusCode::NOT_FOUND
    );
    drop(proxy);
    tokio::task::yield_now().await;
}
