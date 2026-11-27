#[path = "support/requested_allocations.rs"]
mod allocations;
use allocations::measured;

#[test]
fn backup_ffi_returns_the_shared_codec_encoding_unchanged() {
    use std::ffi::CString;
    for request in [
        serde_json::json!({
            "op":"create",
            "createdAt":123,
            "musicSheets":[{"ownerId":"baka","id":"list","title":"音楽","musicList":[]}],
            "plugins":[{"srcUrl":"https://example.test/plugin.js","version":"1.2.3"}]
        }),
        serde_json::json!({
            "op":"parse",
            "payload":{"schema":baka_core::backup::SCHEMA,"version":5,"data":{"musicSheets":[],"plugins":[]}}
        }),
    ] {
        let expected = baka_core::backup::command(&request).unwrap().to_string();
        let input = CString::new(request.to_string()).unwrap();
        let ptr = unsafe { baka_ffi::baka_backup_codec(input.as_ptr()) };
        assert!(!ptr.is_null());
        let actual = unsafe { CString::from_raw(ptr) };
        assert_eq!(actual.to_str().unwrap(), expected);
    }
}

#[test]
fn create_reuses_encoded_output_and_avoids_the_size_check_string_allocation() {
    let request = serde_json::json!({
        "op":"create",
        "createdAt":123,
        "musicSheets":[{
            "ownerId":"baka",
            "id":"list",
            "title":"Fixture",
            "musicList":[{
                "providerId":"test.provider",
                "kind":"music",
                "id":7,
                "title":"Fixture track",
                "metadata":{"opaque": "x".repeat(4 * 1024 * 1024)}
            }]
        }],
        "plugins":[]
    });

    // Models the former FFI path: one temporary encoding for the size check,
    // then a second full encoding for the returned JSON string. command's new
    // counting pass allocates no output bytes; only allocations are compared.
    let original = || {
        let envelope = baka_core::backup::command(&request).unwrap();
        assert!(envelope.to_string().len() <= baka_core::backup::MAX_BYTES);
        envelope.to_string()
    };
    drop(original());
    drop(baka_core::backup::command_encoded(&request).unwrap());
    let (reference, reference_bytes) = measured(original);
    let (optimized, optimized_bytes) =
        measured(|| baka_core::backup::command_encoded(&request).unwrap());

    assert_eq!(optimized, reference);
    assert!(
        reference_bytes >= optimized_bytes + optimized.len(),
        "reference allocated {reference_bytes} bytes; encoded path allocated {optimized_bytes} for {} JSON bytes",
        optimized.len()
    );
    eprintln!(
        "backup create allocated bytes: reference={reference_bytes}, encoded={optimized_bytes}, saved={}",
        reference_bytes - optimized_bytes
    );
}

#[test]
fn parse_counts_bytes_without_allocating_a_full_temporary_encoding() {
    let request = serde_json::json!({
        "op":"parse",
        "payload":{
            "schema":baka_core::backup::SCHEMA,
            "version":5,
            "data":{"musicSheets":[],"plugins":[]},
            "extra":{"opaque":"x".repeat(4 * 1024 * 1024)}
        }
    });
    let original = || {
        let payload = &request["payload"];
        assert!(payload.to_string().len() <= baka_core::backup::MAX_BYTES);
        baka_core::backup::parse(payload).unwrap().to_string()
    };
    drop(original());
    drop(baka_core::backup::command_encoded(&request).unwrap());
    let (reference, reference_bytes) = measured(original);
    let (optimized, optimized_bytes) =
        measured(|| baka_core::backup::command_encoded(&request).unwrap());
    assert_eq!(optimized, reference);
    assert!(reference_bytes >= optimized_bytes + 4 * 1024 * 1024);
    assert!(optimized_bytes < 64 * 1024);
    eprintln!(
        "backup parse allocated bytes: reference={reference_bytes}, counted={optimized_bytes}, saved={}",
        reference_bytes - optimized_bytes
    );
}

#[test]
fn entry_capability_checks_do_not_copy_opaque_manifest_metadata() {
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap();
    runtime.block_on(async {
        let host = baka_plugin_host::PluginHost::new("test.fixture").await.unwrap();
        host.load_v2_script(&format!(
            "// @baka-provider 2\nmodule.exports={{manifest:{{apiVersion:2,kind:'provider',author:'Test',sourceId:'fixture.v1',id:'test.fixture',name:'Fixture',version:'1.2.3',capabilities:['media.prepare'],extra:{{opaque:{}}}}},handlers:{{media:{{prepare:r=>r}}}}}}",
            serde_json::json!("x".repeat(4 * 1024 * 1024))
        )).await.unwrap();
        let args = [serde_json::json!({"entity":{"id":7}})];
        drop(host.call_entry("media.prepare", &args).await.unwrap());
        drop(host.manifest().await.unwrap());

        // The previous call_entry performed exactly this manifest clone before
        // preparing and executing the same handler request.
        let (snapshot, clone_bytes) = measured(|| runtime_manifest_snapshot(&host));
        assert_eq!(snapshot["extra"]["opaque"].as_str().unwrap().len(), 4 * 1024 * 1024);
        drop(snapshot);
        let (output, call_bytes) = measured(|| {
            let mut call = std::pin::pin!(host.call_entry("media.prepare", &args));
            use std::future::Future;
            match call.as_mut().poll(&mut std::task::Context::from_waker(
                futures_util::task::noop_waker_ref(),
            )) {
                std::task::Poll::Ready(result) => result.unwrap(),
                std::task::Poll::Pending => panic!("synchronous fixture unexpectedly parked"),
            }
        });
        assert_eq!(output["entity"]["id"], 7);
        assert!(clone_bytes >= 4 * 1024 * 1024);
        assert!(call_bytes < 64 * 1024, "call allocated {call_bytes} bytes");
        eprintln!("capability check removed manifest clone: {clone_bytes} requested bytes; whole fixture call uses {call_bytes} requested bytes");

        let mut changed = host.manifest().await.unwrap();
        changed["capabilities"] = serde_json::json!([]);
        assert_eq!(host.call_entry("media.prepare", &args).await.unwrap(), output);
        assert!(host.call_entry("search", &args).await.unwrap_err().to_string().contains("undeclared V2 capability: search"));
        let unloaded = baka_plugin_host::PluginHost::new("test.fixture").await.unwrap();
        assert!(unloaded.call_entry("media.prepare", &args).await.unwrap_err().to_string().contains("V2 package not loaded"));
    });
}

fn runtime_manifest_snapshot(host: &baka_plugin_host::PluginHost) -> serde_json::Value {
    use std::future::Future;
    let mut manifest = std::pin::pin!(host.manifest());
    match manifest.as_mut().poll(&mut std::task::Context::from_waker(
        futures_util::task::noop_waker_ref(),
    )) {
        std::task::Poll::Ready(result) => result.unwrap(),
        std::task::Poll::Pending => panic!("immutable manifest snapshot unexpectedly parked"),
    }
}
