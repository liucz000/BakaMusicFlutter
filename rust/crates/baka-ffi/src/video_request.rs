//! MV plugin contract and metadata processing. No video decoding takes place here.
use std::time::Duration;

use baka_core::workspace::NetworkCapability;
use baka_plugin_host::{PluginHost, workspace_transport::WorkspaceTransport};
use reqwest::{Url, header};
use serde_json::{Value, json};

fn video_url(value: &Value) -> Option<String> {
    let mut url = Url::parse(value.as_str()?.trim()).ok()?;
    if !matches!(url.scheme(), "http" | "https") || url.host_str().is_none() {
        return None;
    }
    let host = url.host_str()?.to_ascii_lowercase();
    if url.scheme() == "https"
        && ["fsmvpc.kugou.com", "fsmvpc.tx.kugou.com"]
            .iter()
            .any(|suffix| host == *suffix || host.ends_with(&format!(".{suffix}")))
    {
        url.set_scheme("http").ok()?;
    }
    Some(url.to_string())
}

fn size_text(value: &Value) -> String {
    if let Some(bytes) = value
        .as_f64()
        .or_else(|| value.as_str()?.trim().parse().ok())
    {
        if !bytes.is_finite() || bytes <= 0.0 {
            return String::new();
        }
        let units = ["B", "KB", "MB", "GB", "TB"];
        let mut n = bytes;
        let mut i = 0;
        while n >= 1024.0 && i < units.len() - 1 {
            n /= 1024.0;
            i += 1;
        }
        return if i == 0 {
            format!("{n:.0} B")
        } else {
            format!("{n:.1} {}", units[i])
        };
    }
    value.as_str().unwrap_or_default().trim().to_owned()
}

fn height(option: &Value) -> u64 {
    if let Some(h) = option["height"].as_u64() {
        return h;
    }
    let key = option["key"].as_str().unwrap_or_default().to_lowercase();
    if key.contains("8k") {
        return 4320;
    }
    if key.contains("4k") {
        return 2160;
    }
    key.split(|c: char| !c.is_ascii_digit())
        .filter_map(|n| n.parse().ok())
        .next()
        .unwrap_or(0)
}

fn normalize(mut source: Value, requested: &str, declared: &[Value]) -> Result<Value, String> {
    if !source.is_object() {
        return Err("MV source unavailable".into());
    }
    source["url"] = json!(video_url(&source["url"]).ok_or("MV source has no HTTP(S) URL")?);
    let mut headers = serde_json::Map::new();
    if let Some(map) = source["headers"].as_object() {
        for (name, value) in map {
            if let Some(text) = value.as_str() {
                if header::HeaderName::from_bytes(name.as_bytes()).is_ok()
                    && header::HeaderValue::from_str(text).is_ok()
                {
                    headers.insert(name.to_ascii_lowercase(), json!(text));
                }
            }
        }
    }
    if let Some(ua) = source["userAgent"].as_str().filter(|s| !s.is_empty()) {
        if header::HeaderValue::from_str(ua).is_ok() {
            headers.entry("user-agent".to_owned()).or_insert(json!(ua));
        }
    }
    source["headers"] = Value::Object(headers);
    let mut backups = Vec::new();
    if let Some(urls) = source["backupUrls"].as_array() {
        for value in urls {
            if let Some(url) = video_url(value) {
                if url != source["url"].as_str().unwrap() && !backups.contains(&url) {
                    backups.push(url);
                }
            }
        }
    }
    source["backupUrls"] = json!(backups);
    let actual = source["videoQuality"]
        .as_str()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or(requested)
        .to_owned();
    // Some plugins return a display label instead of the selectable key.
    // Resolve only unambiguous labels; never synthesize a duplicate option.
    let matches: Vec<&Value> = source["availableVideoQualities"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|v| v["label"].as_str() == Some(actual.as_str()))
        .collect();
    let actual = if source["availableVideoQualities"]
        .as_array()
        .into_iter()
        .flatten()
        .any(|v| v["key"].as_str() == Some(actual.as_str()))
    {
        actual
    } else if matches.len() == 1 {
        matches[0]["key"].as_str().unwrap_or(&actual).to_owned()
    } else {
        actual
    };
    source["videoQuality"] = json!(actual);
    source["sizeText"] = json!(size_text(&source["size"]));
    let mut choices: Vec<Value> = Vec::new();
    // Explicit per-video availability takes precedence over platform capabilities.
    let available = source["availableVideoQualities"]
        .as_array()
        .filter(|v| !v.is_empty());
    let candidates = available.map(Vec::as_slice).unwrap_or(declared);
    for item in candidates {
        let mut item = if item.is_string() {
            json!({"key": item})
        } else {
            item.clone()
        };
        let Some(key) = item["key"]
            .as_str()
            .filter(|s| !s.trim().is_empty())
            .map(str::to_owned)
        else {
            continue;
        };
        if choices.iter().any(|v| v["key"] == key) {
            continue;
        }
        if !item["label"].is_string() {
            item["label"] = json!(key);
        }
        if key == actual && size_text(&item["size"]).is_empty() {
            item["size"] = source["size"].clone();
        }
        item["sizeText"] = json!(size_text(&item["size"]));
        choices.push(item);
    }
    if !choices.iter().any(|v| v["key"] == actual) {
        choices.push(json!({"key":actual,"label":actual,"size":source["size"],"sizeText":source["sizeText"],"height":source["height"]}));
    }
    choices.sort_by_key(|v| std::cmp::Reverse(height(v)));
    source["availableVideoQualities"] = json!(choices);
    Ok(source)
}

