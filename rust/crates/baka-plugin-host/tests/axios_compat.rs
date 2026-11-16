use baka_plugin_host::PluginHost;
use serde_json::json;
use std::io::{Read, Write};

async fn redirect_host() -> (PluginHost, tokio::task::JoinHandle<()>, String) {
    use axum::{Router, http::StatusCode, response::Redirect, routing::get};
    let app = Router::new()
        .route(
            "/s/iXKNWY5f/",
            get(|| async {
                (
                    StatusCode::FOUND,
                    [(
                        "location",
                        "/share/playlist?playlist_id=7182179156401782836",
                    )],
                    "",
                )
            }),
        )
        .route("/share/playlist", get(|| async { "playlist page" }))
        .route(
            "/chain",
            get(|| async { Redirect::temporary("/s/iXKNWY5f/") }),
        )
        .route("/loop", get(|| async { Redirect::temporary("/loop") }))
        .route(
            "/missing",
            get(|| async { (StatusCode::NOT_FOUND, "missing") }),
        );
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    let server = tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
    let host = PluginHost::new("axios-redirects").await.unwrap();
    host.load_script(
        r#"
        const axios = require('axios').default;
        module.exports = {
            async request(url, options, accept) {
                if (accept === 'redirect') options.validateStatus = s => s >= 200 && s < 400;
                if (accept === 'missing') options.validateStatus = s => s === 404;
                if (accept === 'all') options.validateStatus = null;
                try {
                    const r = await axios.get(url, options);
                    return {status: r.status, location: r.headers.location, data: r.data};
                } catch (e) {
                    return {error: e.message, status: e.response && e.response.status};
                }
            },
            // Same short-link resolution contract used by qishui.js.
            async importMusicSheet(url) {
                const r = await axios.get(url, {
                    maxRedirects: 0, validateStatus: s => s >= 200 && s < 400,
                });
                return {id: (r.headers.location.match(/[?&]playlist_id=(\d+)/) || [])[1]};
            },
        };
    "#,
    )
    .await
    .unwrap();
    (host, server, base)
}

#[tokio::test]
async fn short_link_import_reads_location_without_following() {
    let (host, server, base) = redirect_host().await;
    let result = host
        .call_entry("importMusicSheet", &[json!(format!("{base}/s/iXKNWY5f/"))])
        .await
        .unwrap();
    assert_eq!(result, json!({"id": "7182179156401782836"}));
    server.abort();
}

#[tokio::test]
async fn redirect_limits_and_status_validation_are_per_request() {
    let (host, server, base) = redirect_host().await;
    for (path, options, accept, status, data) in [
        (
            "/s/iXKNWY5f/",
            json!({"maxRedirects": 0}),
            "redirect",
            302,
            "",
        ),
        ("/s/iXKNWY5f/", json!({}), "", 200, "playlist page"),
        (
            "/chain",
            json!({"maxRedirects": 2}),
            "",
            200,
            "playlist page",
        ),
        ("/missing", json!({}), "missing", 404, "missing"),
        ("/missing", json!({}), "all", 404, "missing"),
    ] {
        let result = host
            .call_entry(
                "request",
                &[json!(format!("{base}{path}")), options, json!(accept)],
            )
            .await
            .unwrap();
        assert_eq!(result["status"], status, "{result}");
        assert!(result.get("error").is_none(), "{result}");
        if status == 302 {
            assert_eq!(
                result["location"],
                "/share/playlist?playlist_id=7182179156401782836"
            );
        } else {
            assert_eq!(result["data"], data);
        }
    }
    for (path, options, expected_status) in [
        ("/s/iXKNWY5f/", json!({"maxRedirects": 0}), Some(302)),
        ("/missing", json!({}), Some(404)),
        ("/chain", json!({"maxRedirects": 1}), None),
        ("/loop", json!({"maxRedirects": 1}), None),
    ] {
        let result = host
            .call_entry(
                "request",
                &[json!(format!("{base}{path}")), options, json!("")],
            )
            .await
            .unwrap();
        assert!(result["error"].is_string(), "{result}");
        if let Some(status) = expected_status {
            assert_eq!(result["status"], status, "{result}");
        }
    }
    let rejected = host
        .call_entry(
            "request",
            &[
                json!(format!("{base}/share/playlist")),
                json!({}),
                json!("missing"),
            ],
        )
        .await
        .unwrap();
    assert_eq!(rejected["status"], 200);
    assert!(rejected["error"].is_string(), "{rejected}");
    server.abort();
}

