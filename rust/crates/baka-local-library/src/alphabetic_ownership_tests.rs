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

// Frozen pre-counting browse paths, retaining the previous row-move optimization.
fn baseline_index(library: &Library, scope: &Value) -> Result<Value> {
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
    let mut rows = stmt.query_map(params![field("source"), scope["favorites"].as_bool().unwrap_or(false),field("artist"),field("album"),field("folder"),pattern], |r| {
            Ok(json!({"assetId":r.get::<_,String>(0)?,"trackId":r.get::<_,String>(1)?,"sourceId":r.get::<_,String>(2)?,"title":r.get::<_,String>(3)?}))
        })?.collect::<std::result::Result<Vec<_>,_>>()?;
    if rows.len() > 50000 || serde_json::to_vec(&rows)?.len() > 8 * 1024 * 1024 {
        return Err(Error::InvalidInput);
    }
    // Sort borrowed titles; the returned permutation owns no row borrows.
    let mut sorted = order_text(rows.iter().map(|v| v["title"].as_str().unwrap()));
    let entries = sorted["indices"]
        .as_array()
        .unwrap()
        .iter()
        .map(|i| rows[i.as_u64().unwrap() as usize].take())
        .collect();
    // Each native sort index occurs once, so move rows rather than cloning
    // them into a temporary Vec and serializing that Vec into Values again.
    Ok(Value::Object(serde_json::Map::from_iter([
        ("entries".into(), Value::Array(entries)),
        ("sections".into(), sorted["sections"].take()),
    ])))
}

fn baseline_playback(library: &Library, scope: &Value) -> Result<Value> {
    let transaction = library.db.unchecked_transaction()?;
    if let Some(source) = scope["source"].as_str() {
        library.source(source)?;
    }
    let index = baseline_index(library, scope)?;
    let entries = index["entries"].as_array().ok_or(Error::InvalidInput)?;
    if entries.len() > 10000 {
        return Err(Error::BrowseTooLarge);
    }
    let mut tracks = Vec::new();
    let mut skipped = 0;
    let mut bytes = 0;
    let mut availability = std::collections::HashMap::new();
    for chunk in entries.chunks(64) {
        let ids: Vec<_> = chunk
            .iter()
            .map(|entry| entry["assetId"].as_str().unwrap().to_owned())
            .collect();
        for entry in library.metadata_by_ids(&ids)? {
            let available = match availability.get(&entry.asset.source_id) {
                Some(available) => *available,
                None => {
                    let available =
                        library.source(&entry.asset.source_id)?.availability == "available";
                    availability.insert(entry.asset.source_id.clone(), available);
                    available
                }
            };
            if !available || !entry.asset.available {
                skipped += 1;
                continue;
            }
            bytes += serde_json::to_vec(&entry)?.len();
            if bytes > 8 * 1024 * 1024 {
                return Err(Error::BrowseTooLarge);
            }
            tracks.push(entry);
        }
    }
    transaction.commit()?;
    Ok(json!({"tracks": tracks, "skipped": skipped}))
}

#[test]
fn counted_json_size_matches_normal_encoding_and_errors() {
    const LIMIT: usize = 8 * 1024 * 1024;
    for value in [
        Value::Null,
        json!(true),
        json!([0, -1, 1.013, 1e30]),
        json!({"text":"中文🙂\u{0000}\n\t\r\\\"","nested":[{},[],null]}),
        json!("x".repeat(LIMIT - 3)),
        json!("x".repeat(LIMIT - 2)),
        json!("x".repeat(LIMIT - 1)),
    ] {
        let actual = encoded_size(&value).unwrap();
        let expected = serde_json::to_vec(&value).unwrap().len();
        assert_eq!(actual, expected);
        assert_eq!(actual > LIMIT, expected > LIMIT);
    }
    let invalid_key = std::collections::BTreeMap::from([(vec![1u8, 2], 3)]);
    assert_eq!(
        encoded_size(&invalid_key).unwrap_err().to_string(),
        serde_json::to_vec(&invalid_key).unwrap_err().to_string()
    );
    struct Failed;
    impl serde::Serialize for Failed {
        fn serialize<S: serde::Serializer>(
            &self,
            _serializer: S,
        ) -> std::result::Result<S::Ok, S::Error> {
            Err(serde::ser::Error::custom("fixture serializer failure"))
        }
    }
    assert_eq!(
        encoded_size(&Failed).unwrap_err().to_string(),
        serde_json::to_vec(&Failed).unwrap_err().to_string()
    );
}