pub async fn resolve(host: &PluginHost, args: &[Value]) -> Result<Value, String> {
    let track = args
        .first()
        .filter(|v| v.is_object())
        .ok_or("missing MV track")?;
    let declared = host
        .eval_json("module.exports.supportedVideoQualities || []")
        .await
        .map_err(|e| e.to_string())?;
    let declared = declared.as_array().map(Vec::as_slice).unwrap_or(&[]);
    let preferred = declared
        .iter()
        .filter_map(Value::as_str)
        .max_by_key(|key| height(&json!({"key":key})));
    let requested = args
        .get(1)
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .or_else(|| track["videoQuality"].as_str().filter(|s| !s.is_empty()))
        .or(preferred)
        .unwrap_or("1080p");
    let result = tokio::time::timeout(
        Duration::from_secs(25),
        host.call_entry("getMvSource", &[track.clone(), json!(requested)]),
    )
    .await
    .map_err(|_| "MV source request timed out".to_owned())?
    .map_err(|e| e.to_string())?;
    normalize(result, requested, declared)
}

/// Bilibili's DASH fallback returns a video-only m4s. Resolve the companion
/// audio through the same plugin contract rather than producing a silent file.
pub async fn resolve_download(host: &PluginHost, args: &[Value]) -> Result<Value, String> {
    let mut source = resolve(host, args).await?;
    let separate = Url::parse(source["url"].as_str().unwrap_or(""))
        .ok()
        .is_some_and(|u| u.path().to_ascii_lowercase().ends_with(".m4s"));
    if separate && !source["audioSource"].is_object() {
        let mut audio = tokio::time::timeout(
            Duration::from_secs(15),
            host.call_entry("getMediaSource", &[args[0].clone(), json!("320k")]),
        )
        .await
        .map_err(|_| "MV audio source timed out")?
        .map_err(|e| e.to_string())?;
        if !audio["backupUrls"].is_array() {
            audio["backupUrls"] = audio["backupUrl"].clone();
        }
        let audio = normalize(audio, "320k", &[])?;
        source["audioSource"] = audio;
    }
    Ok(source)
}

