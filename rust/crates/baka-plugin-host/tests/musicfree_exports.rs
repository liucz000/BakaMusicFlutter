//! Desktop MusicFree loader parity, without third-party code or credentials.
use baka_plugin_host::PluginHost;
use serde_json::json;

#[tokio::test]
async fn desktop_export_precedence_and_method_receiver() {
    for (source, expected) in [
        (
            "module.exports={platform:'CommonJS',probe(){return this.platform}};",
            "CommonJS",
        ),
        (
            "exports.platform='Alias'; exports.probe=function(){return this.platform};",
            "Alias",
        ),
        (
            "return {platform:'Returned',probe(){return this.platform}};",
            "Returned",
        ),
        (
            "module.exports={platform:'CommonJS',probe(){return this.platform}}; return {platform:'Returned'};",
            "CommonJS",
        ),
        (
            "Object.defineProperty(exports,'__esModule',{value:true}); Object.defineProperty(exports,'default',{get:()=>plugin,enumerable:true}); const plugin={platform:'Parcel',probe(){return this.platform}};",
            "Parcel",
        ),
        (
            "module.exports={platform:'Outer',default:{platform:'Default',probe(){return this.platform}}}; return {platform:'Returned'};",
            "Default",
        ),
        (
            "module.exports={platform:'String default',default:'not an object',probe(){return this.platform}};",
            "String default",
        ),
    ] {
        let host = PluginHost::new("exports-fixture").await.unwrap();
        host.load_musicfree_script(source).await.unwrap();
        assert_eq!(
            host.call_entry("probe", &[]).await.unwrap(),
            json!(expected)
        );
        assert_eq!(host.eval_json("module.loaded").await.unwrap(), true);
    }
}

#[tokio::test]
async fn initialization_promise_and_commonjs_scope_match_desktop() {
    let host = PluginHost::new("initialization-fixture").await.unwrap();
    host.eval("globalThis.env={userVariables:{test:'value'}};globalThis.process={env:env,platform:'fixture'};").await.unwrap();
    host.load_musicfree_script(r#"
        const hidden = 'local';
        const plugin = {platform:'Initialized', before:module.loaded, ready:false,
            probe(){return {before:this.before,ready:this.ready,os:process.platform,value:env.userVariables.test,alias:require === __musicfree_require}}};
        process.ensurePluginInitialized.then(() => {plugin.ready=module.loaded});
        exports.default=plugin;
    "#).await.unwrap();
    assert_eq!(
        host.call_entry("probe", &[]).await.unwrap(),
        json!({"before":false,"ready":true,"os":"fixture","value":"value","alias":true})
    );
    assert_eq!(host.eval_json("typeof hidden").await.unwrap(), "undefined");
}

#[tokio::test]
async fn invalid_exports_are_not_repaired_with_invented_metadata() {
    for source in [
        "const nothing=1;",
        "module.exports={default:{}};",
        "module.exports={platform:'   '};",
        "module.exports={platform:'constructor'};",
        "module.exports={platform:'x'.repeat(129)};",
        "return 'not an object';",
        "module.exports={platform:'Outer',default:{platform:''}};",
    ] {
        let host = PluginHost::new("invalid-exports-fixture").await.unwrap();
        assert!(
            host.load_musicfree_script(source).await.is_err(),
            "accepted {source}"
        );
    }
}

#[tokio::test]
#[ignore = "requires BAKA_MUSICFREE_IMPORT_SAMPLE pointing to a local script"]
async fn local_musicfree_sample_imports() {
    let path = std::env::var_os("BAKA_MUSICFREE_IMPORT_SAMPLE").expect("set sample path");
    let source = std::fs::read_to_string(path).unwrap();
    let host = PluginHost::new("local-import").await.unwrap();
    host.eval("globalThis.env={userVariables:{},getUserVariables(){return this.userVariables},os:'windows',appVersion:'0.1.0',lang:'zh-CN'};globalThis.process={env:env,platform:env.os,version:env.appVersion};").await.unwrap();
    host.load_musicfree_script(&source).await.unwrap();
    assert_eq!(host.eval_json("typeof module.exports.platform === 'string' && typeof module.exports.getMediaSource === 'function'").await.unwrap(), true);
}
