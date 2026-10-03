use super::*;
use serde_json::{Value, json};
use std::time::{Duration, Instant};

struct Engine(*mut BakaEngine);
impl Engine {
    fn native(&self) -> &BakaEngine {
        unsafe { &*self.0 }
    }
    fn new() -> Self {
        let sources = CString::new(json!({"fixture": "let count=0;module.exports={platform:'Fixture',count:async()=>++count,slow:async()=>{console.log('slow entered');await new Promise(r=>setTimeout(r,3600000));return 99}}"}).to_string()).unwrap();
        let engine = Self(unsafe { baka_engine_new(sources.as_ptr()) });
        assert!(!engine.0.is_null());
        let catalog = unsafe { baka_plugin_catalog(engine.0) };
        assert!(!catalog.is_null());
        unsafe { baka_string_free(catalog) };
        engine
    }
    fn command(&self, value: Value) -> Value {
        self.native()
            .lx_network
            .workspace
            .command_observe(json!({"version":1,"command":value}), |guard| {
                self.native().apply_plugin_policy(guard)
            })
            .unwrap()
    }
    fn transition(&self, transition: Value) {
        let revision = self.command(json!({"op":"snapshot"}))["revision"].clone();
        self.command(json!({"op":"commit","revision":revision,"transition":transition}));
    }
    fn online(&self) {
        self.command(json!({"op":"restore","preferences":null}));
        self.transition(json!({"type":"unlock","confirmed":true}));
        self.switch("online");
    }
    fn switch(&self, mode: &str) {
        self.transition(json!({"type":"switch","mode":mode}));
    }
    fn permit(&self, capability: &str) -> Value {
        self.command(json!({"op":"permit","capability":capability}))
    }
    fn state(&self) -> Value {
        self.native().hosts.lock().unwrap()["fixture"].state()
    }
}
impl Drop for Engine {
    fn drop(&mut self) {
        unsafe { baka_engine_free(self.0) }
    }
}

fn invoke(engine: *mut BakaEngine, entry: &str, args: Value) -> Result<Value, String> {
    let platform = CString::new("fixture").unwrap();
    let entry = CString::new(entry).unwrap();
    let args = CString::new(args.to_string()).unwrap();
    let output = unsafe { call_impl(engine, platform.as_ptr(), entry.as_ptr(), args.as_ptr()) }?;
    let text = unsafe { CString::from_raw(output) };
    Ok(serde_json::from_str(text.to_str().unwrap()).unwrap())
}

#[test]
fn plugin_call_original_permits_reject_before_lazy_initialization() {
    let engine = Engine::new();
    engine.online();
    assert_eq!(engine.state()["state"], "pending");
    assert_eq!(
        invoke(engine.0, "count", json!([])).unwrap_err(),
        "workspace_permit_required"
    );
    let wrong = engine.permit("update");
    assert_eq!(
        invoke(
            engine.0,
            "count",
            json!({"args":[],"workspacePermit":wrong})
        )
        .unwrap_err(),
        "workspace_request_expired"
    );
    assert_eq!(engine.state()["state"], "pending");
    let original = engine.permit("plugin");
    engine.switch("local");
    engine.switch("online");
    assert_eq!(
        invoke(
            engine.0,
            "count",
            json!({"args":[],"workspacePermit":original})
        )
        .unwrap_err(),
        "workspace_request_expired"
    );
    assert_eq!(engine.state()["state"], "pending");
    let fresh = engine.permit("plugin");
    assert_eq!(
        invoke(
            engine.0,
            "count",
            json!({"args":[],"workspacePermit":fresh,"extra":true})
        )
        .unwrap_err(),
        "workspace_invalid_plugin_call"
    );
    assert_eq!(engine.state()["state"], "pending");
    assert_eq!(
        invoke(
            engine.0,
            "count",
            json!({"args":[],"workspacePermit":fresh})
        )
        .unwrap(),
        1
    );
}

#[test]
fn plugin_call_legacy_arrays_remain_usable_without_managed_policy() {
    let engine = Engine::new();
    assert_eq!(invoke(engine.0, "count", json!([])).unwrap(), 1);
    assert_eq!(invoke(engine.0, "count", json!([])).unwrap(), 2);
}

#[test]
fn plugin_call_reentry_cannot_publish_an_inflight_old_result() {
    let engine = Engine::new();
    engine.online();
    let original = engine.permit("plugin");
    let address = engine.0 as usize;
    let worker = std::thread::spawn(move || {
        invoke(
            address as *mut BakaEngine,
            "slow",
            json!({"args":[],"workspacePermit":original}),
        )
    });
    let deadline = Instant::now() + Duration::from_secs(3);
    while !engine
        .native()
        .plugin_lifecycle
        .observed_hosts()
        .iter()
        .any(|host| host.logs().iter().any(|line| line.contains("slow entered")))
    {
        if Instant::now() > deadline {
            engine.switch("local");
            let _ = worker.join();
            panic!("slow call did not enter");
        }
        std::thread::yield_now();
    }
    engine.switch("local");
    engine.switch("online");
    let deadline = Instant::now() + Duration::from_secs(3);
    while !worker.is_finished() {
        assert!(Instant::now() < deadline, "old call did not cancel");
        std::thread::yield_now();
    }
    let error = worker.join().unwrap().unwrap_err();
    assert!(
        matches!(
            error.as_str(),
            "workspace_request_expired" | "workspace_request_cancelled"
        ),
        "{error}"
    );
    assert_eq!(engine.state()["state"], "pending");
    let fresh = engine.permit("plugin");
    assert_eq!(
        invoke(
            engine.0,
            "count",
            json!({"args":[],"workspacePermit":fresh})
        )
        .unwrap(),
        1
    );
}
