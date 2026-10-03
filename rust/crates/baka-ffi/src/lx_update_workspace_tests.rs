//! Real engine lifecycle checks for temporary LX update validation contexts.
use crate::{BakaEngine, baka_engine_free, baka_engine_new, lx_updates, reload_plugins_impl};
use serde_json::{Value, json};
use std::{
    ffi::CString,
    sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
    },
    time::{Duration, Instant},
};

struct Engine(*mut BakaEngine);
impl Engine {
    fn native(&self) -> &BakaEngine {
        unsafe { &*self.0 }
    }
    fn command(&self, command: Value) -> Value {
        self.native()
            .lx_network
            .workspace
            .command_observe(json!({"version":1,"command":command}), |guard| {
                self.native().apply_plugin_policy(guard)
            })
            .unwrap()
    }
    fn transition(&self, transition: Value) {
        let revision = self.command(json!({"op":"snapshot"}))["revision"].clone();
        self.command(json!({"op":"commit","revision":revision,"transition":transition}));
    }
    fn switch(&self, mode: &str) {
        self.transition(json!({"type":"switch","mode":mode}));
    }
    fn permit(&self, capability: &str) -> Value {
        self.command(json!({"op":"permit","capability":capability}))
    }
    fn online() -> Self {
        let sources = CString::new("{}").unwrap();
        let engine = Self(unsafe { baka_engine_new(sources.as_ptr()) });
        assert!(!engine.0.is_null());
        engine.command(json!({"op":"restore","preferences":null}));
        engine.transition(json!({"type":"unlock","confirmed":true}));
        engine.switch("online");
        engine
    }
}
impl Drop for Engine {
    fn drop(&mut self) {
        unsafe { baka_engine_free(self.0) };
    }
}

#[test]
fn update_collection_requires_original_update_permit_before_consuming_alerts() {
    let engine = Engine::online();
    let native = engine.native();
    assert_eq!(
        native
            .rt
            .block_on(lx_updates::collect(native, &[]))
            .unwrap_err(),
        "workspace_permit_required"
    );
    let plugin = engine.permit("plugin");
    assert_eq!(
        native
            .rt
            .block_on(lx_updates::collect(native, &[json!({"permit":plugin})]))
            .unwrap_err(),
        "workspace_request_expired"
    );
    let original = engine.permit("update");
    engine.switch("local");
    engine.switch("online");
    assert_eq!(
        native
            .rt
            .block_on(lx_updates::collect(native, &[json!({"permit":original})]))
            .unwrap_err(),
        "workspace_request_expired"
    );
    let current = engine.permit("update");
    assert_eq!(
        native
            .rt
            .block_on(lx_updates::collect(native, &[json!({"permit":current})]))
            .unwrap(),
        json!([])
    );
}

