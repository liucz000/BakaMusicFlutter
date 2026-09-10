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

#[tokio::test]
async fn wy_top_lists_parse_grouped_html() {
    let host = PluginHost::new("wy-charts").await.unwrap();
    host.load_script_from(
        include_str!("../../../../reference/harvested/lx-plugins/wy.js"),
        "https://example.test/wy.js",
    )
    .await
    .unwrap();
    host.eval(
        r#"require('axios').default.get = async () => ({data: `
        <div class="n-minelst">
          <h2>Featured &amp; rising</h2><ul>
            <li data-res-id="19723756"><img src="https://example.test/rising.jpg?param=40y40">
              <p class="name">Rising</p><p class="s-fc4">Daily</p></li>
          </ul>
          <h2>Global</h2><ul>
            <li data-res-id="3778678"><img src="https://example.test/hot.jpg?param=40y40">
              <p class="name">Hot</p><p class="s-fc4">Weekly</p></li>
          </ul>
        </div>`});"#,
    )
    .await
    .unwrap();
    let result = host.call_entry("getTopLists", &[]).await.unwrap();
    assert_eq!(
        result,
        json!([
            {"title": "Featured & rising", "data": [{"id": "19723756", "title": "Rising",
                "description": "Daily", "coverImg": "https://example.test/rising.jpg?param=800y800"}]},
            {"title": "Global", "data": [{"id": "3778678", "title": "Hot",
                "description": "Weekly", "coverImg": "https://example.test/hot.jpg?param=800y800"}]}
        ])
    );
}
