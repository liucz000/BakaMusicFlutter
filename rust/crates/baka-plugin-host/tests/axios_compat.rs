use baka_plugin_host::PluginHost;
use serde_json::json;
use std::io::{Read, Write};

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