/// Some plugins (WY/KW/Migu) only report the selected format. Probe their
/// declared keys, but expose only actual returned choices, never guessed tiers.
pub async fn discover(host: &PluginHost, args: &[Value]) -> Result<Value, String> {
    let track = args
        .first()
        .filter(|v| v.is_object())
        .ok_or("missing MV track")?;
    let initial = args.get(1).ok_or("missing MV source")?;
    let mut choices = initial["availableVideoQualities"]
        .as_array()
        .cloned()
        .unwrap_or_default();
    let declared = host
        .eval_json("module.exports.supportedVideoQualities || []")
        .await
        .map_err(|e| e.to_string())?;
    let deadline = tokio::time::Instant::now() + Duration::from_secs(30);
    for key in declared
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .take(16)
    {
        if choices.iter().any(|v| v["key"] == key) {
            continue;
        }
        let Some(remaining) = deadline.checked_duration_since(tokio::time::Instant::now()) else {
            break;
        };
        if let Ok(Ok(source)) = tokio::time::timeout(
            remaining.min(Duration::from_secs(8)),
            resolve(host, &[track.clone(), json!(key)]),
        )
        .await
        {
            for choice in source["availableVideoQualities"]
                .as_array()
                .into_iter()
                .flatten()
            {
                if !choices.iter().any(|v| v["key"] == choice["key"]) {
                    choices.push(choice.clone());
                }
            }
        }
    }
    choices.sort_by_key(|v| std::cmp::Reverse(height(v)));
    Ok(json!(choices))
}

fn is_stream(url: &str, mime: &str) -> bool {
    let path = Url::parse(url)
        .map(|v| v.path().to_lowercase())
        .unwrap_or_default();
    path.ends_with(".m3u8")
        || path.ends_with(".mpd")
        || mime.to_lowercase().contains("mpegurl")
        || mime.to_lowercase().contains("dash+xml")
}

fn response_size(response: &reqwest::Response, ranged: bool) -> Option<u64> {
    if !response.status().is_success() {
        return None;
    }
    if response.status() == reqwest::StatusCode::PARTIAL_CONTENT {
        // Content-Length on a range response is only the fragment, not the file.
        return response
            .headers()
            .get(header::CONTENT_RANGE)?
            .to_str()
            .ok()?
            .rsplit_once('/')?
            .1
            .parse::<u64>()
            .ok()
            .filter(|v| *v > 0);
    }
    if ranged && response.status() != reqwest::StatusCode::OK {
        return None;
    }
    response
        .headers()
        .get(header::CONTENT_LENGTH)?
        .to_str()
        .ok()?
        .parse::<u64>()
        .ok()
        .filter(|v| *v > 0)
}

pub async fn probe_size(args: &[Value], workspace: &WorkspaceTransport) -> Result<Value, String> {
    let source = args.first().ok_or("missing MV source")?;
    let size = size_text(&source["size"]);
    if !size.is_empty() {
        return Ok(json!({"sizeText":size,"state":"known"}));
    }
    let url = video_url(&source["url"]).ok_or("invalid MV URL")?;
    if is_stream(&url, source["mimeType"].as_str().unwrap_or_default()) {
        return Ok(json!({"sizeText":"","state":"stream"}));
    }
    workspace
        .run(
            NetworkCapability::Stream,
            probe_size_transport(source, &url, workspace),
        )
        .await
}