#[tokio::test]
async fn get_uri_matches_axios_signing_url_serialization() {
    let host = PluginHost::new("axios-compat").await.unwrap();
    let result = host
        .eval_json(
            r#"(() => {
                const axios = require('axios').default;
                return {
                    signed: axios.getUri({
                        url: 'https://example.test/media_v2?old=1#ignored',
                        params: {
                            device_platform: 'android',
                            device_type: 'AOSP on Intel Platform',
                            resolution: '1080*1920',
                            encoded: '%E5',
                            array: ['a', 'b'],
                            nil: null,
                            missing: undefined,
                        },
                    }),
                    relative: axios.getUri({baseURL: 'https://example.test/api/', url: '/track', params: {id: 7}}),
                    empty: axios.getUri({url: 'https://example.test/plain', params: {nil: null}}),
                };
            })()"#,
        )
        .await
        .unwrap();
    assert_eq!(
        result,
        json!({
            "signed": "https://example.test/media_v2?old=1&device_platform=android&device_type=AOSP+on+Intel+Platform&resolution=1080*1920&encoded=%25E5&array[]=a&array[]=b",
            "relative": "https://example.test/api/track?id=7",
            "empty": "https://example.test/plain",
        })
    );
}

#[tokio::test]
async fn post_preserves_buffer_body_bytes() {
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let addr = listener.local_addr().unwrap();
    let received = std::thread::spawn(move || {
        let (mut stream, _) = listener.accept().unwrap();
        let mut request = Vec::new();
        let mut chunk = [0u8; 4096];
        loop {
            let n = stream.read(&mut chunk).unwrap();
            request.extend_from_slice(&chunk[..n]);
            let Some(header_end) = request.windows(4).position(|v| v == b"\r\n\r\n") else {
                continue;
            };
            let header_end = header_end + 4;
            let headers = String::from_utf8_lossy(&request[..header_end]);
            let length: usize = headers
                .lines()
                .find_map(|line| {
                    line.to_ascii_lowercase()
                        .strip_prefix("content-length:")
                        .map(|v| v.trim().parse().unwrap())
                })
                .unwrap();
            while request.len() < header_end + length {
                let n = stream.read(&mut chunk).unwrap();
                request.extend_from_slice(&chunk[..n]);
            }
            stream
                .write_all(b"HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: 11\r\nconnection: close\r\n\r\n{\"ok\":true}")
                .unwrap();
            // Keep Windows from resetting a response still in its send buffer.
            stream.flush().unwrap();
            stream
                .set_read_timeout(Some(std::time::Duration::from_secs(2)))
                .unwrap();
            let _ = stream.read(&mut [0]);
            return request[header_end..header_end + length].to_vec();
        }
    });

    let host = PluginHost::new("axios-binary").await.unwrap();
    host.eval(&format!(
        "globalThis.__binaryUrl = {};",
        serde_json::to_string(&format!("http://{addr}/signed")).unwrap()
    ))
    .await
    .unwrap();
    host.load_script(
        r#"module.exports = { async send() {
            return (await require('axios').default.post(
                __binaryUrl, Buffer.from([0, 1, 2, 0x7f, 0x80, 0xff]),
                {headers: {'content-type': 'application/octet-stream'}}
            )).data;
        }}"#,
    )
    .await
    .unwrap();
    let response = host.call_entry("send", &[]).await.unwrap();
    assert_eq!(response, json!({"ok": true}));
    assert_eq!(received.join().unwrap(), vec![0, 1, 2, 0x7f, 0x80, 0xff]);
}
