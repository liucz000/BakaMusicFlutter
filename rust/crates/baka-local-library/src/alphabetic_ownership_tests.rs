use super::*;
#[path = "../../baka-ffi/tests/support/requested_allocations.rs"]
mod allocations;

// Frozen SQL/validation and clone-based output assembly for comparison.
fn original_browse_index(library: &Library, scope: &Value) -> Result<Value> {
    let field = |key: &str| scope[key].as_str();
    let pattern = field("query")
        .filter(|s| !s.trim().is_empty())
        .map(metadata::search_pattern)
        .transpose()?;
    let mut stmt = library.db.prepare(r#"SELECT a.id,t.id,a.source_id,
            COALESCE(NULLIF(json_extract(m.payload,'$.title'),''),NULLIF(json_extract(m.payload,'$.fileName'),''),'未读取标题')
            FROM assets a JOIN tracks t ON t.asset_id=a.id LEFT JOIN track_metadata m ON m.asset_id=a.id
            WHERE (?1 IS NULL OR a.source_id=?1)
            AND (?1 IS NOT NULL OR a.id IN (SELECT id FROM visible_assets))
            AND (?2=0 OR EXISTS(SELECT 1 FROM favorite_assets f WHERE f.asset_id=a.id))
            AND (?3 IS NULL OR EXISTS(SELECT 1 FROM artist_memberships x WHERE x.asset_id=a.id AND x.name=?3))
            AND (?4 IS NULL OR EXISTS(SELECT 1 FROM album_memberships x WHERE x.asset_id=a.id AND x.candidate_key=?4))
            AND (?5 IS NULL OR EXISTS(SELECT 1 FROM asset_directories x WHERE x.asset_id=a.id AND x.directory_id=?5))
            AND (?6 IS NULL OR baka_search_fold(a.locator) LIKE ?6 ESCAPE '\' OR baka_search_fold(COALESCE(m.search_text,'')) LIKE ?6 ESCAPE '\')
            ORDER BY a.id LIMIT 50001"#)?;
    let rows = stmt.query_map(params![field("source"), scope["favorites"].as_bool().unwrap_or(false),field("artist"),field("album"),field("folder"),pattern], |r| {
            Ok(json!({"assetId":r.get::<_,String>(0)?,"trackId":r.get::<_,String>(1)?,"sourceId":r.get::<_,String>(2)?,"title":r.get::<_,String>(3)?}))
        })?.collect::<std::result::Result<Vec<_>,_>>()?;
    if rows.len() > 50000 || serde_json::to_vec(&rows)?.len() > 8 * 1024 * 1024 {
        return Err(Error::InvalidInput);
    }
    let labels: Vec<_> = rows
        .iter()
        .map(|v| v["title"].as_str().unwrap().to_owned())
        .collect();
    let sorted = order(&labels);
    Ok(
        json!({"entries":sorted["indices"].as_array().unwrap().iter().map(|i|rows[i.as_u64().unwrap() as usize].clone()).collect::<Vec<_>>(),"sections":sorted["sections"]}),
    )
}

fn fixture(count: usize) -> (Library, String) {
    let mut library = Library::open(":memory:").unwrap();
    let source = library.create_source().unwrap();
    let generation = library.start_scan(&source).unwrap();
    for (sequence, start) in (0..count).step_by(128).enumerate() {
        let end = (start + 128).min(count);
        let observations = (start..end)
            .map(|i| Observation {
                locator: format!("folder/{i}.flac"),
                size: 42,
                modified_ms: Some(100),
            })
            .collect();
        library
            .commit_batch(
                &source,
                generation,
                sequence as u64,
                observations,
                end == count,
            )
            .unwrap();
    }
    let mut after = None;
    let mut index = 0;
    loop {
        let page = library.page(&source, after.as_deref(), 256).unwrap();
        if page.is_empty() {
            break;
        }
        after = page.last().map(|asset| asset.id.clone());
        for asset in page {
            let title = [
                "Zebra",
                "Alpha",
                "張三",
                "张三",
                "éclair",
                "🙂",
                "123",
                "duplicate",
                "duplicate",
                "",
            ][index % 10];
            let metadata = json!({"status":"parsed","title":(!title.is_empty()).then_some(title),"fileName":format!("file{index}"),
                "artists":[format!("Artist {}",index%3)],"album":"Album", "albumArtists":["Album artist"],
                "durationMs":1000,"sampleRate":8000,"channels":1,"bitDepth":16});
            library
                .store_metadata(&asset, generation, &metadata)
                .unwrap();
            if index % 3 == 0 {
                library
                    .set_favorite(&asset.track_id, &asset.id, true)
                    .unwrap();
            }
            index += 1;
        }
    }
    (library, source)
}

fn compare(library: &Library, scope: &Value) {
    let original = original_browse_index(library, scope).map_err(|e| e.to_string());
    let actual = library.browse_index(scope).map_err(|e| e.to_string());
    assert_eq!(actual, original, "scope={scope}");
    if let Ok(actual) = actual {
        assert_eq!(
            serde_json::to_vec(&actual).unwrap(),
            serde_json::to_vec(&original.unwrap()).unwrap()
        );
        let entries = actual["entries"].as_array().unwrap();
        assert!(entries.iter().all(|entry| !entry.is_null()));
        let ids: std::collections::HashSet<_> = entries
            .iter()
            .map(|entry| entry["assetId"].as_str().unwrap())
            .collect();
        assert_eq!(ids.len(), entries.len());
    }
}

#[test]
fn moved_browse_rows_preserve_scopes_sort_sections_and_owned_results() {
    let empty = Library::open(":memory:").unwrap();
    compare(&empty, &json!({}));
    let (mut library, source) = fixture(130);
    let album: String = library
        .db
        .query_row(
            "SELECT candidate_key FROM album_memberships LIMIT 1",
            [],
            |row| row.get(0),
        )
        .unwrap();
    let scopes = [
        json!({}),
        json!({"source":source}),
        json!({"source":"missing"}),
        json!({"favorites":true}),
        json!({"source":source,"favorites":true}),
        json!({"artist":"Artist 1"}),
        json!({"album":album}),
        json!({"folder":"missing"}),
        json!({"query":"张三"}),
        json!({"query":"張三"}),
        json!({"query":"duplicate"}),
        json!({"query":"_"}),
        json!({"query":"%"}),
        json!({"query":"\0"}),
        json!({"query":"x".repeat(20000)}),
        json!({"source":3,"favorites":"true"}),
    ];
    for scope in &scopes {
        compare(&library, scope);
    }
    let result = library.browse_index(&json!({})).unwrap();
    let encoded = serde_json::to_vec(&result).unwrap();
    let generation = library.source(&source).unwrap().generation.parse().unwrap();
    library
        .set_source_availability(&source, generation, "offline")
        .unwrap();
    for scope in &scopes {
        compare(&library, scope);
    }
    drop(library);
    assert_eq!(serde_json::to_vec(&result).unwrap(), encoded);
}

#[test]
fn complete_browse_index_moves_rows_without_duplicate_string_trees() {
    let (library, source) = fixture(1000);
    let scope = json!({"source":source});
    drop(original_browse_index(&library, &scope).unwrap());
    drop(library.browse_index(&scope).unwrap());
    let (expected, original_bytes) =
        allocations::measured(|| original_browse_index(&library, &scope).unwrap());
    let (actual, moved_bytes) = allocations::measured(|| library.browse_index(&scope).unwrap());
    assert_eq!(actual, expected);
    assert_eq!(actual["entries"].as_array().unwrap().len(), 1000);
    assert!(
        original_bytes > moved_bytes + 1000 * 128,
        "original={original_bytes}, moved={moved_bytes}"
    );
    eprintln!(
        "1000-row browse index: Rust requested bytes original={original_bytes}, moved={moved_bytes}, saved={}",
        original_bytes - moved_bytes
    );
}
