use baka_plugin_host::PluginHost;
use serde_json::json;

#[tokio::test]
async fn mapped_collections_preserve_cheerio_semantics() {
    let host = PluginHost::new("cheerio-map").await.unwrap();
    let result = host
        .eval_json(
            r#"(() => {
        const $ = require('cheerio').load('<ul><li>A</li><li>B</li><li>C</li></ul>');
        const mapped = $('li').map(function (i, el) {
            if (this !== el) throw new Error('callback receiver');
            return i === 1 ? null : [$(el).text(), i];
        });
        const copy = mapped.toArray();
        copy.pop();
        return {
            values: mapped.toArray(), length: mapped.length,
            iterated: [...mapped], first: mapped.first().toArray(),
            chained: mapped.map((i, value) => String(value)).toArray(),
            empty: $('missing').map(() => 1).toArray(),
            nodes: $('li').map((i, el) => el).text()
        };
    })()"#,
        )
        .await
        .unwrap();
    assert_eq!(
        result,
        json!({
            "values": ["A", 0, "C", 2], "length": 4,
            "iterated": ["A", 0, "C", 2], "first": ["A"],
            "chained": ["A", "0", "C", "2"], "empty": [], "nodes": "ABC"
        })
    );
}
