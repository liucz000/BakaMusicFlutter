use baka_plugin_host::PluginHost;
use serde_json::json;

#[tokio::test]
async fn storage_survives_host_recreation_and_isolates_plugins() {
    let root = std::env::temp_dir().join(format!(
        "baka-storage-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    let script = "module.exports={read:async key=>require('baka/storage').getItem(key),write:async(key,value)=>require('baka/storage').setItem(key,value),remove:async key=>require('baka/storage').removeItem(key)}";
    let a = PluginHost::new("a").await.unwrap();
    a.configure_storage(&root).await.unwrap();
    a.load_script(script).await.unwrap();
    a.call_entry("write", &[json!("user-1"), json!("identity-1")])
        .await
        .unwrap();
    a.call_entry("write", &[json!("user-2"), json!("identity-2")])
        .await
        .unwrap();
    drop(a);
    let a = PluginHost::new("a").await.unwrap();
    a.configure_storage(&root).await.unwrap();
    a.load_script(script).await.unwrap();
    assert_eq!(
        a.call_entry("read", &[json!("user-1")]).await.unwrap(),
        json!("identity-1")
    );
    assert_eq!(
        a.call_entry("read", &[json!("user-2")]).await.unwrap(),
        json!("identity-2")
    );
    let b = PluginHost::new("b").await.unwrap();
    b.configure_storage(&root).await.unwrap();
    b.load_script(script).await.unwrap();
    assert_eq!(
        b.call_entry("read", &[json!("user-1")]).await.unwrap(),
        json!(null)
    );
    a.call_entry("remove", &[json!("user-1")]).await.unwrap();
    assert_eq!(
        a.call_entry("read", &[json!("user-1")]).await.unwrap(),
        json!(null)
    );
    assert_eq!(
        a.call_entry("read", &[json!("user-2")]).await.unwrap(),
        json!("identity-2")
    );
    assert!(
        a.call_entry(
            "write",
            &[json!("oversize"), json!("x".repeat(10 * 1024 * 1024 + 1))]
        )
        .await
        .is_err()
    );
    assert_eq!(
        a.call_entry("read", &[json!("user-2")]).await.unwrap(),
        json!("identity-2")
    );
    std::fs::remove_dir_all(root).unwrap();
}