#[test]
fn local_transition_interrupts_temporary_update_validator_and_reentry_cannot_publish_it() {
    let engine = Engine::online();
    let native = engine.native();
    let requests = Arc::new(AtomicUsize::new(0));
    let seen = requests.clone();
    let app = axum::Router::new().route(
        "/update.js",
        axum::routing::get(move || {
            let seen = seen.clone();
            async move {
                seen.fetch_add(1, Ordering::SeqCst);
                "/**\n * @name Fixture\n */\nconsole.log('validation entered'); while(true) {}"
            }
        }),
    );
    let listener = native
        .rt
        .block_on(tokio::net::TcpListener::bind("127.0.0.1:0"))
        .unwrap();
    let url = format!("http://{}/update.js", listener.local_addr().unwrap());
    let (stop, stopped) = tokio::sync::oneshot::channel();
    let server = native.rt.spawn(async move {
        axum::serve(listener, app)
            .with_graceful_shutdown(async {
                let _ = stopped.await;
            })
            .await
            .unwrap();
    });
    let script = format!(
        "/**\n * @name Fixture\n */\nlx.on('request',()=> 'https://example.test/audio');lx.send('updateAlert',{{updateUrl:{}}});lx.send('inited',{{sources:{{tx:{{actions:['musicUrl'],qualitys:['128k']}}}}}});",
        json!(url)
    );
    let input = CString::new(json!({"workspacePermit":engine.permit("plugin"),"plugins":[{"platform":"fixture","kind":"lx","source":script}]}).to_string()).unwrap();
    let result = unsafe { reload_plugins_impl(engine.0, input.as_ptr(), false) }.unwrap();
    unsafe {
        drop(CString::from_raw(result));
    }
    let catalog = native.catalog.lock().unwrap().clone();
    let original = engine.permit("update");
    let old = original.clone();
    let address = engine.0 as usize;
    let worker = std::thread::spawn(move || {
        let native = unsafe { &*(address as *mut BakaEngine) };
        native
            .rt
            .block_on(lx_updates::collect(native, &[json!({"permit":old})]))
    });
    let deadline = Instant::now() + Duration::from_secs(3);
    while !native.plugin_lifecycle.observed_hosts().iter().any(|host| {
        host.logs()
            .iter()
            .any(|line| line.contains("validation entered"))
    }) {
        if Instant::now() >= deadline {
            engine.switch("local");
            let _ = worker.join();
            panic!("temporary validator did not enter");
        }
        std::thread::yield_now();
    }
    engine.switch("local");
    engine.switch("online");
    let deadline = Instant::now() + Duration::from_secs(3);
    while !worker.is_finished() {
        assert!(
            Instant::now() < deadline,
            "validation cancellation exceeded three seconds"
        );
        std::thread::yield_now();
    }
    let error = worker.join().unwrap().unwrap_err();
    assert!(
        matches!(
            error.as_str(),
            "workspace_request_cancelled" | "workspace_request_expired"
        ),
        "{error}"
    );
    assert_eq!(*native.catalog.lock().unwrap(), catalog);
    assert_eq!(
        native
            .rt
            .block_on(lx_updates::collect(native, &[json!({"permit":original})]))
            .unwrap_err(),
        "workspace_request_expired"
    );
    assert_eq!(requests.load(Ordering::SeqCst), 1);
    assert_eq!(
        native.hosts.lock().unwrap()["fixture"].state()["state"],
        "pending"
    );
    stop.send(()).unwrap();
    native.rt.block_on(async {
        tokio::time::timeout(Duration::from_secs(3), server)
            .await
            .unwrap()
            .unwrap();
    });
}

#[test]
fn network_restore_rejects_missing_wrong_and_old_permits_before_mutation() {
    let engine = Engine::online();
    let apply = |config: Value| -> Result<(), String> {
        let platform = CString::new("").unwrap();
        let entry = CString::new("__lxNetwork").unwrap();
        let args = CString::new(json!([config]).to_string()).unwrap();
        let output = unsafe {
            crate::call_impl(engine.0, platform.as_ptr(), entry.as_ptr(), args.as_ptr())
        }?;
        unsafe { crate::baka_string_free(output) };
        Ok(())
    };
    assert_eq!(
        apply(json!({"probeMedia":true})).unwrap_err(),
        "workspace_permit_required"
    );
    assert!(!engine.native().lx_network.probes_enabled());
    let wrong = engine.permit("update");
    assert_eq!(
        apply(json!({"probeMedia":true,"workspacePermit":wrong})).unwrap_err(),
        "workspace_request_expired"
    );
    let original = engine.permit("plugin");
    apply(json!({"proxyUrl":"http://127.0.0.1:9","probeMedia":true,"workspacePermit":original}))
        .unwrap();
    assert!(engine.native().lx_network.probes_enabled());
    engine.switch("local");
    engine.switch("online");
    assert_eq!(
        apply(json!({"probeMedia":false,"workspacePermit":original})).unwrap_err(),
        "workspace_request_expired"
    );
    assert!(engine.native().lx_network.probes_enabled());
    let current = engine.permit("plugin");
    apply(json!({"proxyUrl":"","probeMedia":false,"workspacePermit":current})).unwrap();
    assert!(!engine.native().lx_network.probes_enabled());
}
