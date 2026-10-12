//! Offline parity with desktop createLxRequest; no third-party endpoints.
use baka_plugin_host::PluginHost;
use serde_json::{Value, json};
use std::{
    io::{Read, Write},
    net::{TcpListener, TcpStream},
    time::Duration,
};

fn read_request(stream: &mut TcpStream) -> (String, Vec<u8>) {
    stream
        .set_read_timeout(Some(Duration::from_secs(3)))
        .unwrap();
    let mut bytes = Vec::new();
    let mut buffer = [0; 4096];
    loop {
        let n = stream.read(&mut buffer).unwrap();
        assert!(n > 0, "connection closed before request");
        bytes.extend_from_slice(&buffer[..n]);
        if let Some(end) = bytes.windows(4).position(|v| v == b"\r\n\r\n") {
            let headers = String::from_utf8(bytes[..end].to_vec()).unwrap();
            let length: usize = headers
                .lines()
                .find_map(|line| {
                    line.to_lowercase()
                        .strip_prefix("content-length:")
                        .map(|v| v.trim().parse().unwrap())
                })
                .unwrap_or(0);
            if bytes.len() >= end + 4 + length {
                return (headers, bytes[end + 4..end + 4 + length].to_vec());
            }
        }
    }
}

async fn host(source: &str) -> PluginHost {
    let host = PluginHost::new("lx-http-fixture").await.unwrap();
    host.load_script_with_prelude(
        source,
        &format!(
            "const __pluginCode = ''; const __pluginName = 'Fixture';\n{}\n{}",
            include_str!("../src/lx_adapter.js"),
            include_str!("../src/lx_runtime.js")
        ),
    )
    .await
    .unwrap();
    host
}

async fn roundtrip(
    status: &str,
    content_type: &str,
    body: &[u8],
    options: &str,
) -> (Value, String, Vec<u8>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let url = format!("http://{}/request", listener.local_addr().unwrap());
    let response = [format!("HTTP/1.1 {status}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len()).into_bytes(), body.to_vec()].concat();
    let server = std::thread::spawn(move || {
        let (mut stream, _) = listener.accept().unwrap();
        let request = read_request(&mut stream);
        stream.write_all(&response).unwrap();
        stream.flush().unwrap();
        let _ = stream.read(&mut [0]);
        request
    });
    let host = host(&format!(r#"module.exports = {{run: () => new Promise((resolve,reject) => {{
        lx.request({}, {}, (error, response, body) => {{
            if (error) return reject(error);
            resolve({{status:response.statusCode, message:response.statusMessage, bytes:response.bytes,
                raw:response.raw.toString('hex'), body:Buffer.isBuffer(body) ? body.toString('hex') : body,
                binary:Buffer.isBuffer(body), same:response.body === body}});
        }});
    }})}}"#, json!(url), options)).await;
    let result = tokio::time::timeout(Duration::from_secs(5), host.call_entry("run", &[]))
        .await
        .unwrap()
        .unwrap();
    let (headers, request_body) = server.join().unwrap();
    (result, headers, request_body)
}

#[tokio::test]
async fn http_errors_are_responses_and_raw_bytes_are_preserved() {
    let body = " {\"message\":\"音源忙\"}\n";
    let (result, headers, _) =
        roundtrip("429 Too Many Requests", "text/plain", body.as_bytes(), "{}").await;
    assert_eq!(
        result,
        json!({"status":429,"message":"Too Many Requests","bytes":body.len(),
        "raw":hex::encode(body),"body":{"message":"音源忙"},"binary":false,"same":true})
    );
    assert!(headers.contains("Mozilla/5.0 BakaMusic LX Compatibility/2.0"));
    for body in ["{broken json", "true", "42", "null", "\"text\""] {
        let (result, _, _) = roundtrip("200 OK", "application/json", body.as_bytes(), "{}").await;
        let expected: Value = serde_json::from_str(body).unwrap_or(json!(body));
        assert_eq!(result["body"], expected);
    }
}

#[tokio::test]
async fn binary_request_and_response_are_byte_exact() {
    let bytes = [0, 1, 127, 128, 255];
    let (result, _, body) = roundtrip(
        "503 Service Unavailable",
        "application/octet-stream",
        &bytes,
        "{method:'POST',binary:true,body:lx.utils.buffer.from([0,1,127,128,255])}",
    )
    .await;
    assert_eq!(body, bytes);
    assert_eq!(result["raw"], hex::encode(bytes));
    assert_eq!(result["body"], hex::encode(bytes));
    assert_eq!(result["binary"], true);
}

