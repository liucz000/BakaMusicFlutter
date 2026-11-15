use super::*;
use crate::workspace_download_tasks::Owner;
use tokio::io::AsyncWriteExt;
fn policy(gate: &WorkspaceTransport, input: Value) -> Value {
    gate.command(json!({"version":1,"command":input})).unwrap()
}
fn switch(gate: &WorkspaceTransport, transition: Value) {
    let revision = policy(gate, json!({"op":"snapshot"}))["revision"].clone();
    policy(
        gate,
        json!({"op":"commit","revision":revision,"transition":transition}),
    );
}
fn setup() -> (WorkspaceTransport, Owner, String) {
    let gate = WorkspaceTransport::default();
    policy(&gate, json!({"op":"restore","preferences":null}));
    switch(&gate, json!({"type":"unlock","confirmed":true}));
    switch(&gate, json!({"type":"switch","mode":"online"}));
    let permit = policy(&gate, json!({"op":"permit","capability":"download"}));
    let mut owner = Owner::default();
    let task=owner.command(&gate,json!({"version":1,"command":{"op":"start","taskId":"mv-task","generation":"0","permit":permit}})).unwrap();
    (gate, owner, task["lease"].as_str().unwrap().into())
}
fn media(hls: bool) -> Vec<u8> {
    if hls {
        let mut ts = vec![0; 564];
        ts[0] = 0x47;
        ts[188] = 0x47;
        ts[376] = 0x47;
        return ts;
    }
    let mut bytes = Vec::new();
    for (name, data) in [
        (b"ftyp", b"isom0000".as_slice()),
        (b"moov", b"fixture".as_slice()),
        (b"mdat", b"video".as_slice()),
    ] {
        bytes.extend_from_slice(&(8 + data.len() as u32).to_be_bytes());
        bytes.extend_from_slice(name);
        bytes.extend_from_slice(data);
    }
    bytes
}
async fn outcome(rt: &tokio::runtime::Runtime, gate: &WorkspaceTransport, id: &Value) -> Value {
    tokio::time::timeout(Duration::from_secs(5), async {
        loop {
            let state = command(
                rt,
                gate,
                &[json!({"operation":"poll","id":id,"forget":true})],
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
fn selected_task_transfers_redirect_and_hls_children_in_local_without_general_admission() {
    let rt = tokio::runtime::Runtime::new().unwrap();
    rt.block_on(async {
        for kind in ["direct","redirect","hls"] {
            let (gate,mut owner,lease)=setup();
            let root=owner.guard(&lease).unwrap();
            switch(&gate,json!({"type":"continueTasks","stream":null,"downloads":[root.current_download().unwrap()]}));
            assert!(!gate.allowed());
            let listener=tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            let address=listener.local_addr().unwrap();
            let expected = media(kind == "hls");
            let payload = expected.clone();
            let paths = Arc::new(Mutex::new(Vec::new()));
            let seen = paths.clone();
            let app = axum::Router::new().route("/{path}", axum::routing::get(move |axum::extract::Path(path): axum::extract::Path<String>| {
                let payload = payload.clone(); let seen = seen.clone();
                async move {
                    seen.lock().unwrap().push(path.clone());
                    if kind == "redirect" && path == "first.mp4" {
                        axum::response::Response::builder().status(302).header("location", "/next.mp4")
                            .body(axum::body::Body::empty()).unwrap()
                    } else {
                        let body = if kind == "hls" && path == "index.m3u8" {
                            b"#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXTINF:1,\n/segment.ts\n#EXT-X-ENDLIST\n".to_vec()
                        } else { payload };
                        axum::response::Response::builder().body(axum::body::Body::from(body)).unwrap()
                    }
                }
            }));
            let (stop_tx, stop_rx) = tokio::sync::oneshot::channel();
            let server = tokio::spawn(async move {
                axum::serve(listener, app).with_graceful_shutdown(async { let _ = stop_rx.await; }).await.unwrap();
            });
            let directory=tempfile::tempdir().unwrap();
            let url=format!("http://{address}/{}",if kind=="hls" {"index.m3u8"}else{"first.mp4"});
            let request=json!({"operation":"start","source":{"url":url},"destination":directory.path().join("selected.mp4")});
            assert!(command(&rt,&gate,std::slice::from_ref(&request)).is_err());
            let guard=owner.claim_mv(&lease).unwrap();
            let started=command_with_task(&rt,&gate,&[request],Some(&guard)).unwrap();
            assert!(owner.claim_mv(&lease).is_err());
            let result=outcome(&rt,&gate,&started["id"]).await;
            assert_eq!(result["state"],"completed","{kind}: {result}");
            assert_eq!(std::fs::read(result["filePath"].as_str().unwrap()).unwrap(),expected);
            stop_tx.send(()).unwrap(); server.await.unwrap();
            assert_eq!(*paths.lock().unwrap(), match kind {
                "hls" => vec!["index.m3u8", "segment.ts"],
                "redirect" => vec!["first.mp4", "next.mp4"],
                _ => vec!["first.mp4"],
            });
            owner.command(&gate,json!({"version":1,"command":{"op":"release","lease":lease}})).unwrap();
            assert!(!guard.is_current());
        }
    });
}
#[test]
fn owner_release_cancels_stalled_mv_body_even_while_online_and_prevents_publish() {
    let rt = tokio::runtime::Runtime::new().unwrap();
    rt.block_on(async {
        for keep_local in [false,true] {
            let (gate,mut owner,lease)=setup();
            let root=owner.guard(&lease).unwrap();
            let listener=tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            let address=listener.local_addr().unwrap();
            let (started_tx,started_rx)=tokio::sync::oneshot::channel();
            let (release_tx,release_rx)=tokio::sync::oneshot::channel();
            let server=tokio::spawn(async move {
                let (mut socket,_)=listener.accept().await.unwrap();
                super::tests::read_request_async(&mut socket).await;
                socket.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 100000\r\nConnection: close\r\n\r\npart").await.unwrap();
                started_tx.send(()).unwrap();release_rx.await.unwrap();
                assert!(tokio::time::timeout(Duration::from_millis(50),listener.accept()).await.is_err());
            });
            let directory=tempfile::tempdir().unwrap();
            let guard=owner.claim_mv(&lease).unwrap();
            let started=command_with_task(&rt,&gate,&[json!({"operation":"start","source":{"url":format!("http://{address}/first.mp4"),"backupUrls":[format!("http://{address}/backup.mp4")]},"destination":directory.path().join("blocked.mp4")})],Some(&guard)).unwrap();
            tokio::time::timeout(Duration::from_secs(5),started_rx).await.unwrap().unwrap();
            if keep_local { switch(&gate,json!({"type":"continueTasks","downloads":[root.current_download().unwrap()]})); }
            owner.command(&gate,json!({"version":1,"command":{"op":"release","lease":lease}})).unwrap();
            assert!(!root.is_current()); assert!(root.admit_followup().is_err());
            let result=outcome(&rt,&gate,&started["id"]).await;
            assert_eq!(result["state"],"failed");
            assert!(result["error"].as_str().unwrap().starts_with("workspace_request_"));
            assert_eq!(directory.path().read_dir().unwrap().count(),0);
            release_tx.send(()).unwrap();server.await.unwrap();
        }
    });
}
