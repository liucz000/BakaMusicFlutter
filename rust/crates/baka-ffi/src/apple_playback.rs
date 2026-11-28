//! Provider ownership never comes from an Apple descriptor. Calls are made only
//! after getMediaSource releases its QuickJS promise/lock.
use super::*;
use baka_plugin_host::workspace_transport::WorkspaceRequestGuard;
use futures_util::{FutureExt, future::BoxFuture};
use serde_json::Value;
use std::time::Duration;

struct Provider {
    slot: Arc<RegisteredPlugin>,
    // Proxy tasks retain this callback. Keep its plugin context, never the
    // runtime running those tasks: its final drop must stay with the engine.
    host: Arc<PluginHost>,
    guard: WorkspaceRequestGuard,
    args: Vec<Value>,
}
impl Provider {
    async fn call(&self, entry: &str, args: &[Value]) -> Result<Value, String> {
        self.check_current()?;
        let request = self.guard.admit_followup()?;
        request
            .run(async {
                let result = tokio::time::timeout(
                    Duration::from_secs(15),
                    self.host.call_entry(entry, args),
                )
                .await
                .map_err(|_| "apple_plugin_callback_timed_out")?
                .map_err(|_| "apple_plugin_callback_failed".to_owned())?;
                self.slot.publish(|| Ok(result))
            })
            .await
    }

    fn check_current(&self) -> Result<(), String> {
        // A workspace-bound slot already acquires its transport policy lock.
        // Never publish the slot inside guard.publish: both use the same mutex.
        self.guard.publish(|| Ok(()))?;
        self.slot.publish(|| Ok(()))
    }
}
impl baka_proxy::apple::KeyProvider for Provider {
    fn key(&self, request: Value) -> BoxFuture<'_, Result<Value, String>> {
        async move {
            self.call("media.license", &[serde_json::json!({"payload": request})])
                .await
        }
        .boxed()
    }
    fn refresh(&self) -> BoxFuture<'_, Result<Value, String>> {
        async move { self.call("media.resolve", &self.args).await }.boxed()
    }
    fn check(&self) -> Result<(), String> {
        self.check_current()
    }
}
pub(super) async fn resolve(
    engine: &BakaEngine,
    slot: Arc<RegisteredPlugin>,
    source: Value,
    args: &[Value],
    guard: &WorkspaceRequestGuard,
) -> Result<Value, String> {
    if !slot.metadata["capabilities"]
        .as_array()
        .is_some_and(|m| m.iter().any(|v| v == "media.license"))
    {
        return Err("apple_plugin_missing_key_callback".into());
    }
    let host = slot.get(engine.rt.clone()).await?;
    let provider = Arc::new(Provider {
        slot,
        host,
        guard: guard.clone(),
        args: args.to_vec(),
    });
    let proxy = engine
        .media_proxy
        .get_or_try_init(baka_proxy::MediaProxy::start)
        .await?;
    let source = proxy.resolve_apple(source, provider, guard).await?;
    proxy.bind_playback_policy(&source, guard)?;
    Ok(source)
}

#[cfg(test)]
mod tests {
    use super::*;
    use baka_core::workspace::NetworkCapability;
    use serde_json::json;