#[tokio::test]
async fn forms_match_desktop_string_coercion_and_precedence() {
    let (_, headers, body) = roundtrip("200 OK", "text/plain", b"ok",
        "{method:'post',body:'ignored',formData:{ignored:1},form:{text:'a b+中',list:[1,2],nil:null,flag:true}}").await;
    assert!(headers.contains("application/x-www-form-urlencoded"));
    assert_eq!(
        String::from_utf8(body).unwrap(),
        "text=a+b%2B%E4%B8%AD&list=1%2C2&nil=null&flag=true"
    );
    let (_, headers, body) = roundtrip("200 OK", "text/plain", b"ok",
        "{method:'post',headers:{'Content-Type':'multipart/form-data'},formData:{name:'中文',list:[1,2]}}").await;
    let content_type = headers
        .lines()
        .find(|line| line.to_ascii_lowercase().starts_with("content-type:"))
        .unwrap_or_else(|| panic!("missing content type: {headers}"));
    let boundary = content_type.split("boundary=").nth(1).unwrap();
    let body = String::from_utf8(body).unwrap();
    assert!(body.starts_with(&format!("--{boundary}\r\n")));
    assert!(body.ends_with(&format!("--{boundary}--\r\n")));
    assert!(body.contains("name=\"name\"\r\n\r\n中文\r\n"));
    assert!(body.contains("name=\"list\"\r\n\r\n1,2\r\n"));
}

#[tokio::test]
async fn validation_and_immediate_cancellation_are_synchronous_and_isolated() {
    let host = host(r#"module.exports = {
        validate: () => {
            const cases = [
                ['file:///tmp/no',{}], ['http://',{}], ['https://example.test',{method:'g'}],
                ['https://example.test',{headers:[]}], ['https://example.test',{headers:{a:null}}],
                ['https://example.test',{headers:{a:'x\r\ny'}}]
            ];
            return cases.map(([url,options]) => {try {lx.request(url,options,()=>{});return false;} catch (_) {return true;}});
        },
        cancel: () => new Promise(resolve => {
            let calls = 0;
            const cancel = lx.request('http://127.0.0.1:1',{},(e,r,b) => {
                resolve({message:e.message,code:e.code,response:r,body:b,calls:++calls});
            });
            cancel(); cancel();
        })
    }"#).await;
    assert_eq!(
        host.call_entry("validate", &[]).await.unwrap(),
        json!([true, true, true, true, true, true])
    );
    assert_eq!(
        host.call_entry("cancel", &[]).await.unwrap(),
        json!({"message":"canceled","code":"ERR_CANCELED","response":null,"body":null,"calls":1})
    );
}

#[tokio::test]
async fn cancellation_drops_an_in_flight_socket_and_completes_callback_once() {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let url = format!("http://{}/slow", listener.local_addr().unwrap());
    let (started, received) = std::sync::mpsc::channel();
    let server = std::thread::spawn(move || {
        let (mut stream, _) = listener.accept().unwrap();
        read_request(&mut stream);
        started.send(()).unwrap();
        let mut byte = [0];
        match stream.read(&mut byte) {
            Ok(0) => (),
            Err(error)
                if matches!(
                    error.kind(),
                    std::io::ErrorKind::ConnectionReset | std::io::ErrorKind::ConnectionAborted
                ) =>
            {
                ()
            }
            other => panic!("cancel retained the socket: {other:?}"),
        }
    });
    let host = host(&format!(
        r#"module.exports = {{
        run: () => new Promise(resolve => {{
            globalThis.cancelRequest = lx.request({},{{}},(e,r,b) => resolve([e.code,r,b]));
        }}), cancel: () => cancelRequest()
    }}"#,
        json!(url)
    ))
    .await;
    let call = host.call_entry("run", &[]);
    let cancel = async {
        tokio::task::spawn_blocking(move || received.recv_timeout(Duration::from_secs(3)).unwrap())
            .await
            .unwrap();
        host.call_entry("cancel", &[]).await.unwrap();
    };
    let (result, ()) =
        tokio::time::timeout(Duration::from_secs(5), async { tokio::join!(call, cancel) })
            .await
            .unwrap();
    assert_eq!(result.unwrap(), json!(["ERR_CANCELED", null, null]));
    tokio::task::spawn_blocking(move || server.join().unwrap())
        .await
        .unwrap();
}
