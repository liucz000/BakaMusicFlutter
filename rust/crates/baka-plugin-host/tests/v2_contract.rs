use baka_plugin_host::PluginHost;
use serde_json::{Value, json};

fn script(caps: &[&str], handlers: &str) -> String {
    format!(
        "module.exports={{manifest:{{apiVersion:2,id:'org.example.fixture',name:'Fixture',version:'1.2.3',capabilities:{}}},handlers:{handlers}}}",
        serde_json::to_string(caps).unwrap()
    )
}

#[tokio::test]
async fn manifest_facade_direct_calls_and_native_legacy_cursor_adapter() {
    let host = PluginHost::new("v2").await.unwrap();
    host.load_musicfree_script(&script(&["search", "media.resolve"], r#"{
      search(r,sdk) { globalThis.calls=(globalThis.calls||0)+1;
        return {items:[{id:r.cursor||'first',title:r.query}],nextCursor:r.cursor ? null:'opaque-next',total:2}; },
      media:{resolve:({entity,quality},sdk)=>({url:'https://example.test/'+entity.id,quality,hash:sdk.crypto.hash('md5','616263')})}
    }"#)).await.unwrap();
    let meta=host.eval_json("({platform:module.exports.platform,version:module.exports.version,methods:Object.keys(module.exports).filter(k=>typeof module.exports[k]==='function')})").await.unwrap();
    assert_eq!(meta["platform"], "org.example.fixture");
    assert_eq!(meta["version"], "1.2.3");
    assert!(
        meta["methods"]
            .as_array()
            .unwrap()
            .contains(&json!("getMediaSource"))
    );
    let first = host
        .call_entry("search", &[json!("Song"), json!(1), json!("music")])
        .await
        .unwrap();
    assert_eq!(first["data"][0]["id"], "first");
    assert_eq!(first["isEnd"], false);
    assert_eq!(host.eval_json("calls").await.unwrap(), 1); // No preloading.
    // An independent page-one consumer must not erase the first consumer's next token.
    host.call_entry("search", &[json!("Song"), json!(1), json!("music")])
        .await
        .unwrap();
    let second = host
        .call_entry("search", &[json!("Song"), json!(2), json!("music")])
        .await
        .unwrap();
    assert_eq!(second["data"][0]["id"], "opaque-next");
    assert_eq!(second["isEnd"], true);
    assert!(
        host.call_entry("search", &[json!("Other"), json!(2)])
            .await
            .unwrap_err()
            .to_string()
            .contains("cursor unavailable")
    );
    let direct = host
        .call_entry("v2:search", &[json!({"query":"Direct","kind":"music"})])
        .await
        .unwrap();
    assert!(direct.get("data").is_none());
    assert_eq!(direct["items"][0]["title"], "Direct");
    let media = host
        .call_entry("getMediaSource", &[json!({"id":"42"}), json!("320k")])
        .await
        .unwrap();
    assert_eq!(media["hash"], "900150983cd24fb0d6963f7d28e17f72");
    assert_eq!(media["quality"], "320k");
    assert!(
        host.call_entry("v2:auth.status", &[json!({})])
            .await
            .unwrap_err()
            .to_string()
            .contains("unsupported V2 capability")
    );
}

#[tokio::test]
async fn invalid_manifests_pages_and_handler_errors_are_reported() {
    for source in [
        script(&["no.such.capability"], "{}"),
        script(&["search"], "{}"),
        script(&["search", "search"], "{search(){}}"),
        script(&[], "{}").replace("org.example.fixture", "bad id"),
        script(&[], "{}").replace("1.2.3", "01.2.3"),
        script(&[], "{}").replace("apiVersion:2", "apiVersion:3"),
    ] {
        let host = PluginHost::new("invalid").await.unwrap();
        assert!(
            host.load_musicfree_script(&source).await.is_err(),
            "{source}"
        );
    }
    for body in [
        "return {items:[]}",
        "return {items:[],nextCursor:'stuck'}",
        "return {items:[{}],nextCursor:r.cursor}",
        "return {items:Array.from({length:31},()=>({id:'song'})),nextCursor:null}",
    ] {
        let host = PluginHost::new("bad-page").await.unwrap();
        host.load_musicfree_script(&script(&["search"], &format!("{{search(r){{{body}}}}}")))
            .await
            .unwrap();
        assert!(
            host.call_entry("v2:search", &[json!({"cursor":"same"})])
                .await
                .is_err()
        );
    }
    let host = PluginHost::new("throw").await.unwrap();
    host.load_musicfree_script(&script(
        &["media.resolve"],
        "{media:{resolve(){throw new Error('provider failed')}}}",
    ))
    .await
    .unwrap();
    assert!(
        host.call_entry("getMediaSource", &[])
            .await
            .unwrap_err()
            .to_string()
            .contains("provider failed")
    );
}

#[tokio::test]
async fn collection_metadata_and_lyrics_keep_native_behavior() {
    let host = PluginHost::new("collection").await.unwrap();
    host.load_musicfree_script(&script(&["collections.get","collections.members","lyrics.get"],r#"{
      collections:{get:()=>({id:'a',title:'Album'}),members:()=>({items:[{id:'song'}],nextCursor:null})},
      lyrics:{get:()=>({rawLrc:'[00:00.00]Hello\n[00:01.00]World'})}
    }"#)).await.unwrap();
    let collection = host
        .call_entry("getAlbumInfo", &[json!({"id":"a"}), json!(1)])
        .await
        .unwrap();
    assert_eq!(collection["albumItem"]["title"], "Album");
    assert_eq!(collection["musicList"][0]["id"], "song");
    let lyrics = host
        .call_entry("getLyric", &[json!({"id":"song"})])
        .await
        .unwrap();
    assert_eq!(lyrics["parserBackend"], "rust");
}

#[tokio::test]
async fn authoring_fixture_all_capabilities_and_durable_sdk() {
    let host = PluginHost::new_v2_with_network("full-v2-fixture", Default::default())
        .await
        .unwrap();
    let root = std::env::temp_dir().join(format!(
        "baka-v2-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    host.configure_storage(&root).await.unwrap();
    host.load_v2_script(include_str!("../../../../plugins/v2/full-provider.js"))
        .await
        .unwrap();
    host.call_entry("v2:auth.login", &[json!({"payload":{"fixture":true}})])
        .await
        .unwrap();
    let caps = host
        .eval_json("module.exports.manifest.capabilities")
        .await
        .unwrap();
    for cap in caps.as_array().unwrap() {
        let cap = cap.as_str().unwrap();
        let request = json!({"query":"Fixture","kind":"music","entity":{"id":if cap=="collections.get" {"album-1"} else {"track-1"},"mv":"video-1"},"url":"https://example.invalid/song/track-1","payload":{"fixture":true},"cursor":null,"limit":1,"quality":if cap=="media.video" {"720p"}else{"320k"}});
        let value = host
            .call_entry(&format!("v2:{cap}"), &[request])
            .await
            .unwrap_or_else(|e| panic!("{cap}: {e}"));
        assert_ne!(value, Value::Null, "{cap}");
    }
    host.shutdown();
    drop(host);
    std::fs::remove_dir_all(root).unwrap();
}

#[tokio::test]
async fn lean_profile_has_no_legacy_packages_and_uses_native_http_crypto_settings() {
    let host = PluginHost::new_v2_with_network("lean", Default::default())
        .await
        .unwrap();
    assert_eq!(
        host.eval_json("[typeof require,typeof axios,typeof process,typeof Buffer]")
            .await
            .unwrap(),
        json!(["undefined", "undefined", "undefined", "undefined"])
    );
    host.eval("globalThis.env={userVariables:{endpoint:'fixture'}}")
        .await
        .unwrap();
    host.load_v2_script(&script(&["media.resolve"],"{media:{resolve:async ({entity},sdk)=>({response:await sdk.http.request({url:entity.url,responseType:entity.responseType}),hash:sdk.crypto.hash('sha256','616263'),setting:sdk.settings.userVariables.endpoint})}}")).await.unwrap();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}/", listener.local_addr().unwrap());
    let server = tokio::spawn(async move {
        axum::serve(
            listener,
            axum::Router::new().route(
                "/",
                axum::routing::get(|| async {
                    (
                        axum::http::StatusCode::IM_A_TEAPOT,
                        axum::Json(json!({"ok":true})),
                    )
                }),
            ),
        )
        .await
        .unwrap();
    });
    let result = host
        .call_entry(
            "getMediaSource",
            &[json!({"url":url,"responseType":"json"})],
        )
        .await
        .unwrap();
    assert_eq!(result["response"]["status"], 418);
    assert_eq!(result["response"]["body"]["ok"], true);
    assert_eq!(result["setting"], "fixture");
    assert_eq!(
        result["hash"],
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    );
    let text = host
        .call_entry(
            "getMediaSource",
            &[json!({"url":url,"responseType":"text"})],
        )
        .await
        .unwrap();
    assert!(text["response"]["body"].is_string());
    server.abort();
    assert!(
        host.load_v2_script("module.exports={platform:'legacy'}")
            .await
            .is_err()
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn lean_sdk_http_is_cancelled_with_its_entry_and_host_remains_usable() {
    use std::io::Read;
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let url = format!("http://{}/", listener.local_addr().unwrap());
    let (sent, received) = std::sync::mpsc::channel();
    let server = std::thread::spawn(move || {
        let (mut socket, _) = listener.accept().unwrap();
        socket
            .set_read_timeout(Some(std::time::Duration::from_secs(3)))
            .unwrap();
        let mut headers = Vec::new();
        while !headers.ends_with(b"\r\n\r\n") {
            let mut byte = [0];
            socket.read_exact(&mut byte).unwrap();
            headers.push(byte[0]);
        }
        sent.send(()).unwrap();
        match socket.read(&mut [0]) {
            Ok(0) => true,
            Err(e) => matches!(
                e.kind(),
                std::io::ErrorKind::ConnectionReset | std::io::ErrorKind::ConnectionAborted
            ),
            _ => false,
        }
    });
    let host = std::sync::Arc::new(
        PluginHost::new_v2_with_network("cancel-v2", Default::default())
            .await
            .unwrap(),
    );
    host.load_v2_script(&script(&["media.resolve","auth.status"],"{media:{resolve:async({entity},sdk)=>await sdk.http.request({url:entity.url})},auth:{status:()=>({ready:true})}}")).await.unwrap();
    let caller = host.clone();
    let call = tokio::spawn(async move {
        caller
            .call_entry("getMediaSource", &[json!({"url":url})])
            .await
    });
    tokio::task::spawn_blocking(move || {
        received
            .recv_timeout(std::time::Duration::from_secs(3))
            .unwrap()
    })
    .await
    .unwrap();
    call.abort();
    assert!(call.await.unwrap_err().is_cancelled());
    assert!(
        tokio::task::spawn_blocking(move || server.join().unwrap())
            .await
            .unwrap()
    );
    assert_eq!(
        host.call_entry("v2:auth.status", &[json!({})])
            .await
            .unwrap()["ready"],
        true
    );
}

#[tokio::test]
async fn successful_auth_invalidates_cursors_and_failed_auth_preserves_them() {
    let host = PluginHost::new_v2_with_network("auth-cursors", Default::default())
        .await
        .unwrap();
    host.load_v2_script(&script(&["search","auth.login"],"{search:r=>({items:[{id:'song'}],nextCursor:r.cursor ? null:'token'}),auth:{login:({payload})=>{if(!payload)throw new Error('denied');return {authenticated:true}}}}")).await.unwrap();
    let args = [json!("song"), json!(1)];
    host.call_entry("search", &args).await.unwrap();
    assert!(host.call_entry("login", &[]).await.is_err());
    assert!(
        host.call_entry("search", &[json!("song"), json!(2)])
            .await
            .is_ok()
    );
    host.call_entry("search", &args).await.unwrap();
    host.call_entry("login", &[json!({"fixture":true})])
        .await
        .unwrap();
    assert!(
        host.call_entry("search", &[json!("song"), json!(2)])
            .await
            .unwrap_err()
            .to_string()
            .contains("cursor unavailable")
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn page_started_before_auth_change_cannot_restore_old_cursors() {
    for direct in [false, true] {
        let host = std::sync::Arc::new(
            PluginHost::new_v2_with_network("account-race", Default::default())
                .await
                .unwrap(),
        );
        host.load_v2_script(&script(&["search","auth.login"],"{search:()=>new Promise(resolve=>{globalThis.pendingPage=true;globalThis.releasePage=()=>resolve({items:[{id:'old-account'}],nextCursor:'old-account-token'})}),auth:{login:()=>({authenticated:true})}}")).await.unwrap();
        let caller = host.clone();
        let page = tokio::spawn(async move {
            if direct {
                caller
                    .call_entry("v2:search", &[json!({"query":"song"})])
                    .await
            } else {
                caller
                    .call_entry("search", &[json!("song"), json!(1)])
                    .await
            }
        });
        tokio::time::timeout(std::time::Duration::from_secs(2), async {
            while host
                .eval_json("Boolean(globalThis.pendingPage)")
                .await
                .unwrap()
                != true
            {
                tokio::task::yield_now().await;
            }
        })
        .await
        .unwrap();
        host.call_entry("login", &[]).await.unwrap();
        host.eval_json("Boolean(releasePage())").await.unwrap();
        assert!(
            tokio::time::timeout(std::time::Duration::from_secs(2),page).await.unwrap()
                .unwrap()
                .unwrap_err()
                .to_string()
                .contains("account changed")
        );
        assert!(
            host.call_entry("search", &[json!("song"), json!(2)])
                .await
                .unwrap_err()
                .to_string()
                .contains("cursor unavailable")
        );
    }
}

#[tokio::test]
async fn v1_commonjs_still_uses_original_positional_contract() {
    let host = PluginHost::new("legacy").await.unwrap();
    host.load_musicfree_script(
        "module.exports={platform:'Legacy',manifest:{author:'legacy metadata'},search:(...args)=>({data:args,isEnd:true})}",
    )
    .await
    .unwrap();
    let result = host
        .call_entry("search", &[json!("abc"), json!(2), json!("album")])
        .await
        .unwrap();
    assert_eq!(result["data"], json!(["abc", 2, "album"]));
}
