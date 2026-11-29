mod common;
use baka_plugin_host::{PluginHost, limits};
use serde_json::json;
use tokio::io::{AsyncReadExt, AsyncWriteExt};

async fn host(body: &str) -> PluginHost {
    let h = PluginHost::new(common::ID).await.unwrap();
    h.load_v2_script(&common::source(
        &["media.resolve"],
        &format!("{{media:{{resolve:async(r,sdk)=>{{{body}}}}}}}"),
    ))
    .await
    .unwrap();
    h
}

// Hold each TCP response until the client has consumed/rejected it, avoiding a
// server-side FIN race on Windows. A broken write is expected on size rejection.
async fn response(
    size: usize,
    json_body: bool,
    chunked: bool,
) -> (
    String,
    tokio::sync::oneshot::Sender<()>,
    tokio::task::JoinHandle<()>,
) {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}/", listener.local_addr().unwrap());
    let (release, hold) = tokio::sync::oneshot::channel();
    let server = tokio::spawn(async move {
        let (mut socket, _) = listener.accept().await.unwrap();
        let mut request = Vec::new();
        while !request.ends_with(b"\r\n\r\n") {
            let mut b = [0];
            socket.read_exact(&mut b).await.unwrap();
            request.push(b[0]);
            assert!(request.len() < 8192);
        }
        let content_type = if json_body {
            "application/json"
        } else {
            "text/plain"
        };
        let framing = if chunked {
            "Transfer-Encoding: chunked".to_owned()
        } else {
            format!("Content-Length: {size}")
        };
        socket
            .write_all(
                format!("HTTP/1.1 200 OK\r\nContent-Type: {content_type}\r\n{framing}\r\n\r\n")
                    .as_bytes(),
            )
            .await
            .unwrap();
        let mut body = vec![b'x'; size];
        if json_body {
            body[0] = b'"';
            body[size - 1] = b'"';
        }
        if chunked {
            for chunk in body.chunks(64 * 1024) {
                if socket
                    .write_all(format!("{:x}\r\n", chunk.len()).as_bytes())
                    .await
                    .is_err()
                {
                    break;
                }
                if socket.write_all(chunk).await.is_err() {
                    break;
                }
                if socket.write_all(b"\r\n").await.is_err() {
                    break;
                }
            }
            let _ = socket.write_all(b"0\r\n\r\n").await;
        } else {
            let _ = socket.write_all(&body).await;
        }
        let _ = hold.await;
    });
    (url, release, server)
}

#[tokio::test]
async fn http_exact_capacity_round_trips_through_sdk_and_rejects_both_framings() {
    for kind in ["text", "json", "bytes"] {
        let (url, release, server) =
            response(limits::HTTP_RESPONSE_BYTES, kind == "json", false).await;
        let h = host("const v=await sdk.http.request({url:r.url,responseType:r.kind,timeoutMs:15000});return {length:v.body.length,head:v.body.slice(0,2),tail:v.body.slice(-2)};").await;
        let value = h
            .call_entry("media.resolve", &[json!({"url":url,"kind":kind})])
            .await
            .unwrap();
        let expected = if kind == "bytes" {
            limits::HTTP_RESPONSE_BYTES * 2
        } else if kind == "json" {
            limits::HTTP_RESPONSE_BYTES - 2
        } else {
            limits::HTTP_RESPONSE_BYTES
        };
        assert_eq!(value["length"], expected, "{kind}");
        assert_eq!(value["head"], if kind == "bytes" { "78" } else { "xx" });
        assert_eq!(value["tail"], value["head"]);
        let _ = release.send(());
        server.await.unwrap();
    }
    for chunked in [false, true] {
        let (url, release, server) =
            response(limits::HTTP_RESPONSE_BYTES + 1, false, chunked).await;
        let h = host("try { await sdk.http.request({url:r.url,responseType:'text',timeoutMs:15000}); return 'unexpected success'; } catch(e) {return e.message;}").await;
        let value = h
            .call_entry("media.resolve", &[json!({"url":url})])
            .await
            .unwrap();
        assert_eq!(value, "response exceeds 32 MiB", "chunked={chunked}");
        let _ = release.send(());
        server.await.unwrap();
    }
}

#[tokio::test]
async fn sdk_reports_immutable_policy_and_byte_paths_support_exact_capacity() {
    let h = host("const before=sdk.limits.storageBytes;try{sdk.limits.storageBytes=1}catch(e){};return {limits:sdk.limits,frozen:Object.isFrozen(sdk.limits),unchanged:before===sdk.limits.storageBytes};").await;
    let v = h.call_entry("media.resolve", &[json!({})]).await.unwrap();
    assert_eq!(
        v,
        json!({"limits":{"storageBytes":limits::STORAGE_BYTES,"sourceBytes":limits::PLUGIN_SOURCE_BYTES,"httpResponseBytes":limits::HTTP_RESPONSE_BYTES,"byteOperationBytes":limits::BYTE_OPERATION_BYTES,"memoryBytes":limits::HEAP_BYTES},"frozen":true,"unchanged":true})
    );
    drop(h);
    for operation in [
        "const encoded=sdk.bytes.encode('x'.repeat(n));return sdk.bytes.decode(encoded).length;",
        "const compressed=sdk.bytes.compress('78'.repeat(n));return sdk.bytes.decompress(compressed).length/2;",
    ] {
        let h = host(&format!(
            "const n=sdk.limits.byteOperationBytes;{operation}"
        ))
        .await;
        assert_eq!(
            h.call_entry("media.resolve", &[json!({})]).await.unwrap(),
            limits::BYTE_OPERATION_BYTES
        );
    }
    for operation in [
        "sdk.bytes.encode('x'.repeat(n))",
        "sdk.bytes.decode('78'.repeat(n))",
        "sdk.bytes.compress('78'.repeat(n))",
    ] {
        let h = host(&format!("const n=sdk.limits.byteOperationBytes+1;try{{{operation};return false}}catch(e){{return String(e).includes('exceeds')}}")).await;
        assert_eq!(
            h.call_entry("media.resolve", &[json!({})]).await.unwrap(),
            true,
            "{operation}"
        );
    }
    // A tiny compressed packet expands one byte past the decompression ceiling.
    let mut encoder = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::default());
    std::io::Write::write_all(&mut encoder, &vec![b'x'; limits::BYTE_OPERATION_BYTES + 1]).unwrap();
    let packet = hex::encode(encoder.finish().unwrap());
    let h = host("try{sdk.bytes.decompress(r.packet);return false}catch(e){return String(e).includes('32 MiB')}").await;
    assert_eq!(
        h.call_entry("media.resolve", &[json!({"packet":packet})])
            .await
            .unwrap(),
        true
    );
}
