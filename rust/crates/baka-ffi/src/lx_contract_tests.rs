//! Reference vectors exercise the actual converted source in lean QuickJS.
use super::*;

async fn host(body: &str, setup: &str) -> PluginHost {
    let original = format!(
        "lx.on('request',()=> 'https://fixture.invalid/ok');\n{body}\nlx.send('inited',{{sources:{{tx:{{type:'music',actions:['musicUrl'],qualitys:['128k']}}}}}});"
    );
    let (source, manifest) = generated(
        &json!({"source":original,"id":"lx-contract-vectors"}),
        vec!["qq.v1".into()],
        vec!["128k".into()],
    )
    .unwrap();
    let host = PluginHost::new(manifest["id"].as_str().unwrap())
        .await
        .unwrap();
    if !setup.is_empty() {
        host.eval(setup).await.unwrap();
    }
    host.load_v2_script(&source).await.unwrap();
    host.call_entry("media.resolve", &[json!({"__bakaLxInitialize":true})])
        .await
        .unwrap();
    host
}

#[tokio::test]
async fn legacy_buffer_vectors_preserve_utf16_binary_identity_and_java_base64() {
    let host = host(r#"
const b=lx.utils.buffer;
const cases=[[240,159,152,128],[237,160,189,237,184,128],[255],[128],[192],[224],[226,40,161],[192,175],[237,160,128]];
globalThis.vectors=cases.map(bytes=>{
 const text=b.bufToString(bytes);
 return [Array.from({length:text.length},(_,i)=>text.charCodeAt(i)),b.bufToString(bytes,'base64')];
});
globalThis.encoded=[b.bufToString(b.from('\ud83d\ude00'),'hex'),b.bufToString(b.from('\ud800'),'hex')];
const view=new Uint8Array([97,98]);
globalThis.identity=b.bufToString(view,'binary')===view;
globalThis.hexes=['f','fg','g1','1g','abc','00\nff'].map(v=>Array.from(b.from(v,'hex')));
globalThis.caseSensitive=b.bufToString(b.from('ff','HEX'),'hex');
globalThis.unpadded=b.bufToString(b.from('YQ\n','base64'));
globalThis.androidBase64=['Y!Q==','YR==','YQ','YWJ','Y_Q-=='].map(v=>b.bufToString(b.from(v,'base64')));
globalThis.badBase64=['Y','YQ=','YQ===','YQ==YQ=='].map(v=>{try{b.from(v,'base64');return false;}catch(_){return true;}});
globalThis.rejected=[()=>b.from('a','binary'),()=>b.from(view),()=>b.from(new ArrayBuffer(1)),()=>b.from('','hex')].map(fn=>{try{fn();return false;}catch(_){return true;}});
"#, "").await;
    assert_eq!(
        host.eval_json("vectors").await.unwrap(),
        json!([
            [[0x07d8, 0], "35gA"],
            [[0xd83d, 0xde00], "8J+YgA=="],
            [[0xf000], "74CA"],
            [[0], "AA=="],
            [[0], "AA=="],
            [[0], "AA=="],
            [[0x2a21], "4qih"],
            [[47], "Lw=="],
            [[0xd800], "Pw=="]
        ])
    );
    assert_eq!(
        host.eval_json("encoded").await.unwrap(),
        json!(["eda0bdedb880", "eda080"])
    );
    assert_eq!(host.eval_json("identity").await.unwrap(), true);
    assert_eq!(
        host.eval_json("hexes").await.unwrap(),
        json!([[15], [15], [0], [1], [171, 12], [0, 255]])
    );
    assert_eq!(
        host.eval_json("[caseSensitive,unpadded,rejected]")
            .await
            .unwrap(),
        json!(["6666", "a", [true, true, true, true]])
    );
    assert_eq!(
        host.eval_json("androidBase64").await.unwrap(),
        json!(["a", "a", "a", "ab", "a"])
    );
    assert_eq!(
        host.eval_json("badBase64").await.unwrap(),
        json!([true, true, true, true])
    );
    // Buffer remains standard UTF-8; only the LX utility contract is legacy.
    assert_eq!(
        host.eval_json(r"Buffer.from('\ud83d\ude00').toString('hex')")
            .await
            .unwrap(),
        "f09f9880"
    );
    host.shutdown();
}

#[tokio::test]
async fn legacy_crypto_vectors_and_native_message_guards() {
    let host=host(r#"
const {crypto:c,buffer:b}=lx.utils;
globalThis.cryptoVectors=[c.md5('\ud83d\ude00'),c.md5('你好+ %'),
 b.bufToString(c.aesEncrypt('hello','aes-128-cbc','0123456789abcdef','a'),'hex'),
 b.bufToString(c.aesEncrypt('hello','aes-128-cbc','0123456789abcdef','abcdefghijklmnopMORE'),'hex')];
globalThis.failures=[()=>c.md5(new Uint8Array([97])),()=>c.md5('\ud800'),
 ()=>c.md5('中'.repeat(116509)),()=>b.from('A'.repeat(1048577),'base64'),
 ()=>b.bufToString(new Uint8Array(1048577),'base64'),
 ()=>c.aesEncrypt('x','aes-256-cbc','0123456789abcdef','a'),
 ()=>lx.request('http://127.0.0.1:9/',{body:'x'.repeat(2097153)},()=>{})
].map(fn=>{try{fn();return false;}catch(_){return true;}});
globalThis.invalidCrypto=[c.aesEncrypt('hello','aes-128-ecb','short','').length,c.rsaEncrypt('hello','invalid key').length];
"#,"").await;
    assert_eq!(
        host.eval_json("cryptoVectors").await.unwrap(),
        json!([
            "2a02eac39d716a70ecf37579185927b6",
            "edc1329da762948ba12b0c8d1202b330",
            "7c8b4bef26ebea30258bf672bf1fbf99",
            "cbc712cab0ebcab287d2e1919773dbe8"
        ])
    );
    assert_eq!(
        host.eval_json("failures").await.unwrap(),
        json!([true, true, true, true, true, true, true])
    );
    assert_eq!(
        host.eval_json("invalidCrypto").await.unwrap(),
        json!([0, 0])
    );
    host.shutdown();
}

#[tokio::test]
async fn long_timers_chunk_without_clamping_and_reject_invalid_arguments() {
    let setup = r#"
globalThis.tasks=[];
globalThis.setTimeout=(fn,ms)=>{const id=tasks.length;tasks.push({fn,ms,cancelled:false});return id;};
globalThis.clearTimeout=id=>{tasks[id].cancelled=true;};
"#;
    let host=host(r#"
globalThis.ticks=[];
globalThis.longId=setTimeout(v=>ticks.push(v),61001.9,'long');
const shortId=setTimeout(()=>ticks.push('cancelled'),3);clearTimeout(shortId);
globalThis.invalidTimers=[()=>setTimeout('code',1),()=>setTimeout(()=>{},-1),()=>setTimeout(()=>{},'1')].map(fn=>{try{fn();return false;}catch(_){return true;}});
"#,setup).await;
    assert_eq!(
        host.eval_json("[longId,tasks.map(t=>[t.ms,t.cancelled]),invalidTimers]")
            .await
            .unwrap(),
        json!([
            0,
            [[60000, false], [3, true], [60000, true]],
            [true, true, true]
        ])
    );
    assert_eq!(
        host.eval_json("tasks[0].fn();[ticks,tasks[3].ms]")
            .await
            .unwrap(),
        json!([[], 1001])
    );
    assert_eq!(
        host.eval_json("tasks[3].fn();tasks[1].fn();ticks")
            .await
            .unwrap(),
        json!(["long"])
    );
    assert_eq!(host.eval_json("const id=setTimeout(()=>ticks.push('bad'),120001);tasks[4].fn();clearTimeout(id);tasks[5].fn();[tasks[5].cancelled,ticks]").await.unwrap(),json!([true,["long"]]));
    assert_eq!(
        host.eval_json(
            "setTimeout(()=>{},1e-7);setTimeout(()=>{},1e21);tasks.slice(-2).map(t=>t.ms)"
        )
        .await
        .unwrap(),
        json!([1, 1])
    );
    host.shutdown();
}

#[tokio::test]
async fn source_that_never_sends_inited_rejects_at_real_watchdog() {
    let owner = Arc::new(crate::plugin_lifecycle::Owner::default());
    let lease = owner.capture().unwrap();
    let request = json!({"id":"never-inited","source":"lx.on('request',()=>null);"});
    let result = tokio::time::timeout(
        Duration::from_secs(70),
        super::convert(&request, Default::default(), &lease),
    )
    .await
    .unwrap();
    assert!(
        result
            .unwrap_err()
            .contains("LX initialization timed out before inited")
    );
}

#[tokio::test]
async fn source_qualities_use_lx_order_and_prepared_git_local_music_urls_work() {
    let source = r#"
lx.on('request',({source,action,info})=>{if(action!=='musicUrl')throw Error('action changed');return 'https://fixture.invalid/'+source;});
lx.send('inited',{sources:{
 tx:{type:'music',actions:['musicUrl'],qualitys:['master','unknown','128k','128k','atmos_plus']},
 kg:{type:'music',actions:['musicUrl'],qualitys:['atmos_plus','320k']},
 git:{type:'music',actions:['musicUrl'],qualitys:['hires','flac','128k']},
 local:{type:'music',actions:['musicUrl','lyric','pic'],qualitys:[]}
}});
"#;
    let owner = Arc::new(crate::plugin_lifecycle::Owner::default());
    let converted = super::convert(
        &json!({"id":"source-contracts","source":source}),
        Default::default(),
        &owner.capture().unwrap(),
    )
    .await
    .unwrap();
    assert_eq!(
        converted["initializedSources"]["tx"]["qualities"],
        json!(["128k", "atmos_plus", "master"])
    );
    assert_eq!(
        converted["initializedSources"]["kg"]["qualities"],
        json!(["320k"])
    );
    assert_eq!(
        converted["initializedSources"]["git"]["qualities"],
        json!(["128k", "flac"])
    );
    assert!(
        converted["manifest"]["sources"]
            .as_array()
            .unwrap()
            .contains(&json!("git.v1"))
    );
    assert!(
        converted["manifest"]["sources"]
            .as_array()
            .unwrap()
            .contains(&json!("local.v1"))
    );
    let host = PluginHost::new(converted["id"].as_str().unwrap())
        .await
        .unwrap();
    host.load_v2_script(converted["source"].as_str().unwrap())
        .await
        .unwrap();
    for (source, quality) in [("git", json!("flac")), ("local", Value::Null)] {
        let result=host.call_entry("media.resolve",&[json!({"quality":quality,"context":{"protocol":"lx","source":source,"musicInfo":{}}})]).await.unwrap();
        assert_eq!(result["url"], format!("https://fixture.invalid/{source}"));
    }
    assert!(
        host.call_entry(
            "media.resolve",
            &[json!({"quality":"hires","context":{"protocol":"lx","source":"git","musicInfo":{}}})]
        )
        .await
        .is_err()
    );
    host.shutdown();
}

#[tokio::test]
async fn lx_abort_settles_callback_once_and_does_not_start_transport() {
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    listener.set_nonblocking(true).unwrap();
    let url = format!("http://{}/", listener.local_addr().unwrap());
    let body = format!(
        r#"
globalThis.callbacks=0;
lx.on('request',()=>new Promise((resolve,reject)=>{{
 const abort=lx.request({url},{{}},(error,response,body)=>{{
  callbacks++;
  if(!(error instanceof Error)||response!==null||body!==null)return reject(Error('abort callback mismatch'));
  resolve('https://fixture.invalid/aborted');
 }});
 abort();abort();
}}));
"#,
        url = json!(url)
    );
    let host = host(&body, "").await;
    let result = host
        .call_entry(
            "media.resolve",
            &[json!({"quality":"128k","context":{"protocol":"lx","source":"tx","musicInfo":{}}})],
        )
        .await
        .unwrap();
    assert_eq!(result["url"], "https://fixture.invalid/aborted");
    assert_eq!(host.eval_json("callbacks").await.unwrap(), 1);
    assert!(matches!(listener.accept(),Err(e) if e.kind()==std::io::ErrorKind::WouldBlock));
    host.shutdown();
}
