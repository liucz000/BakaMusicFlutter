use super::*;

#[test]
fn conversion_jobs_preserve_sources_collisions_and_revocation() {
    let rt = tokio::runtime::Runtime::new().unwrap();
    rt.block_on(async {
        let (_gate, owner, lease) = setup();
        let guard = owner.guard(&lease).unwrap();
        let dir = tempfile::tempdir().unwrap();
        let name = "1% Low Battery Girl (feat. ChiliChill)";
        let source = dir.path().join(format!("{name}.m4a"));
        let bytes = include_bytes!("../../../baka-proxy/tests/fixtures/alac/tone16.m4a");
        std::fs::write(&source, bytes).unwrap();
        std::fs::write(
            dir.path().join(format!("{name}.flac")),
            b"existing user file",
        )
        .unwrap();
        let result = command(
            &rt,
            &json!({"operation":"transcode", "taskLease":lease,
                "destination":source, "mode":"auto", "bitrate":"v0"}),
            Some(&guard),
        )
        .unwrap();
        let state = outcome(&rt, &lease, &result["id"]).await;
        assert_eq!(state["state"], "completed");
        assert!(
            state["filePath"]
                .as_str()
                .unwrap()
                .ends_with(&format!("{name} (1).flac"))
        );
        assert_eq!(std::fs::read(&source).unwrap(), bytes);
        assert_eq!(
            std::fs::read(dir.path().join(format!("{name}.flac"))).unwrap(),
            b"existing user file"
        );
        let job = Job {
            snapshot: None,
            lease: lease.clone(),
            guard: guard.clone(),
            cancelled: AtomicBool::new(true),
            received: AtomicU64::new(0),
            total: AtomicU64::new(0),
            result: Mutex::new(None),
        };
        let convert = || {
            convert_file(
                &source,
                baka_proxy::transcode::Mode::Auto,
                baka_proxy::transcode::Mp3Bitrate::V0,
                &job,
            )
        };
        assert!(convert().is_err());
        job.cancelled.store(false, Ordering::Release);
        guard.retire_download_task().unwrap();
        assert!(convert().is_err());
        assert!(!dir.path().join(format!("{name}.mp3")).exists());
        assert_eq!(std::fs::read(&source).unwrap(), bytes);
    });
}
use crate::workspace_download_tasks::Owner;
use baka_plugin_host::workspace_transport::WorkspaceTransport;
fn setup() -> (WorkspaceTransport, Owner, String) {
    let gate = WorkspaceTransport::default();
    let command = |value| gate.command(json!({"version":1,"command":value})).unwrap();
    command(json!({"op":"restore","preferences":null}));
    for transition in [
        json!({"type":"unlock","confirmed":true}),
        json!({"type":"switch","mode":"online"}),
    ] {
        let revision = command(json!({"op":"snapshot"}))["revision"].clone();
        command(json!({"op":"commit","revision":revision,"transition":transition}));
    }
    let permit = command(json!({"op":"permit","capability":"download"}));
    let mut owner = Owner::default();
    let lease=owner.command(&gate,json!({"version":1,"command":{"op":"start","taskId":"audio😀","generation":"0","permit":permit}})).unwrap()["lease"].as_str().unwrap().to_owned();
    (gate, owner, lease)
}
async fn outcome(rt: &tokio::runtime::Runtime, lease: &str, id: &Value) -> Value {
    tokio::time::timeout(Duration::from_secs(5), async {
        loop {
            let state = command(
                rt,
                &json!({"operation":"poll","id":id,"taskLease":lease,"forget":true}),
                None,
            )
            .unwrap();
            if state["state"] != "downloading" {
                return state;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    })
    .await
    .unwrap()
}
#[test]
fn response_integrity_and_formats_preserve_resume_behavior() {
    let mut headers = HeaderMap::new();
    headers.insert("content-type", HeaderValue::from_static("audio/mpeg"));
    headers.insert(
        "content-range",
        HeaderValue::from_static("bytes 500-999/1000"),
    );
    headers.insert("content-length", HeaderValue::from_static("500"));
    let plan = integrity::plan(206, &headers, 500).unwrap();
    assert_eq!(plan.start, 500);
    integrity::complete(&plan, 500, 1000).unwrap();
    assert!(integrity::complete(&plan, 499, 999).is_err());
    assert!(integrity::plan(206, &headers, 499).is_err());
    headers.insert(
        "content-range",
        HeaderValue::from_static("bytes 500-999/9223372036854775808"),
    );
    assert!(integrity::plan(206, &headers, 500).is_err());
    headers.insert(
        "content-range",
        HeaderValue::from_static("bytes 0-18446744073709551615/18446744073709551615"),
    );
    assert!(integrity::plan(206, &headers, 0).is_err());
    assert_eq!(integrity::plan(200, &headers, 500).unwrap().start, 0);
    headers.insert(
        "content-length",
        HeaderValue::from_static("9223372036854775808"),
    );
    assert!(integrity::plan(200, &headers, 0).is_err());
    headers.insert("content-type", HeaderValue::from_static("text/html"));
    assert!(integrity::plan(200, &headers, 0).is_err());
    for (bytes, ext) in [
        (b"ID3\0".as_slice(), "mp3"),
        (b"fLaC", "flac"),
        (b"OggS", "ogg"),
        (b"ADIF", "aac"),
        (b"RIFF1234WAVE", "wav"),
        (b"0000ftyp", "m4a"),
        (&[0xff, 0xf1, 0, 0], "aac"),
        (&[0xff, 0xfb, 0, 0], "mp3"),
    ] {
        assert_eq!(integrity::extension(bytes), Some(ext));
    }
    for name in [
        "1% Low Battery Girl (feat. ChiliChill)",
        "1% Low Battery Girl (feat. ChiliChill) - Sān-Z & HOYO-MiX",
        "Dr. A.B. - Vol. 1",
        "song.demo",
        "song",
    ] {
        let path = Path::new("music.v1").join(name);
        assert_eq!(
            integrity::corrected_path(&path, b"0000ftyp").unwrap(),
            Path::new("music.v1").join(format!("{name}.m4a"))
        );
        assert_eq!(
            integrity::corrected_path(
                &Path::new("music.v1").join(format!("{name}.flac")),
                b"0000ftyp",
            )
            .unwrap(),
            Path::new("music.v1").join(format!("{name}.m4a"))
        );
    }
    let mut id3 = b"ID3\0\0\0\0\0\0\0".to_vec();
    id3.extend_from_slice(b"fLaC");
    assert_eq!(integrity::extension(&id3), Some("flac"));
    assert_eq!(integrity::extension(b"<html>"), None);
    assert_eq!(
        integrity::corrected_path(Path::new("song.mp3"), b"fLaC").unwrap(),
        Path::new("song.flac")
    );
    assert_eq!(
        integrity::corrected_path(Path::new("song.opus"), b"OggS").unwrap(),
        Path::new("song.opus")
    );
    assert_eq!(
        integrity::part_path(Path::new("song.mp3"), "audio😀")
            .unwrap()
            .file_name()
            .unwrap(),
        ".song.mp3.0000000058b10bb9.part"
    );
}
#[test]
fn task_transfer_resumes_redirects_and_publishes_without_clobbering() {
    let rt = tokio::runtime::Runtime::new().unwrap();
    rt.block_on(async {
        let (gate,mut owner,lease)=setup();
        let guard=owner.claim_transfer(&lease).unwrap();
        assert!(owner.claim_mv(&lease).is_err());
        let directory=tempfile::tempdir().unwrap();let destination=directory.path().join("song.mp3");
        let mut bytes=b"fLaC".to_vec();bytes.extend_from_slice(&[8;996]);
        let part=integrity::part_path(&destination,"audio😀").unwrap();std::fs::write(&part,&bytes[..500]).unwrap();
        std::fs::write(directory.path().join("song.flac"),b"original").unwrap();
        let listener=tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();let address=listener.local_addr().unwrap();
        let paths=Arc::new(Mutex::new(Vec::new()));let seen=paths.clone();let payload=bytes[500..].to_vec();
        let app=axum::Router::new().fallback(axum::routing::get(move |uri:axum::http::Uri,headers:HeaderMap| {
            let seen=seen.clone();let payload=payload.clone();async move {
                seen.lock().unwrap().push(uri.path().to_owned());assert_eq!(headers["range"],"bytes=500-");assert_eq!(headers["if-range"],"\"v1\"");assert_eq!(headers["referer"],"https://audio.test/");
                if uri.path()=="/first" { axum::response::Response::builder().status(302).header("location","/body").body(axum::body::Body::empty()).unwrap() }
                else {axum::response::Response::builder().status(206).header("etag","\"v1\"").header("content-type","audio/flac").header("content-range","bytes 500-999/1000").body(axum::body::Body::from(payload)).unwrap()}
            }
        }));
        let (stop,rx)=tokio::sync::oneshot::channel();let server=tokio::spawn(async move {axum::serve(listener,app).with_graceful_shutdown(async {let _=rx.await;}).await.unwrap();});
        // Internally selected original chain remains available in local mode.
        let revision=gate.command(json!({"version":1,"command":{"op":"snapshot"}})).unwrap()["revision"].clone();
        gate.command(json!({"version":1,"command":{"op":"commit","revision":revision,"transition":{"type":"continueTasks","stream":null,"downloads":[guard.current_download().unwrap()]}}})).unwrap();
        seed_manifest_endpoint(&part, &format!("http://{address}/first"), &format!("http://{address}/body"), 1000);
        let started=command(&rt,&json!({"operation":"start","taskLease":lease,"source":{"url":format!("http://{address}/first"),"headers":{"Referer":"https://audio.test/"}},"destination":destination}),Some(&guard)).unwrap();
        let result=outcome(&rt,&lease,&started["id"]).await;assert_eq!(result["state"],"completed","{result}");
        assert_eq!(std::fs::read(result["filePath"].as_str().unwrap()).unwrap(),bytes);assert_eq!(std::fs::read(directory.path().join("song.flac")).unwrap(),b"original");assert!(!part.exists());assert_eq!(*paths.lock().unwrap(),vec!["/first","/body"]);
        stop.send(()).unwrap();server.await.unwrap();
    });
}

#[test]
fn link_denied_fallback_preserves_existing_files_and_resumable_bytes() {
    let directory = tempfile::tempdir().unwrap();
    let part = directory.path().join("song.part");
    let path = directory.path().join("song.flac");
    let denied = || Err(std::io::Error::from(std::io::ErrorKind::PermissionDenied));
    std::fs::write(&part, b"fLaCpayload").unwrap();
    std::fs::write(&path, b"original").unwrap();
    assert_eq!(
        persist_audio_with(&part, &path, denied).unwrap_err().kind(),
        std::io::ErrorKind::AlreadyExists
    );
    assert_eq!(std::fs::read(&path).unwrap(), b"original");
    assert_eq!(std::fs::read(&part).unwrap(), b"fLaCpayload");
    let unavailable = directory.path().join("missing/song.flac");
    assert!(persist_audio_with(&part, &unavailable, denied).is_err());
    assert_eq!(std::fs::read(&part).unwrap(), b"fLaCpayload");
    let published = directory.path().join("song (1).flac");
    persist_audio_with(&part, &published, denied).unwrap();
    assert_eq!(std::fs::read(published).unwrap(), b"fLaCpayload");
    assert!(!part.exists());
}

#[test]
fn response_status_is_actionable_and_416_requires_an_exact_nonempty_partial() {
    let mut headers = HeaderMap::new();
    headers.insert("content-type", HeaderValue::from_static("text/html"));
    headers.insert("content-range", HeaderValue::from_static("bytes */1000"));
    let plan = integrity::plan(416, &headers, 1000).unwrap();
    integrity::complete(&plan, 0, 1000).unwrap();
    assert!(integrity::complete(&plan, 1, 1001).is_err());
    assert!(integrity::plan(416, &headers, 999).is_err());
    assert!(integrity::plan(416, &headers, 0).is_err());
    headers.remove("content-range");
    assert!(integrity::plan(416, &headers, 1000).is_err());
    assert_eq!(
        integrity::plan(403, &headers, 0).err().unwrap(),
        "audio_download_integrity: unexpected response status: HTTP 403"
    );
}

#[test]
fn complete_partial_is_published_on_416_without_consuming_the_error_body() {
    let rt = tokio::runtime::Runtime::new().unwrap();
    rt.block_on(async {
        let (_gate, mut owner, lease) = setup();
        let guard = owner.claim_transfer(&lease).unwrap();
        let directory = tempfile::tempdir().unwrap();
        let destination = directory.path().join("song.mp3");
        let part =
            integrity::part_path(&destination, guard.current_download().unwrap().identity().0)
                .unwrap();
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let app =
            axum::Router::new().fallback(axum::routing::get(|headers: HeaderMap| async move {
                assert_eq!(headers["range"], "bytes=11-");
                axum::response::Response::builder()
                    .status(416)
                    .header("etag", "\"v1\"")
                    .header("content-range", "bytes */11")
                    .header("content-type", "text/html")
                    .body(axum::body::Body::from("<html>range error</html>"))
                    .unwrap()
            }));
        let server = tokio::spawn(async move {
            axum::serve(listener, app).await.unwrap();
        });
        // Valid media is recovered; a matching byte count alone cannot publish HTML.
        for (bytes, expected) in [
            (b"fLaCpayload".as_slice(), "completed"),
            (b"<html>error", "failed"),
        ] {
            receipt::clear(&part).unwrap();
            std::fs::write(&part, bytes).unwrap();
            assert_eq!(std::fs::metadata(&part).unwrap().len(), 11);
            seed_manifest(&part, &format!("http://{address}/audio"), 11);
            let started = command(
                &rt,
                &json!({"operation":"start", "taskLease":lease,
                "source":{"url":format!("http://{address}/audio")}, "destination":destination}),
                Some(&guard),
            )
            .unwrap();
            let result = outcome(&rt, &lease, &started["id"]).await;
            assert_eq!(result["state"], expected, "{result}");
            if expected == "completed" {
                assert_eq!(
                    std::fs::read(result["filePath"].as_str().unwrap()).unwrap(),
                    bytes
                );
                assert!(!part.exists());
            } else {
                assert!(
                    result["error"]
                        .as_str()
                        .unwrap()
                        .contains("unrecognized media signature")
                );
            }
        }
        server.abort();
    });
}

fn seed_manifest(part: &Path, url: &str, total: u64) {
    seed_manifest_endpoint(part, url, url, total);
}
fn seed_manifest_endpoint(part: &Path, url: &str, endpoint: &str, total: u64) {
    let mut headers = HeaderMap::new();
    headers.insert("etag", HeaderValue::from_static("\"v1\""));
    resume::save(
        part,
        "audio😀",
        &resume::identity(&json!({"url":url})),
        &headers,
        endpoint,
        Some(total),
    )
    .unwrap();
}

#[test]
fn resume_http_identity_matrix_preserves_verified_partials() {
    let rt = tokio::runtime::Runtime::new().unwrap();
    rt.block_on(async {
        // All representations deliberately have identical lengths. A reused URL,
        // media signature, and length cannot substitute for a strong validator.
        for (status, etag, seeded, expected, payload) in [
            (206, Some("\"v1\""), true, "completed", b"fLaCnewbody".as_slice()),
            (206, Some("\"v2\""), true, "failed", b"fLaCnewbody".as_slice()),
            (206, None, true, "failed", b"fLaCnewbody".as_slice()),
            (503, None, true, "failed", b"fLaCnewbody".as_slice()),
            (200, Some("\"v2\""), true, "completed", b"fLaCnewbody".as_slice()),
            (200, None, false, "completed", b"fLaCnewbody".as_slice()),
            (416, Some("\"v2\""), true, "failed", b"fLaCnewbody".as_slice()),
            (416, None, false, "failed", b"fLaCnewbody".as_slice()),
        ] {
            let (_gate, mut owner, lease) = setup();
            let guard = owner.claim_transfer(&lease).unwrap();
            let dir = tempfile::tempdir().unwrap();
            let destination = dir.path().join("song.flac");
            let part = integrity::part_path(&destination, "audio😀").unwrap();
            std::fs::write(&part, b"fLaC").unwrap();
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            let url = format!("http://{}/audio", listener.local_addr().unwrap());
            if seeded { seed_manifest(&part, &url, payload.len() as u64); }
            let body = payload.to_vec();
            let app = axum::Router::new().fallback(axum::routing::get(move |headers: HeaderMap| {
                let body = body.clone();
                async move {
                    if seeded {
                        assert_eq!(headers["range"], "bytes=4-");
                        assert_eq!(headers["if-range"], "\"v1\"");
                    } else {
                        assert!(!headers.contains_key("range"));
                        assert!(!headers.contains_key("if-range"));
                    }
                    assert_eq!(headers["accept-encoding"], "identity");
                    let mut response = axum::response::Response::builder().status(status);
                    if let Some(etag) = etag { response = response.header("etag", etag); }
                    if status == 206 { response = response.header("content-range", "bytes 4-10/11"); }
                    if status == 416 { response = response.header("content-range", "bytes */11"); }
                    response.body(axum::body::Body::from(if status == 206 { body[4..].to_vec() } else { body })).unwrap()
                }
            }));
            let server = tokio::spawn(async move { axum::serve(listener, app).await.unwrap(); });
            let started = command(&rt, &json!({"operation":"start", "taskLease":lease,
                "destination":destination, "source":{"url":url,"headers":{"Range":"bytes=999-", "If-Range":"unsafe", "Accept-Encoding":"gzip"}}}), Some(&guard)).unwrap();
            let result = outcome(&rt, &lease, &started["id"]).await;
            assert_eq!(result["state"], expected, "status={status}, etag={etag:?}: {result}");
            if expected == "completed" {
                assert_eq!(std::fs::read(result["filePath"].as_str().unwrap()).unwrap(), payload);
            } else if seeded {
                assert_eq!(std::fs::read(&part).unwrap(), b"fLaC");
                assert!(resume::path(&part).exists());
            }
            if !seeded || status == 200 {
                assert!(std::fs::read_dir(dir.path()).unwrap().any(|entry| entry.unwrap().file_name().to_string_lossy().starts_with(".baka-unverified-")));
            }
            server.abort();
        }
    });
}

#[test]
fn manifests_bind_owner_representation_and_only_strong_etags() {
    let dir = tempfile::tempdir().unwrap();
    let part = dir.path().join("song.part");
    seed_manifest(&part, "https://example.test/audio?token=secret", 11);
    let identity = resume::identity(&json!({"url":"https://example.test/audio?token=secret"}));
    let manifest = resume::load(&part, "audio😀", &identity).unwrap();
    assert!(resume::endpoint_matches(
        &manifest,
        "https://example.test/audio?token=secret"
    ));
    assert!(!resume::endpoint_matches(
        &manifest,
        "https://other.test/audio?token=secret"
    ));
    assert!(resume::load(&part, "other-owner", &identity).is_none());
    assert!(resume::load(&part, "audio😀", "different-representation").is_none());
    assert!(
        !std::fs::read_to_string(resume::path(&part))
            .unwrap()
            .contains("secret")
    );
    for value in ["W/\"v1\"", "v1", "\"bad\"tag\""] {
        let mut headers = HeaderMap::new();
        headers.insert("etag", HeaderValue::from_str(value).unwrap());
        assert!(resume::strong_etag(&headers).is_none());
    }
}
