//! Independent source replacement keeps catalog identity and lazy generations.
use super::*;
use serde_json::{Value, json};

struct Engine(*mut BakaEngine);
impl Engine {
    fn new() -> Self {
        let config = CString::new("{}").unwrap();
        let engine = Self(unsafe { baka_engine_new(config.as_ptr()) });
        assert!(!engine.0.is_null());
        engine
    }
    fn restore(&self, plugins: Value, activation: Value) -> Result<Value, String> {
        let request =
            CString::new(json!({"plugins":plugins,"activation":activation}).to_string()).unwrap();
        unsafe { reload_plugins_impl(self.0, request.as_ptr(), true) }.map(decode)
    }
    fn catalog(&self) -> Value {
        decode(unsafe { catalog_impl(self.0) }.unwrap())
    }
    fn call(&self, entry: &str, args: Value) -> Value {
        self.try_call(entry, args).unwrap()
    }
    fn try_call(&self, entry: &str, args: Value) -> Result<Value, String> {
        let id = CString::new("org.example.fixture").unwrap();
        let entry = CString::new(entry).unwrap();
        let args = CString::new(args.to_string()).unwrap();
        unsafe { call_impl(self.0, id.as_ptr(), entry.as_ptr(), args.as_ptr()) }.map(decode)
    }
    fn workspace(&self, command: Value) -> Value {
        let engine = unsafe { &*self.0 };
        engine
            .plugin_network
            .workspace
            .command_observe(json!({"version":1,"command":command}), |guard| {
                engine.apply_plugin_policy(guard)
            })
            .unwrap()
    }
    fn transition(&self, transition: Value) {
        let revision = self.workspace(json!({"op":"snapshot"}))["revision"].clone();
        self.workspace(json!({"op":"commit","revision":revision,"transition":transition}));
    }
}
impl Drop for Engine {
    fn drop(&mut self) {
        unsafe { baka_engine_free(self.0) };
    }
}
fn decode(raw: *mut c_char) -> Value {
    let text = unsafe { CString::from_raw(raw) };
    serde_json::from_str(text.to_str().unwrap()).unwrap()
}
fn source(provider: &str, name: &str, version: &str) -> String {
    format!(
        r#"// @baka-provider 2
module.exports={{manifest:{{apiVersion:2,kind:'provider',author:'Fixture',sourceId:'fixture.v1',id:{provider:?},name:{name:?},version:{version:?},capabilities:['search']}},handlers:{{search:async(request)=>({{items:[{{id:'song',type:'track',title:{name:?}}}],nextCursor:null}})}}}};"#
    )
}
fn entry(script: String) -> Value {
    json!({"id":"org.example.fixture","source":script,"enabled":true,"variables":{}})
}

#[test]
fn v2_independent_install_lazy_call_update_and_failed_update_rollback() {
    let engine = Engine::new();
    let first = engine
        .restore(
            json!([entry(source("org.example.fixture", "First", "1.0.0"))]),
            json!({"import":{"id":"org.example.fixture","isNew":true}}),
        )
        .unwrap();
    let metadata = &first["catalog"][0];
    assert_eq!(metadata["id"], "org.example.fixture");
    assert_eq!(metadata["apiVersion"], 2);
    assert_eq!(metadata["kind"], "provider");
    assert_eq!(metadata["manifest"]["id"], "org.example.fixture");
    assert_eq!(metadata["displayName"], "First");
    assert_eq!(metadata["manifest"]["version"], "1.0.0");
    assert_eq!(metadata["capabilities"], json!(["search"]));
    assert!(metadata.get("methods").is_none());

    let restored = engine.restore(first["plugins"].clone(), json!({})).unwrap();
    assert_eq!(
        unsafe { &*engine.0 }.hosts.lock().unwrap()["org.example.fixture"].state()["state"],
        "pending"
    );
    let result = engine.call("search", json!([{"query":"needle","kind":"music"}]));
    assert!(result.to_string().contains("First"), "{result}");
    assert_eq!(
        unsafe { &*engine.0 }.hosts.lock().unwrap()["org.example.fixture"].state()["state"],
        "ready"
    );

    let mut replacement = restored["plugins"].clone();
    replacement[0]["source"] = json!(source("org.example.fixture", "Renamed display", "1.1.0"));
    let updated = engine.restore(replacement, json!({"import":{"id":"org.example.fixture","isNew":false,"expectedProviderId":"org.example.fixture"}})).unwrap();
    assert_eq!(updated["catalog"][0]["displayName"], "Renamed display");
    assert_eq!(updated["catalog"][0]["version"], "1.1.0");
    for invalid in [
        source("other.provider", "Other", "2.0.0"),
        "module.exports={platform:'org.example.fixture',search:async()=>42}".into(),
        "throw Error('broken update')".into(),
    ] {
        let mut replacement = updated["plugins"].clone();
        replacement[0]["source"] = json!(invalid);
        assert!(
            engine
                .restore(
                    replacement,
                    json!({"import":{"id":"org.example.fixture","isNew":false}})
                )
                .is_err()
        );
        assert_eq!(engine.catalog(), updated["catalog"]);
        assert!(
            engine
                .call("search", json!([{"query":"needle","kind":"music"}]))
                .to_string()
                .contains("Renamed display")
        );
    }
    // Replacing with an earlier compatible source is an explicit rollback.
    let rollback = engine
        .restore(
            first["plugins"].clone(),
            json!({"import":{"id":"org.example.fixture","isNew":false}}),
        )
        .unwrap();
    assert_eq!(rollback["catalog"][0]["version"], "1.0.0");
}