#[test]
fn counting_budget_avoids_the_discarded_json_byte_buffer() {
    let value = json!({"text":"x".repeat(1024*1024),"words":["空","\n","\0","🙂"]});
    drop(serde_json::to_vec(&value).unwrap());
    let expected = encoded_size(&value).unwrap();
    let (bytes, original_allocated) = allocations::measured(|| serde_json::to_vec(&value).unwrap());
    let (actual, counted_allocated) = allocations::measured(|| encoded_size(&value).unwrap());
    assert_eq!(actual, bytes.len());
    assert_eq!(actual, expected);
    assert!(original_allocated >= actual);
    assert_eq!(counted_allocated, 0);
    eprintln!(
        "1MiB JSON budget: Rust requested bytes original={original_allocated}, counted={counted_allocated}"
    );
}

#[test]
fn counted_browse_snapshot_preserves_results_order_skips_and_allocations() {
    let (mut library, source) = fixture(1000);
    for scope in [
        json!({}),
        json!({"source":source}),
        json!({"favorites":true}),
        json!({"query":"张三"}),
        json!({"artist":"Artist 2"}),
        json!({"source":"missing"}),
    ] {
        let expected = baseline_playback(&library, &scope).map_err(|e| e.to_string());
        let actual = library
            .browse_scope_playback(&scope)
            .map_err(|e| e.to_string());
        assert_eq!(actual, expected);
    }
    let scope = json!({"source":source});
    drop(baseline_playback(&library, &scope).unwrap());
    drop(library.browse_scope_playback(&scope).unwrap());
    let (expected, original_bytes) =
        allocations::measured(|| baseline_playback(&library, &scope).unwrap());
    let (actual, counted_bytes) =
        allocations::measured(|| library.browse_scope_playback(&scope).unwrap());
    assert_eq!(actual, expected);
    assert_eq!(
        serde_json::to_vec(&actual).unwrap(),
        serde_json::to_vec(&expected).unwrap()
    );
    assert_eq!(actual["tracks"].as_array().unwrap().len(), 1000);
    assert!(
        original_bytes > counted_bytes + 512 * 1024,
        "original={original_bytes}, counted={counted_bytes}"
    );
    eprintln!(
        "1000-track snapshot: Rust requested bytes original={original_bytes}, counted={counted_bytes}, saved={}",
        original_bytes - counted_bytes
    );
    let generation = library.source(&source).unwrap().generation.parse().unwrap();
    library
        .set_source_availability(&source, generation, "offline")
        .unwrap();
    assert_eq!(
        library.browse_scope_playback(&scope).unwrap(),
        baseline_playback(&library, &scope).unwrap()
    );
}

