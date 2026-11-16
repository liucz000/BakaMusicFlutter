//! Offline Node Buffer compatibility used by MusicFree media-source plugins.
use baka_plugin_host::PluginHost;
use serde_json::json;

#[tokio::test]
async fn byte_api_matches_desktop_node_buffer_vectors() {
    let host = PluginHost::new("node-buffer-parity").await.unwrap();
    host.eval(include_str!("fixtures/buffer_contract.js"))
        .await
        .unwrap();
    let result = host.eval_json("__bufferContract()").await.unwrap();
    let expected: serde_json::Value =
        serde_json::from_str(include_str!("buffer_node_vectors.json")).unwrap();
    for (group, value) in expected.as_object().unwrap() {
        assert_eq!(&result[group], value, "Buffer contract group: {group}");
    }
}

#[tokio::test]
async fn concat_preserves_bytes_views_lengths_and_copy_semantics() {
    let host = PluginHost::new("buffer-compat").await.unwrap();
    let result = host
        .eval_json(
            r#"(() => {
        const { Buffer: B } = require('buffer');
        const source = B.from('00112233', 'hex');
        const view = new Uint8Array(source.buffer, source.byteOffset + 1, 2);
        const joined = B.concat([B.from([0xfa, 0x55]), view]);
        source[1] = 0xff;
        return {
            sameGlobal: B === Buffer,
            isBuffer: B.isBuffer(joined),
            bytes: joined.toString('hex'),
            short: B.concat([B.from([1, 2]), B.from([3, 4])], 3).toString('hex'),
            padded: B.concat([B.from([1]), new Uint8Array([2])], 4).toString('hex'),
            zero: B.concat([source], 0).length,
            empty: B.concat([]).length,
            emptyWithLength: B.concat([], 8).length,
            emptyIgnoresLength: B.concat([], -1).length,
            utf8: B.concat([B.from('汽水'), B.from('音乐')]).toString('utf8'),
            base64: B.concat([B.from('ZmE=', 'base64'), B.from('55')]).toString('base64'),
        };
    })()"#,
        )
        .await
        .unwrap();
    assert_eq!(
        result,
        json!({
            "sameGlobal": true, "isBuffer": true, "bytes": "fa551122",
            "short": "010203", "padded": "01020000", "zero": 0,
            "empty": 0, "emptyWithLength": 0, "emptyIgnoresLength": 0,
            "utf8": "汽水音乐", "base64": "ZmE1NQ=="
        })
    );
}

#[tokio::test]
async fn concat_rejects_invalid_arguments_even_after_output_is_full() {
    let host = PluginHost::new("buffer-errors").await.unwrap();
    let result = host
        .eval_json(
            r#"(() => {
        const cases = [
            () => Buffer.concat('abc'),
            () => Buffer.concat([[1, 2]]),
            () => Buffer.concat([new Uint16Array([1])]),
            () => Buffer.concat([Buffer.from([1]), null], 1),
            () => Buffer.concat([Buffer.from([1])], '1'),
            () => Buffer.concat([Buffer.alloc(0)], -1),
            () => Buffer.concat([Buffer.alloc(0)], 1.5),
            () => Buffer.concat([Buffer.alloc(0)], NaN),
            () => Buffer.concat([Buffer.alloc(0)], Infinity),
        ];
        return cases.map(run => { try { run(); return 'no error'; } catch (e) { return e.name; } });
    })()"#,
        )
        .await
        .unwrap();
    assert_eq!(
        result,
        json!([
            "TypeError",
            "TypeError",
            "TypeError",
            "TypeError",
            "TypeError",
            "RangeError",
            "RangeError",
            "RangeError",
            "RangeError"
        ])
    );
}