#[test]
fn v2_disabled_update_checks_persisted_identity_without_running_slot() {
    let engine = Engine::new();
    let initial = engine
        .restore(
            json!([entry(source("org.example.fixture", "First", "1.0.0"))]),
            json!({}),
        )
        .unwrap();
    let mut disabled = initial["plugins"].clone();
    disabled[0]["enabled"] = json!(false);
    let disabled = engine.restore(disabled, json!({})).unwrap();
    assert_eq!(disabled["catalog"], json!([]));
    let mut invalid = disabled["plugins"].clone();
    invalid[0]["source"] = json!(source("other.provider", "Other", "2.0.0"));
    let error = engine
        .restore(
            invalid,
            json!({"import":{"id":"org.example.fixture","isNew":false}}),
        )
        .unwrap_err();
    assert!(
        error.contains("manifest id does not match storage identity"),
        "{error}"
    );
    assert_eq!(engine.catalog(), json!([]));
}

#[test]
fn v2_lazy_calls_keep_original_workspace_permits_and_generations() {
    let engine = Engine::new();
    engine
        .restore(
            json!([entry(source("org.example.fixture", "First", "1.0.0"))]),
            json!({}),
        )
        .unwrap();
    engine.workspace(json!({"op":"restore","preferences":null}));
    engine.transition(json!({"type":"unlock","confirmed":true}));
    engine.transition(json!({"type":"switch","mode":"online"}));
    let state = || unsafe { &*engine.0 }.hosts.lock().unwrap()["org.example.fixture"].state();
    assert_eq!(state()["state"], "pending");
    assert_eq!(
        engine
            .try_call("search", json!([{"query":"needle","kind":"music"}]))
            .unwrap_err(),
        "workspace_permit_required"
    );
    assert_eq!(state()["state"], "pending");
    let old_permit = engine.workspace(json!({"op":"permit","capability":"plugin"}));
    let args = json!({"args":[{"query":"needle","kind":"music"}],"workspacePermit":old_permit});
    assert!(
        engine
            .call("search", args.clone())
            .to_string()
            .contains("First")
    );
    let old = unsafe { &*engine.0 }.hosts.lock().unwrap()["org.example.fixture"]
        .ready_host()
        .unwrap();
    engine.transition(json!({"type":"switch","mode":"local"}));
    engine.transition(json!({"type":"switch","mode":"online"}));
    assert_eq!(
        engine.try_call("search", args).unwrap_err(),
        "workspace_request_expired"
    );
    assert_eq!(state()["state"], "pending");
    assert!(
        unsafe { &*engine.0 }
            .rt
            .block_on(old.call_entry("search", &[json!({"query":"needle","kind":"music"})]))
            .is_err()
    );
    let fresh = engine.workspace(json!({"op":"permit","capability":"plugin"}));
    assert!(
        engine
            .call(
                "search",
                json!({"args":[{"query":"needle","kind":"music"}],"workspacePermit":fresh})
            )
            .to_string()
            .contains("First")
    );
}