    fn script(id: &str, prelude: &str, resolve: &str, license: &str, status: &str) -> String {
        let manifest = json!({"apiVersion":2,"kind":"provider","id":id,"sourceId":"apple.v1","name":"Apple","author":"Tests","version":"1.0.0","capabilities":["media.resolve","media.license","auth.status"]});
        "// @baka-provider 2\n".to_owned()
            + prelude
            + ";module.exports={manifest:"
            + &manifest.to_string()
            + ",handlers:{media:{resolve:"
            + resolve
            + ",license:"
            + license
            + "},auth:{status:"
            + status
            + "}}};"
    }
    struct Engine(*mut BakaEngine);
    impl Drop for Engine {
        fn drop(&mut self) {
            unsafe { baka_engine_free(self.0) }
        }
    }
    #[test]
    fn apple_callback_release_on_async_worker_does_not_drop_engine_runtime() {
        let sources = CString::new(
            json!({"test.apple":script("test.apple","","async r=>r","async ({payload})=>payload","()=>0")})
                .to_string(),
        )
        .unwrap();
        let engine = Engine(unsafe { baka_engine_new(sources.as_ptr()) });
        assert!(!engine.0.is_null(), "{}", take_last_error());
        let native = unsafe { &*engine.0 };
        let runtime = Arc::downgrade(&native.rt);
        let slot = native.hosts.lock().unwrap()["test.apple"].clone();
        let guard = native
            .plugin_network
            .workspace
            .admit_platform(NetworkCapability::Plugin, None)
            .unwrap()
            .guard();
        let provider = Provider {
            slot: slot.clone(),
            host: native.rt.block_on(slot.get(native.rt.clone())).unwrap(),
            guard,
            args: vec![json!({"entity":{"id":"123"},"quality":"flac"})],
        };
        // A proxy/session can retain its callback until a worker drops it after
        // the synchronous engine owner has gone away. Use a separate executor
        // so a regression is observable as a failed JoinHandle, not a detached
        // panic in the very runtime being destroyed.
        drop(engine);
        let executor = tokio::runtime::Runtime::new().unwrap();
        let released =
            executor.block_on(async move { tokio::spawn(async move { drop(provider) }).await });
        assert!(
            released.is_ok(),
            "callback dropped a runtime on an async worker"
        );
        assert!(runtime.upgrade().is_none(), "engine runtime leaked");
    }
    #[test]
    fn apple_workspace_bound_provider_checks_and_callbacks_do_not_deadlock() {
        // A Tokio timeout cannot interrupt a synchronous mutex deadlock. Keep
        // the watchdog on a separate OS thread, outside the engine/runtime.
        let (done, wait) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            use baka_proxy::apple::KeyProvider;
            let payload = CString::new(json!({"test.apple":script("test.apple","","async()=>({ok:true})","async()=>({ok:true})","()=>0")}).to_string()).unwrap();
            let engine = Engine(unsafe { baka_engine_new(payload.as_ptr()) });
            assert!(!engine.0.is_null(), "{}", take_last_error());
            let native = unsafe { &*engine.0 };
            let guard = native
                .plugin_network
                .workspace
                .admit_platform(NetworkCapability::Plugin, None)
                .unwrap()
                .guard();
            let owner = plugin_lifecycle::Owner::for_task(guard.clone());
            let slot =
                native.hosts.lock().unwrap()["test.apple"].deferred_for(owner.capture().unwrap());
            let provider = Provider {
                slot: slot.clone(),
                host: native.rt.block_on(slot.get(native.rt.clone())).unwrap(),
                guard,
                args: vec![json!({"entity":{"id":"123"},"quality":"flac"})],
            };
            native.rt.block_on(async {
                provider.check().unwrap();
                assert_eq!(provider.key(json!({})).await.unwrap()["ok"], true);
                assert_eq!(provider.refresh().await.unwrap()["ok"], true);
                owner.stop();
                assert!(provider.check().is_err());
                assert!(provider.key(json!({})).await.is_err());
            });
            drop(engine);
            done.send(()).unwrap();
        });
        wait.recv_timeout(Duration::from_secs(10))
            .expect("workspace-bound Apple provider deadlocked");
    }
    #[test]
    fn apple_real_plugin_callback_and_proxy_complete_without_recursive_policy_lock() {
        use axum::{
            Router, body::Body, extract::State, http::HeaderMap, response::Response, routing::get,
        };
        use base64::{Engine as _, engine::general_purpose::STANDARD};
        fn atom(kind: &[u8], body: Vec<u8>) -> Vec<u8> {
            [
                (body.len() as u32 + 8).to_be_bytes().to_vec(),
                kind.to_vec(),
                body,
            ]
            .concat()
        }
        let init =
            include_bytes!("../../baka-proxy/tests/fixtures/alac/apple-aac-init.mp4").to_vec();
        let track = init.windows(4).position(|b| b == b"tkhd").unwrap() + 16;
        let track = u32::from_be_bytes(init[track..track + 4].try_into().unwrap());
        let build = |delta: u32| {
            atom(
                b"moof",
                atom(
                    b"traf",
                    [
                        atom(
                            b"tfhd",
                            [
                                0x20000u32.to_be_bytes().to_vec(),
                                track.to_be_bytes().to_vec(),
                            ]
                            .concat(),
                        ),
                        atom(
                            b"trun",
                            [0x301u32, 1, delta, 1024, 83]
                                .into_iter()
                                .flat_map(u32::to_be_bytes)
                                .collect(),
                        ),
                        atom(
                            b"senc",
                            [0u32, 1].into_iter().flat_map(u32::to_be_bytes).collect(),
                        ),
                    ]
                    .concat(),
                ),
            )
        };
        let moof = build(build(0).len() as u32 + 8);
        let segment = [moof, atom(b"mdat", (0..83).collect::<Vec<u8>>())].concat();
        let init_len = init.len();
        let len = segment.len();
        let media = Arc::new([init, segment].concat());
        async fn serve(
            State((media, init_len, len)): State<(Arc<Vec<u8>>, usize, usize)>,
            headers: HeaderMap,
        ) -> Response<Body> {
            if let Some(range) = headers.get("range") {
                let (a, b) = range
                    .to_str()
                    .unwrap()
                    .strip_prefix("bytes=")
                    .unwrap()
                    .split_once('-')
                    .unwrap();
                let a: usize = a.parse().unwrap();
                let b: usize = b.parse().unwrap();
                Response::builder()
                    .status(206)
                    .header("Content-Range", format!("bytes {a}-{b}/{}", media.len()))
                    .body(Body::from(media[a..=b].to_vec()))
                    .unwrap()
            } else {
                Response::new(Body::from(format!(
                    "#EXTM3U\n#EXT-X-MAP:URI=\"media\",BYTERANGE=\"{init_len}@0\"\n#EXT-X-KEY:METHOD=SAMPLE-AES,KEYFORMAT=\"com.apple.streamingkeydelivery\",URI=\"skd://itunes.apple.com/P123/s1/e1\"\n#EXT-X-BYTERANGE:{len}@{init_len}\nmedia\n#EXT-X-ENDLIST\n"
                )))
            }
        }
        let rt = tokio::runtime::Runtime::new().unwrap();
        let (url, server) = rt.block_on(async {
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            let url = format!("http://{}/p.m3u8", listener.local_addr().unwrap());
            let app = Router::new()
                .route("/{*path}", get(serve))
                .with_state((media, init_len, len));
            (
                url,
                tokio::spawn(async move {
                    axum::serve(listener, app).await.unwrap();
                }),
            )
        });
        let key = json!({"ctx":STANDARD.encode((0..0x8000).map(|i|((i*37+11)%256) as u8).collect::<Vec<_>>()),"state":STANDARD.encode((0..0x2000).map(|i|((i*13+7)%256) as u8).collect::<Vec<_>>()),"rdx":"0","rcx":"0","rax":"0","r9":"0","rbp":"0"});
        let descriptor = json!({"type":"apple-hls","appleMusic":{"version":1,"playlistUrl":url,"adamId":"123","keyEndpoint":"/music/key"}});
        let source = format!(
            "// @baka-provider 2\nmodule.exports={{manifest:{{apiVersion:2,kind:'provider',id:'test.apple',sourceId:'apple.v1',name:'Apple',author:'Tests',version:'1.0.0',capabilities:['media.resolve','media.license']}},handlers:{{media:{{resolve:async()=>({descriptor}),license:async({{payload}})=>{{if(payload.adamId!=='123'||payload.uri!=='skd://itunes.apple.com/P123/s1/e1'||payload.keyEndpoint!=='/music/key')throw Error('invalid license payload');return {key};}}}}}}}}"
        );
        let payload = CString::new(json!({"test.apple":source}).to_string()).unwrap();
        let engine = Engine(unsafe { baka_engine_new(payload.as_ptr()) });
        assert!(!engine.0.is_null(), "{}", take_last_error());
        let native = unsafe { &*engine.0 };
        let slot = native.hosts.lock().unwrap()["test.apple"].clone();
        let guard = native
            .plugin_network
            .workspace
            .admit_platform(NetworkCapability::Plugin, None)
            .unwrap()
            .guard();
        let owner = plugin_lifecycle::Owner::for_task(guard.clone());
        let slot = slot.deferred_for(owner.capture().unwrap());
        let runtime = Arc::downgrade(&native.rt);
        let (prepared_url, context) = native.rt.block_on(async {
            let args = vec![json!({"entity":{"id":"123"},"quality":"320k"})];
            let host = slot.get(native.rt.clone()).await.unwrap();
            let source = host.call_entry("media.resolve", &args).await.unwrap();
            let prepared = tokio::time::timeout(
                Duration::from_secs(5),
                resolve(native, slot, source, &args, &guard),
            )
            .await
            .unwrap()
            .unwrap();
            let client = baka_plugin_host::http_client_builder().build().unwrap();
            let bytes = tokio::time::timeout(Duration::from_secs(5), async {
                client
                    .get(prepared["url"].as_str().unwrap())
                    .send()
                    .await
                    .unwrap()
                    .bytes()
                    .await
                    .unwrap()
            })
            .await
            .unwrap();
            assert_eq!(&bytes[bytes.len() - 3..], &[80, 81, 82]);
            (
                reqwest::Url::parse(prepared["url"].as_str().unwrap()).unwrap(),
                Arc::downgrade(&host),
            )
        });
        drop(engine);
        assert!(runtime.upgrade().is_none(), "proxy retained engine runtime");
        assert!(context.upgrade().is_none(), "proxy retained plugin context");
        let address = std::net::SocketAddr::from(([127, 0, 0, 1], prepared_url.port().unwrap()));
        assert!(
            std::net::TcpStream::connect_timeout(&address, Duration::from_millis(100)).is_err(),
            "proxy listener survived engine teardown"
        );
        server.abort();
    }
    #[test]
    fn apple_key_callbacks_retain_the_owning_plugin_and_stop_with_its_generation() {
        let payload=CString::new(json!({"test.apple":script("test.apple","let calls=0","async r=>({entity:r.entity,quality:r.quality})","async ({payload})=>{calls++;if(!payload)throw Error('missing payload');return payload}","()=>calls"),
            "test.other":script("test.other","","()=>{throw Error('wrong owner')}","()=>{throw Error('wrong owner')}","()=>0")}).to_string()).unwrap();
        let engine = Engine(unsafe { baka_engine_new(payload.as_ptr()) });
        assert!(!engine.0.is_null());
        assert!(!engine.0.is_null(), "{}", take_last_error());
        let native = unsafe { &*engine.0 };
        let slot = native.hosts.lock().unwrap()["test.apple"].clone();
        let guard = native
            .plugin_network
            .workspace
            .admit_platform(NetworkCapability::Plugin, None)
            .unwrap()
            .guard();
        let provider = Provider {
            slot: slot.clone(),
            host: native.rt.block_on(slot.get(native.rt.clone())).unwrap(),
            guard: guard.clone(),
            args: vec![json!({"entity":{"id":"123"},"quality":"flac"})],
        };
        native.rt.block_on(async {
            use baka_proxy::apple::KeyProvider;
            let request = json!({"adamId":"123","uri":"skd://itunes.apple.com/a","keyEndpoint":"/music/key","payload":{"nested":true}});
            assert_eq!(provider.key(request.clone()).await.unwrap(), request);
            let host = slot.get(native.rt.clone()).await.unwrap();
            assert_eq!(
                host.call_entry("auth.status", &[json!({})]).await.unwrap(),
                1
            );
            assert_eq!(
                provider.refresh().await.unwrap(),
                json!({"entity":{"id":"123"},"quality":"flac"})
            );
            native.plugin_lifecycle.stop();
            assert!(provider.check().is_err());
            assert!(provider.key(json!({"adamId":"123"})).await.is_err());
        });
    }
    #[test]
    fn apple_plugin_call_dispatches_descriptor_before_plain_url_validation() {
        let payload=CString::new(json!({"test.apple":script("test.apple","","async()=>({type:'apple-hls',appleMusic:{version:2,playlistUrl:'https://never.invalid/a',adamId:'123',keyEndpoint:'/music/key'}})","async()=>({})","()=>0")}).to_string()).unwrap();
        let engine = Engine(unsafe { baka_engine_new(payload.as_ptr()) });
        assert!(!engine.0.is_null(), "{}", take_last_error());
        let native = unsafe { &*engine.0 };
        let platform = CString::new("test.apple").unwrap();
        let entry = CString::new("media.resolve").unwrap();
        let args = CString::new("[{\"entity\":{\"id\":\"123\"},\"quality\":\"flac\"}]").unwrap();
        let result = unsafe {
            super::super::call_impl(engine.0, platform.as_ptr(), entry.as_ptr(), args.as_ptr())
        };
        assert_eq!(result.unwrap_err(), "apple_unsupported_descriptor_version");
        assert!(native.media_proxy.get().is_some());
    }
}