async fn probe_size_transport(
    source: &Value,
    url: &str,
    workspace: &WorkspaceTransport,
) -> Result<Value, String> {
    let mut headers = header::HeaderMap::new();
    if let Some(map) = source["headers"].as_object() {
        for (name, value) in map {
            if let (Ok(name), Some(value)) = (
                header::HeaderName::from_bytes(name.as_bytes()),
                value.as_str(),
            ) {
                if let Ok(value) = header::HeaderValue::from_str(value) {
                    headers.insert(name, value);
                }
            }
        }
    }
    headers.insert(
        header::ACCEPT_ENCODING,
        header::HeaderValue::from_static("identity"),
    );
    let policy = workspace.clone();
    let client = baka_plugin_host::http_client_builder()
        .redirect(reqwest::redirect::Policy::custom(move |attempt| {
            if !policy.allowed() {
                attempt.error("workspace_network_disabled")
            } else if attempt.previous().len() >= 10 {
                attempt.error("too many redirects")
            } else {
                attempt.follow()
            }
        }))
        .timeout(Duration::from_secs(5))
        .default_headers(headers)
        .build()
        .map_err(|e| e.to_string())?;
    for ranged in [false, true] {
        if !workspace.allowed() {
            return Err("workspace_network_disabled".into());
        }
        let request = if ranged {
            client.get(url).header(header::RANGE, "bytes=0-0")
        } else {
            client.head(url)
        };
        if let Ok(response) = request.send().await {
            let mime = response
                .headers()
                .get(header::CONTENT_TYPE)
                .and_then(|v| v.to_str().ok())
                .unwrap_or("");
            if response.status().is_success() && is_stream(response.url().as_str(), mime) {
                return Ok(json!({"sizeText":"","state":"stream"}));
            }
            if let Some(bytes) = response_size(&response, ranged) {
                if !mime.starts_with("text/") && !mime.contains("json") {
                    return Ok(json!({"sizeText":size_text(&json!(bytes)),"state":"known"}));
                }
            }
            // Drop the response without downloading the video body.
        }
    }
    Ok(json!({"sizeText":"","state":"unknown"}))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn command(gate: &WorkspaceTransport, command: Value) -> Value {
        gate.command(json!({"version":1,"command":command}))
            .unwrap()
    }

    fn switch(gate: &WorkspaceTransport, mode: &str) {
        let revision = command(gate, json!({"op":"snapshot"}))["revision"].clone();
        command(
            gate,
            json!({"op":"commit","revision":revision,
            "transition":{"type":"switch","mode":mode}}),
        );
    }

    fn online() -> WorkspaceTransport {
        let gate = WorkspaceTransport::default();
        command(&gate, json!({"op":"restore","preferences":null}));
        let revision = command(&gate, json!({"op":"snapshot"}))["revision"].clone();
        command(
            &gate,
            json!({"op":"commit","revision":revision,
            "transition":{"type":"unlock","confirmed":true}}),
        );
        switch(&gate, "online");
        gate
    }

    #[tokio::test]
    async fn workspace_blocks_probe_but_preserves_network_free_metadata() {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}/video", listener.local_addr().unwrap());
        let gate = WorkspaceTransport::default();
        command(&gate, json!({"op":"snapshot"}));
        for restored in [false, true] {
            if restored {
                command(&gate, json!({"op":"restore","preferences":null}));
            }
            assert_eq!(
                probe_size(&[json!({"url":url})], &gate).await.unwrap_err(),
                "workspace_network_disabled"
            );
            assert_eq!(
                probe_size(&[json!({"size":1024})], &gate).await.unwrap()["state"],
                "known"
            );
            assert_eq!(
                probe_size(&[json!({"url":format!("{url}.m3u8")})], &gate)
                    .await
                    .unwrap()["state"],
                "stream"
            );
        }
        assert!(
            tokio::time::timeout(Duration::from_millis(50), listener.accept())
                .await
                .is_err()
        );
    }

    #[tokio::test]
    async fn workspace_cancels_hanging_probe_without_fallback_or_epoch_revival() {
        use tokio::io::AsyncReadExt;
        for fault in [false, true] {
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            let args = [json!({"url":format!("http://{}/video", listener.local_addr().unwrap())})];
            let gate = online();
            let probe = probe_size(&args, &gate);
            tokio::pin!(probe);
            let mut socket = tokio::select! {
                result = &mut probe => panic!("probe completed before request: {result:?}"),
                connection = listener.accept() => connection.unwrap().0,
            };
            let mut bytes = [0; 2048];
            tokio::select! {
                result = &mut probe => panic!("probe completed before headers: {result:?}"),
                read = socket.read(&mut bytes) => assert!(read.unwrap() > 0),
            }
            if fault {
                command(&gate, json!({"op":"fault"}));
            } else {
                switch(&gate, "local");
                switch(&gate, "online");
            }
            assert_eq!(
                tokio::time::timeout(Duration::from_secs(1), &mut probe)
                    .await
                    .unwrap()
                    .unwrap_err(),
                "workspace_request_cancelled"
            );
            assert!(
                tokio::time::timeout(Duration::from_millis(50), listener.accept())
                    .await
                    .is_err()
            );
        }
    }

    #[tokio::test]
    async fn workspace_online_probe_follows_redirect_and_range_fallback() {
        use axum::{
            Router,
            body::Body,
            http::{Request, Response, StatusCode},
        };
        use std::sync::{Arc, Mutex};
        let requests = Arc::new(Mutex::new(Vec::new()));
        let seen = requests.clone();
        let app = Router::new().fallback(move |request: Request<Body>| {
            let seen = seen.clone();
            async move {
                let method = request.method().as_str();
                let path = request.uri().path();
                seen.lock().unwrap().push(format!("{method} {path}"));
                match (method, path) {
                    ("HEAD", "/video") => Response::builder()
                        .status(StatusCode::FOUND)
                        .header("location", "/target")
                        .body(Body::empty())
                        .unwrap(),
                    ("HEAD", "/target") => Response::builder()
                        .status(StatusCode::METHOD_NOT_ALLOWED)
                        .body(Body::empty())
                        .unwrap(),
                    ("GET", "/video") => {
                        assert_eq!(request.headers()["range"], "bytes=0-0");
                        Response::builder()
                            .status(StatusCode::PARTIAL_CONTENT)
                            .header("content-type", "video/mp4")
                            .header("content-range", "bytes 0-0/2048")
                            .header("content-length", "1")
                            .body(Body::from("x"))
                            .unwrap()
                    }
                    _ => panic!("unexpected request: {method} {path}"),
                }
            }
        });
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}/video", listener.local_addr().unwrap());
        let (stop, stopped) = tokio::sync::oneshot::channel();
        let server = tokio::spawn(async move {
            axum::serve(listener, app)
                .with_graceful_shutdown(async {
                    let _ = stopped.await;
                })
                .await
                .unwrap();
        });
        let gate = online();
        let result = tokio::time::timeout(
            Duration::from_secs(3),
            probe_size(&[json!({"url":url})], &gate),
        )
        .await;
        stop.send(()).unwrap();
        tokio::time::timeout(Duration::from_secs(3), server)
            .await
            .unwrap()
            .unwrap();
        assert_eq!(
            result.unwrap().unwrap(),
            json!({"sizeText":"2.0 KB","state":"known"})
        );
        assert_eq!(
            *requests.lock().unwrap(),
            ["HEAD /video", "HEAD /target", "GET /video"]
        );
    }

    #[test]
    fn seven_real_plugin_contract_fixtures_normalize_without_duplicate_keys() {
        let fixtures: Value = serde_json::from_str(include_str!(
            "../../../../test/fixtures/mv/plugin_sources.json"
        ))
        .unwrap();
        assert_eq!(fixtures.as_array().unwrap().len(), 7);
        for fixture in fixtures.as_array().unwrap() {
            let source = normalize(
                fixture["source"].clone(),
                "1080p",
                fixture["declared"].as_array().unwrap(),
            )
            .unwrap();
            let choices = source["availableVideoQualities"].as_array().unwrap();
            let keys: std::collections::HashSet<_> =
                choices.iter().map(|v| v["key"].as_str().unwrap()).collect();
            assert_eq!(keys.len(), choices.len(), "{}", fixture["plugin"]);
            assert!(keys.contains(source["videoQuality"].as_str().unwrap()));
            assert_eq!(source["headers"]["referer"], "https://mv.test/");
        }
    }

    #[tokio::test]
    async fn discover_selected_only_plugins_exposes_actual_tiers_not_fallback_aliases() {
        let host = PluginHost::new("mv-discover").await.unwrap();
        host.load_script("module.exports={supportedVideoQualities:['480p','720p','1080p','4k'],getMvSource:async(t,q)=>{let k=q==='4k'?'1080p':q;return {url:'https://video.test/a',videoQuality:k,availableVideoQualities:[{key:k}]}}}").await.unwrap();
        let track = json!({"id":42});
        let initial = resolve(&host, &[track.clone(), json!("1080p")])
            .await
            .unwrap();
        let choices = discover(&host, &[track, initial]).await.unwrap();
        assert_eq!(choices.as_array().unwrap().len(), 3);
        assert!(choices.as_array().unwrap().iter().all(|v| v["key"] != "4k"));
    }

    #[test]
    fn display_quality_resolves_to_selectable_key_without_duplicate() {
        let source = normalize(json!({"url":"https://video.test/a", "videoQuality":"4K 超清", "availableVideoQualities":[{"key":"4k","label":"4K 超清"},{"key":"1080p_hfr","label":"1080P 高帧率"},{"key":"1080p","label":"蓝光1080P"}]}), "4k", &[]).unwrap();
        assert_eq!(source["videoQuality"], "4k");
        assert_eq!(
            source["availableVideoQualities"].as_array().unwrap().len(),
            3
        );
    }

    #[test]
    fn qq_eight_profiles_keep_identity_size_and_distinct_hfr() {
        let options = json!([
            {"key":"dolby_vision","label":"杜比视界&杜比全景声","height":1080,"size":"419.52 MB"},
            {"key":"4k_hfr","label":"臻品视听","height":2160,"size":"73.36 MB"},
            {"key":"4k","label":"4K 超清","height":2160,"size":"55.24 MB"},
            {"key":"1080p_hfr","label":"1080P 高帧率","height":1080,"size":"35.85 MB"},
            {"key":"1080p","label":"蓝光1080P","height":1080,"size":"79.38 MB"},
            {"key":"720p","label":"超清720P","height":720,"size":"53.13 MB"},
            {"key":"480p","label":"高清 480P","height":480,"size":"27.09 MB"},
            {"key":"360p","label":"标清 360P","height":360,"size":"13.38 MB"}
        ]);
        for option in options.as_array().unwrap() {
            for actual in [&option["label"], &option["key"]] {
                let result = normalize(
                    json!({"url":"https://video.test/mv", "videoQuality":actual,
                    "size":option["size"], "availableVideoQualities":options}),
                    "4k",
                    &[],
                )
                .unwrap();
                assert_eq!(result["videoQuality"], option["key"]);
                let choices = result["availableVideoQualities"].as_array().unwrap();
                assert_eq!(choices.len(), 8);
                let selected = choices.iter().find(|v| v["key"] == option["key"]).unwrap();
                assert_eq!(selected["sizeText"], option["size"]);
            }
        }
    }

    #[test]
    fn normalizes_actual_quality_headers_sizes_and_signed_cdn() {
        let source = normalize(json!({"url":"https://a.fsmvpc.tx.kugou.com/a?sign=x", "videoQuality":"720p", "size":"10485760", "userAgent":"MV-UA", "headers":{"Referer":"https://example.test/"}, "backupUrls":["file:///secret","https://backup.test/a","https://backup.test/a"], "availableVideoQualities":[{"key":"720p"},{"key":"720p"},{"key":"480p","size":"5 MB"}]}), "1080p", &[json!("4k")]).unwrap();
        assert_eq!(source["url"], "http://a.fsmvpc.tx.kugou.com/a?sign=x");
        assert_eq!(source["headers"]["user-agent"], "MV-UA");
        assert_eq!(source["headers"]["referer"], "https://example.test/");
        assert_eq!(
            source["availableVideoQualities"].as_array().unwrap().len(),
            2
        );
        assert_eq!(source["availableVideoQualities"][0]["key"], "720p");
        assert_eq!(source["sizeText"], "10.0 MB");
        assert_eq!(source["backupUrls"].as_array().unwrap().len(), 1);
        assert!(normalize(json!({"url":"javascript:bad"}), "1080p", &[]).is_err());
        assert_eq!(
            video_url(&json!("https://fsmvpc.kugou.com.evil.test/a")).unwrap(),
            "https://fsmvpc.kugou.com.evil.test/a"
        );
    }

    #[tokio::test]
    async fn plugin_keeps_numeric_identity_and_private_fields() {
        let host = PluginHost::new("mv-fixture").await.unwrap();
        host.load_script("module.exports={supportedVideoQualities:['480p','1080p'],getMvSource:async(t,q)=>{if(t.id!==42||t.mvHash!=='secret'||q!=='480p')throw Error('contract');return {url:'https://video.test/a',videoQuality:q}}}").await.unwrap();
        let source = resolve(&host, &[json!({"id":42,"mvHash":"secret"}), json!("480p")])
            .await
            .unwrap();
        assert_eq!(source["videoQuality"], "480p");
        assert_eq!(source["availableVideoQualities"][0]["key"], "1080p");
        assert_eq!(
            probe_size(
                &[json!({"url":"https://video.test/list.m3u8"})],
                &WorkspaceTransport::default()
            )
            .await
            .unwrap()["state"],
            "stream"
        );
    }
}