#[test]
fn v2_explicit_import_fetches_cursor_pages_but_browsing_stays_lazy() {
    let engine = Engine::new();
    let script = r#"// @baka-provider 2
let requests=0;module.exports={
        manifest:{apiVersion:2,kind:'provider',author:'Fixture',sourceId:'fixture.v1',id:'org.example.fixture',name:'Import',version:'1.0.0',capabilities:['links.resolve','collections.members']},
        handlers:{links:{resolve:async r=>r.url==='invalid'?{}:{id:r.url,type:'sheet',title:'Collection'}},collections:{members:async r=>{
            requests++;console.log('page '+requests);
            if(r.entity.id==='cycle')return {items:[{id:String(requests)}],nextCursor:requests%2?'a':'b'};
            if(r.entity.id==='duplicate')return {items:[{id:'same'}],nextCursor:String(requests)};
            if(r.entity.id==='bad-member')return {items:[{title:'No ID'}],nextCursor:null};
            return r.cursor===null?{items:[{id:1,title:'One',privateToken:'kept'}],nextCursor:'second'}:{items:[{id:2,title:'Two'}],nextCursor:null};
        }}}
    };"#;
    engine
        .restore(json!([entry(script.into())]), json!({}))
        .unwrap();
    let page = engine.call(
        "collections.members",
        json!([{"entity":{"id":"normal","type":"sheet"},"limit":30,"cursor":null}]),
    );
    assert_eq!(page["items"].as_array().unwrap().len(), 1);
    assert_eq!(
        engine
            .call("__hostLogs", json!([]))
            .as_array()
            .unwrap()
            .len(),
        1
    );
    let imported = engine.call("__importMusicSheet", json!(["normal"]));
    assert_eq!(imported["title"], "Collection");
    assert_eq!(imported["importedCount"], 2);
    assert_eq!(imported["musicList"][0]["privateToken"], "kept");
    assert_eq!(
        imported["musicList"][0]["providerId"],
        "org.example.fixture"
    );
    assert_eq!(
        engine
            .call("__hostLogs", json!([]))
            .as_array()
            .unwrap()
            .len(),
        3
    );
    for invalid in ["invalid", "cycle", "duplicate", "bad-member"] {
        assert!(
            engine
                .try_call("__importMusicSheet", json!([invalid]))
                .is_err(),
            "{invalid}"
        );
    }
}

#[test]
fn v2_marked_source_selects_lean_host_and_never_falls_back_to_legacy() {
    let engine = Engine::new();
    let script = r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',author:'Fixture',sourceId:'fixture.v1',id:'org.example.fixture',name:'Lean',version:'1.0.0',capabilities:['search']},handlers:{search:async(r,sdk)=>({items:[{id:'one',title:sdk.settings.key,legacy:[typeof require,typeof process,typeof axios,typeof __musicfree_require],temporaryEnv:typeof env}],nextCursor:null})}};"#;
    let mut plugin = entry(script.into());

    plugin["variables"] = json!({"key":"saved setting"});
    let installed = engine.restore(json!([plugin]), json!({})).unwrap();
    let result = engine.call("search", json!([{"query":"test"}]));
    assert_eq!(result["items"][0]["title"], "saved setting");
    assert_eq!(result["items"][0]["temporaryEnv"], "undefined");
    assert_eq!(
        result["items"][0]["legacy"],
        json!(["undefined", "undefined", "undefined", "undefined"])
    );
    let mut invalid = installed["plugins"].clone();
    invalid[0]["source"] = json!("// @baka-provider 2\nmodule.exports={platform:'Legacy'}");
    let error = engine.restore(invalid, json!({})).unwrap_err();
    assert!(error.contains("manifest"), "{error}");
    assert!(!error.contains("plugin-kind:auto"), "{error}");
    let mut legacy = installed["plugins"].clone();
    legacy[0]["source"] = json!("lx.send('inited',{})");
    assert!(engine.restore(legacy, json!({})).is_err());
    assert_eq!(engine.catalog(), installed["catalog"]);
}

#[test]
fn v2_import_preserves_typed_source_identity_and_rejects_inconsistent_snapshots() {
    let engine = Engine::new();
    let script = r#"// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',author:'Fixture',sourceId:'fixture.v1',id:'org.example.fixture',name:'Snapshot',version:'1.0.0',capabilities:['links.resolve','collections.members']},handlers:{
links:{resolve:async r=>({id:r.url,type:'sheet'})},collections:{members:async r=>{
const start=Number(r.cursor||0),end=Math.min(start+r.limit,1050);
const result={items:Array.from({length:end-start},(_,offset)=>{const n=start+offset;return {id:n===1?'0':n,source:n===2?'other':'primary',providerData:{token:n},title:'Track '+n}}),nextCursor:end<1050?String(end):null,total:r.entity.id==='total'?1051:1050};
if(r.entity.id==='changing-total'&&start)result.total=1051;
if(['revision','accountRevision','sourceRevision'].includes(r.entity.id))result[r.entity.id]=start?'changed':'original';
return result;
}}}};"#;
    engine
        .restore(json!([entry(script.into())]), json!({}))
        .unwrap();
    let imported = engine.call("__importMusicSheet", json!(["valid"]));
    let tracks = imported["musicList"].as_array().unwrap();
    assert_eq!(tracks.len(), 1050);
    assert_eq!(tracks[0]["id"], json!(0));
    assert_eq!(tracks[1]["id"], json!("0"));
    assert_eq!(tracks[2]["id"], json!(2));
    assert_eq!(tracks[2]["source"], "other");
    assert_eq!(tracks[1049]["providerData"]["token"], 1049);
    for invalid in [
        "total",
        "changing-total",
        "revision",
        "accountRevision",
        "sourceRevision",
    ] {
        assert!(
            engine
                .try_call("__importMusicSheet", json!([invalid,{"sync":true}]))
                .is_err(),
            "{invalid}"
        );
    }
}