// Exercise the real collection paths against their independent paged projections.
#[test]
fn collection_snapshot_budgets_preserve_membership_order_and_skips() {
    let (mut library, source) = fixture(300);
    let playlist = library.create_playlist("Budget fixture").unwrap();
    let mut entries = Vec::new();
    let mut after = None;
    loop {
        let page = library
            .metadata_page(&source, after.as_deref(), 256)
            .unwrap();
        if page.is_empty() {
            break;
        }
        after = page.last().map(|e| e.asset.id.clone());
        entries.extend(page);
    }
    // Deliberately reverse manual order; category pages retain asset-ID order.
    for entry in entries.iter().rev() {
        library
            .set_playlist_track(&playlist.id, &entry.asset.track_id, &entry.asset.id, true)
            .unwrap();
    }
    library.db.execute(
        "INSERT INTO asset_directories(asset_id,source_id,directory_id,relative_directory) SELECT id,source_id,'fixture-folder','folder' FROM assets",
        [],
    ).unwrap();
    library
        .db
        .execute(
            "UPDATE assets SET available=0 WHERE id=?1",
            [&entries[0].asset.id],
        )
        .unwrap();
    let album = library
        .album_groups_page(&source, None, 1)
        .unwrap()
        .remove(0)
        .key;
    let paths = |library: &Library| {
        [
            library.album_playback(&source, &album),
            library.artist_playback(&source, "Artist 0"),
            library.favorites_playback(None),
            library.folder_playback(&source, "fixture-folder"),
            library.playlist_playback(&playlist.id),
        ]
    };
    let indices: Vec<Vec<usize>> = vec![
        (0..300).collect(),
        (0..300).step_by(3).collect(),
        (0..300).step_by(3).collect(),
        (0..300).collect(),
        (0..300).rev().collect(),
    ];
    // No disc/track tags in this fixture, so album ties resolve by asset ID.
    for (actual, indices) in paths(&library).into_iter().zip(&indices) {
        let tracks: Vec<_> = indices
            .iter()
            .filter(|&&i| i != 0)
            .map(|&i| serde_json::to_value(&entries[i]).unwrap())
            .collect();
        let expected = json!({"tracks":tracks,"skipped":1});
        assert_eq!(
            serde_json::to_vec(&actual.unwrap()).unwrap(),
            serde_json::to_vec(&expected).unwrap()
        );
    }
    assert!(matches!(
        library.album_playback("missing", &album),
        Err(Error::SourceMissing)
    ));
    assert!(matches!(
        library.artist_playback("missing", "Artist 0"),
        Err(Error::SourceMissing)
    ));
    assert!(matches!(
        library.folder_playback("missing", "fixture-folder"),
        Err(Error::SourceMissing)
    ));
    assert!(matches!(
        library.playlist_playback("missing"),
        Err(Error::PlaylistMissing)
    ));
    // The budget counts metadata fields beyond the displayed title as before.
    library
        .db
        .execute(
            "UPDATE track_metadata SET payload=json_set(payload,'$.budgetPadding',?1)",
            ["x".repeat(100_000)],
        )
        .unwrap();
    let expected_errors = [
        Error::AlbumTooLarge,
        Error::ArtistTooLarge,
        Error::FavoritesTooLarge,
        Error::FolderTooLarge,
        Error::PlaylistTooLarge,
    ];
    for (actual, expected) in paths(&library).into_iter().zip(expected_errors) {
        assert_eq!(actual.unwrap_err().to_string(), expected.to_string());
    }
    library
        .db
        .execute(
            "UPDATE track_metadata SET payload=json_remove(payload,'$.budgetPadding')",
            [],
        )
        .unwrap();
    assert!(paths(&library).into_iter().all(|result| result.is_ok()));
    let generation = library.source(&source).unwrap().generation.parse().unwrap();
    library
        .set_source_availability(&source, generation, "offline")
        .unwrap();
    for (actual, indices) in paths(&library).into_iter().zip(indices) {
        assert_eq!(
            actual.unwrap(),
            json!({"tracks":[],"skipped":indices.len()})
        );
    }
}

#[test]
fn collection_entry_budget_counting_reduces_requested_allocations() {
    let (library, source) = fixture(300);
    let entries = library.metadata_page(&source, None, 256).unwrap();
    let original = || {
        entries
            .iter()
            .map(|entry| serde_json::to_vec(entry).unwrap().len())
            .sum::<usize>()
    };
    let counted = || {
        entries
            .iter()
            .map(|entry| encoded_size(entry).unwrap())
            .sum::<usize>()
    };
    // Warm serializers and the thread-local allocation counter in this process.
    assert_eq!(original(), counted());
    let (expected, original_bytes) = allocations::measured(original);
    let (actual, counted_bytes) = allocations::measured(counted);
    assert_eq!(actual, expected);
    assert!(original_bytes > counted_bytes + expected);
    assert_eq!(counted_bytes, 0);
    eprintln!(
        "256 real collection entries, budget only: requested bytes original={original_bytes}, counted={counted_bytes}, encoded={actual}"
    );
}

#[test]
#[ignore = "manual CPU measurement; no timing assertion"]
fn collection_budget_cpu_measurement() {
    use std::{hint::black_box, time::Instant};
    let (library, source) = fixture(300);
    let entries = library.metadata_page(&source, None, 256).unwrap();
    let run = |counted: bool| {
        for entry in black_box(&entries) {
            black_box(if counted {
                encoded_size(entry).unwrap()
            } else {
                serde_json::to_vec(entry).unwrap().len()
            });
        }
    };
    run(false);
    run(true);
    let mut samples = [Vec::new(), Vec::new()];
    for round in 0..10 {
        for mode in [round % 2, (round + 1) % 2] {
            let start = Instant::now();
            for _ in 0..20 {
                run(mode == 1);
            }
            samples[mode].push(start.elapsed());
        }
    }
    samples.iter_mut().for_each(|samples| samples.sort());
    eprintln!(
        "256 collection entries x20, median CPU elapsed: original={:?}, counted={:?}",
        samples[0][5], samples[1][5]
    );
}
