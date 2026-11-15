//! Offline LX event compatibility. Never check configured third-party scripts in.
use baka_plugin_host::PluginHost;
use serde_json::json;

async fn load_lx(source: &str) -> PluginHost {
    let host = PluginHost::new("lx-compat").await.unwrap();
    let prelude = format!(
        "const __pluginCode = {}; const __pluginName = 'LX fixture';\n{}\n{}",
        serde_json::to_string(source).unwrap(),
        include_str!("../src/lx_adapter.js"),
        include_str!("../src/lx_runtime.js"),
    );
    host.load_script_with_prelude(source, &prelude)
        .await
        .unwrap();
    host
}

const INIT: &str =
    "lx.send(lx.EVENT_NAMES.inited, {sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});";

#[tokio::test]
async fn spatial_qualities_are_preserved_and_fall_back_in_order() {
    let host = load_lx("lx.on('request', () => 'https://example.test/audio');").await;
    host.eval("lx.send('inited', {sources:{tx:{actions:['musicUrl'],qualitys:['atmos_ultra','atmos_pro','atmos_plus','atmos']}}}); __finishLx();").await.unwrap();
    assert_eq!(
        host.eval_json("module.exports.sources.tx.qualities")
            .await
            .unwrap(),
        json!(["atmos_ultra", "atmos_pro", "atmos_plus", "atmos"])
    );
    assert_eq!(
        host.eval_json(
            "getLxQualityFallbacks('atmos_ultra', ['atmos','atmos_plus','atmos_pro','atmos_ultra'])"
        )
        .await
        .unwrap(),
        json!(["atmos_ultra", "atmos_pro", "atmos_plus", "atmos"])
    );
    assert_eq!(
        host.eval_json(
            "getLxQualityFallbacks('atmos_pro', ['atmos','atmos_plus','atmos_pro','atmos_ultra'])"
        )
        .await
        .unwrap(),
        json!(["atmos_pro", "atmos_plus", "atmos"])
    );
}

#[tokio::test]
async fn update_alert_is_bounded_one_shot_and_does_not_log_arbitrary_fields() {
    let host = load_lx("lx.send('updateAlert',{log:'x'.repeat(1100),updateUrl:'  https://example.test/update  ',secret:'private'});lx.send('updateAlert',{log:'ignored'});").await;
    let event = host.take_lx_update().unwrap();
    assert_eq!(event["log"].as_str().unwrap().len(), 1024);
    assert_eq!(event["updateUrl"], "https://example.test/update");
    assert!(event.get("secret").is_none());
    assert!(host.logs().is_empty());
    assert!(host.take_lx_update().is_none());
    let invalid =
        load_lx("lx.send('updateAlert',[]);lx.send('updateAlert',{log:'ignored'});").await;
    assert!(invalid.take_lx_update().is_none());
}

#[tokio::test]
async fn source_qualities_fall_back_by_array_type_and_ignore_malformed_neighbors() {
    let host = load_lx("lx.on('request', () => 'https://example.test/audio');").await;
    host.eval(r#"lx.send('inited', {sources:{
        tx:{type:'music',actions:['musicUrl'],qualitys:'invalid',qualities:['flac','128k','flac',null,42,'bogus']},
        kg:{type:'music',actions:['musicUrl'],qualitys:{},qualities:{}},
        kw:{type:'video',actions:['musicUrl'],qualitys:['128k']},
        wy:{type:'music',actions:['musicUrl'],qualitys:[],qualities:['128k']},
        mg:{actions:['musicUrl'],qualitys:['320k']}
    }}); __finishLx();"#).await.unwrap();
    assert_eq!(
        host.eval_json("module.exports.sources").await.unwrap(),
        json!({
            "tx":{"actions":["musicUrl"],"qualities":["flac","128k"]},
            "mg":{"actions":["musicUrl"],"qualities":["320k"]}
        })
    );
}

#[tokio::test]
async fn malformed_source_containers_and_descriptors_are_rejected() {
    for data in [
        "null",
        "[]",
        "{}",
        "{sources:[]}",
        "{sources:'invalid'}",
        "{sources:Object.assign([],{tx:{actions:['musicUrl'],qualitys:['128k']}})}",
        "{sources:{tx:Object.assign([],{actions:['musicUrl'],qualitys:['128k']})}}",
        "{sources:{tx:{actions:['musicUrl'],qualitys:'128k'}}}",
    ] {
        let host = load_lx("lx.on('request', () => 'https://example.test/audio');").await;
        assert!(
            host.eval(&format!("lx.send('inited', {data})"))
                .await
                .is_err(),
            "accepted {data}"
        );
        assert!(host.eval("__finishLx()").await.is_err());
    }
}

#[tokio::test]
async fn optional_config_view_does_not_replace_request_handler_or_initialize_plugin() {
    for config_first in [false, true] {
        let request = "lx.on(lx.EVENT_NAMES.request, async ({source,action,info}) => {
            if(source !== 'tx' || action !== 'musicUrl' || info.type !== '128k') throw Error('bad request');
            return 'https://example.test/song.mp3';
        });";
        let config = "lx.on(lx.EVENT_NAMES.showConfigView, () => { throw Error('view must not run during import'); });
            lx.send(lx.EVENT_NAMES.showConfigView, {title:'Fixture'});";
        let source = if config_first {
            format!("{config}\n{request}")
        } else {
            format!("{request}\n{config}")
        };
        let host = load_lx(&source).await;
        assert_eq!(
            host.eval_json("lx.EVENT_NAMES.showConfigView")
                .await
                .unwrap(),
            "showConfigView"
        );
        assert!(host.eval("__finishLx()").await.is_err());
        host.eval(INIT).await.unwrap();
        host.eval("__finishLx()").await.unwrap();
        let result = host
            .call_entry(
                "getMediaSource",
                &[
                    json!({"id":"fixture","title":"Fixture"}),
                    json!("128k"),
                    json!("tx"),
                ],
            )
            .await
            .unwrap();
        assert_eq!(result, json!({"url":"https://example.test/song.mp3"}));
        assert!(host.eval(INIT).await.is_err());
    }
}

#[tokio::test]
async fn optional_config_view_keeps_required_handler_and_event_validation() {
    let host = load_lx("lx.on(lx.EVENT_NAMES.showConfigView, () => {});").await;
    host.eval(INIT).await.unwrap();
    assert!(host.eval("__finishLx()").await.is_err());
    for script in [
        "lx.on(undefined, () => {})",
        "lx.on('unknown', () => {})",
        "lx.on('inited', () => {})",
        "lx.on('request', null)",
        "lx.on('showConfigView', null)",
        "lx.send('unknown', {})",
    ] {
        assert!(host.eval(script).await.is_err(), "accepted {script}");
    }
}

/// Opt-in import-only probe; the source and embedded credentials stay outside Git.
#[tokio::test]
#[ignore = "requires BAKA_LX_IMPORT_SAMPLE pointing to a local script"]
async fn local_lx_sample_imports() {
    let path = std::env::var_os("BAKA_LX_IMPORT_SAMPLE").expect("set BAKA_LX_IMPORT_SAMPLE");
    let source = std::fs::read_to_string(path).unwrap();
    let host = load_lx(&source).await;
    host.eval("__finishLx()").await.unwrap();
    assert_eq!(host.eval_json("module.exports.kind").await.unwrap(), "lx");
    assert!(
        host.eval_json("Object.keys(module.exports.sources).length > 0")
            .await
            .unwrap()
            .as_bool()
            .unwrap()
    );
}
