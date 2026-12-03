use super::*;

fn fixture(count: usize) -> (Library, String) {
    fixture_at(count, ":memory:")
}

fn fixture_at(count: usize, path: impl AsRef<std::path::Path>) -> (Library, String) {
    let mut library = Library::open(path).unwrap();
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

// Frozen cached per-ID reader, including metadata parsing and the 64-ID bound.
fn original_metadata(library: &Library, ids: &[String]) -> Result<Vec<MetadataEntry>> {
    if ids.len() > 64 {
        return Err(Error::InvalidInput);
    }
    let mut stmt = library.db.prepare_cached(r#"SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision,
            m.payload,t.metadata_stale,EXISTS(SELECT 1 FROM favorite_assets f WHERE f.asset_id=a.id)
            FROM assets a JOIN tracks t ON t.asset_id=a.id LEFT JOIN track_metadata m ON m.asset_id=a.id WHERE a.id=?1"#)?;
    let mut result = Vec::new();
    for id in ids {
        let row = stmt
            .query_row([id], |r| {
                Ok((
                    row_asset(r)?,
                    r.get::<_, Option<String>>(8)?,
                    r.get::<_, bool>(9)?,
                    r.get::<_, bool>(10)?,
                ))
            })
            .optional()?;
        if let Some((asset, payload, stale, favorite)) = row {
            result.push(MetadataEntry {
                asset,
                metadata: payload.map(|p| serde_json::from_str(&p)).transpose()?,
                stale,
                favorite,
            });
        }
    }
    Ok(result)
}
fn ids(library: &Library) -> Vec<String> {
    library
        .db
        .prepare("SELECT id FROM assets ORDER BY id")
        .unwrap()
        .query_map([], |row| row.get(0))
        .unwrap()
        .collect::<std::result::Result<_, _>>()
        .unwrap()
}

fn compare(library: &Library, ids: &[String]) {
    let expected = original_metadata(library, ids)
        .map(|v| serde_json::to_vec(&v).unwrap())
        .map_err(|e| e.to_string());
    let actual = library
        .metadata_by_ids(ids)
        .map(|v| serde_json::to_vec(&v).unwrap())
        .map_err(|e| e.to_string());
    assert_eq!(actual, expected, "ids={ids:?}");
}

#[test]
fn cached_metadata_preserves_order_duplicates_missing_and_flags() {
    let (mut library, source) = fixture(130);
    let ids = ids(&library);
    library
        .db
        .execute("DELETE FROM track_metadata WHERE asset_id=?1", [&ids[3]])
        .unwrap();
    library
        .db
        .execute(
            "UPDATE tracks SET metadata_stale=1 WHERE asset_id=?1",
            [&ids[5]],
        )
        .unwrap();
    library
        .db
        .execute("UPDATE assets SET available=0 WHERE id=?1", [&ids[7]])
        .unwrap();
    for count in [0, 1, 2, 16, 50, 63, 64, 65] {
        let input: Vec<_> = (0..count)
            .map(|index| ids[index % ids.len()].clone())
            .rev()
            .collect();
        compare(&library, &input);
    }
    for special in [
        String::new(),
        "missing".into(),
        "中文🙂".into(),
        format!("{}\0tail", ids[0]),
        format!("{}\0", ids[0]),
        format!("{}' OR 1=1 --", ids[0]),
        format!("{}\n\"\\", ids[0]),
    ] {
        compare(&library, std::slice::from_ref(&special));
        compare(
            &library,
            &[ids[1].clone(), special, ids[0].clone(), ids[1].clone()],
        );
    }
    let mut state = 1481u64;
    for count in [2, 8, 32, 50, 64] {
        for _ in 0..30 {
            let input: Vec<_> = (0..count)
                .map(|_| {
                    state = state.wrapping_mul(6364136223846793005).wrapping_add(1);
                    let index = (state >> 32) as usize % (ids.len() + 10);
                    ids.get(index).cloned().unwrap_or_else(|| "missing".into())
                })
                .collect();
            compare(&library, &input);
        }
    }
    let generation = library.source(&source).unwrap().generation.parse().unwrap();
    library
        .set_source_availability(&source, generation, "offline")
        .unwrap();
    compare(&library, &ids[..64]);
}

#[test]
fn batch_keeps_cross_source_identity_and_missing_tracks_without_filtering_offline() {
    let (mut library, _) = fixture(2);
    let first = ids(&library);
    let source = library.create_source().unwrap();
    let generation = library.start_scan(&source).unwrap();
    library
        .commit_batch(
            &source,
            generation,
            0,
            vec![Observation {
                locator: "folder/0.flac".into(),
                size: 42,
                modified_ms: Some(100),
            }],
            true,
        )
        .unwrap();
    let second = library.page(&source, None, 1).unwrap().remove(0);
    library
        .set_source_availability(&source, generation, "offline")
        .unwrap();
    library
        .db
        .execute("DELETE FROM tracks WHERE asset_id=?1", [&first[1]])
        .unwrap();
    let requested = [
        second.id.clone(),
        first[1].clone(),
        first[0].clone(),
        second.id.clone(),
    ];
    compare(&library, &requested);
    let rows = library.metadata_by_ids(&requested).unwrap();
    assert_eq!(rows.len(), 3);
    assert_eq!(rows[0].asset.source_id, source);
    assert_eq!(rows[1].asset.id, first[0]);
    assert_eq!(rows[2].asset.id, second.id);
    assert!(rows[0].metadata.is_none());
}

#[test]
fn cached_metadata_keeps_selected_parse_errors_and_ignores_unselected_payloads() {
    let (library, _) = fixture(4);
    let ids = ids(&library);
    library
        .db
        .pragma_update(None, "ignore_check_constraints", true)
        .unwrap();
    library
        .db
        .execute(
            "UPDATE track_metadata SET payload='broken' WHERE asset_id=?1",
            [&ids[0]],
        )
        .unwrap();
    library
        .db
        .execute(
            "UPDATE track_metadata SET payload='{' WHERE asset_id=?1",
            [&ids[1]],
        )
        .unwrap();
    for input in [
        vec![],
        vec![ids[2].clone()],
        vec![ids[2].clone(), ids[3].clone()],
        vec![ids[0].clone()],
        vec![ids[2].clone(), ids[0].clone(), ids[1].clone()],
        vec![ids[1].clone(), ids[0].clone()],
    ] {
        compare(&library, &input);
    }
}

#[test]
fn reused_statement_observes_edits_rebinds_after_errors_and_reprepares_schema() {
    let (library, _) = fixture(4);
    let ids = ids(&library);
    compare(&library, &ids[..2]);
    library.db.execute("UPDATE track_metadata SET payload=json_set(payload,'$.title','Updated') WHERE asset_id=?1",[&ids[0]]).unwrap();
    library
        .db
        .execute(
            "UPDATE tracks SET metadata_stale=1 WHERE asset_id=?1",
            [&ids[0]],
        )
        .unwrap();
    library
        .db
        .execute(
            "CREATE INDEX metadata_cache_probe ON tracks(metadata_stale)",
            [],
        )
        .unwrap();
    compare(&library, &[ids[1].clone(), ids[0].clone()]);
    let refreshed = library.metadata_by_ids(&ids[..1]).unwrap();
    assert_eq!(refreshed[0].metadata.as_ref().unwrap()["title"], "Updated");
    assert!(refreshed[0].stale);
    library
        .db
        .pragma_update(None, "ignore_check_constraints", true)
        .unwrap();
    let good: String = library
        .db
        .query_row(
            "SELECT payload FROM track_metadata WHERE asset_id=?1",
            [&ids[0]],
            |row| row.get(0),
        )
        .unwrap();
    library
        .db
        .execute(
            "UPDATE track_metadata SET payload='broken' WHERE asset_id=?1",
            [&ids[0]],
        )
        .unwrap();
    compare(&library, &ids[..2]);
    library
        .db
        .execute(
            "UPDATE track_metadata SET payload=?1 WHERE asset_id=?2",
            params![good, ids[0]],
        )
        .unwrap();
    compare(&library, &[]);
    compare(&library, &ids[1..3]);
    compare(&library, &ids[..2]);
    library.db.set_prepared_statement_cache_capacity(0);
    compare(&library, &ids[..2]);
}

#[test]
#[ignore = "warm host reader comparison; not device or cold disk latency"]
fn metadata_statement_cpu_comparison() {
    use std::{hint::black_box, time::Instant};
    let directory = tempfile::tempdir().unwrap();
    let (memory, _) = fixture(130);
    let (file, _) = fixture_at(130, directory.path().join("metadata.db"));
    measure_metadata_reads("memory", &memory);
    measure_metadata_reads("file", &file);

    fn measure_metadata_reads(storage: &str, library: &Library) {
        let ids = ids(library);
        for count in [1, 16, 50, 64] {
            let input = &ids[..count];
            let run = |candidate: bool| {
                let start = Instant::now();
                for _ in 0..300 {
                    let result = if candidate {
                        library.metadata_by_ids(black_box(input))
                    } else {
                        original_metadata(library, black_box(input))
                    };
                    black_box(result.unwrap());
                }
                start.elapsed()
            };
            run(false);
            run(true);
            let mut samples = [Vec::new(), Vec::new()];
            for round in 0..7 {
                for offset in 0..2 {
                    let candidate = (round + offset) % 2 == 1;
                    samples[usize::from(candidate)].push(run(candidate));
                }
            }
            for sample in &mut samples {
                sample.sort();
            }
            eprintln!(
                "metadata {storage} IDs={count}, 300 calls: median cached-per-ID={:?}, batched={:?}",
                samples[0][3], samples[1][3]
            );
        }
    }
}
