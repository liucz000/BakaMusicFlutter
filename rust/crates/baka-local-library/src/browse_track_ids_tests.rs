use super::*;
use std::collections::BTreeSet;

fn source_fixture(library: &mut Library, kind: &str, locators: &[&str]) -> (String, Vec<Asset>) {
    let source = library.register_source("Music", kind, kind).unwrap();
    library
        .set_source_availability(&source.id, 0, "available")
        .unwrap();
    let generation = library.start_scan(&source.id).unwrap();
    library
        .commit_batch(
            &source.id,
            generation,
            0,
            locators
                .iter()
                .enumerate()
                .map(|(index, locator)| Observation {
                    locator: (*locator).into(),
                    size: 100 + index as u64,
                    modified_ms: Some(1000),
                })
                .collect(),
            true,
        )
        .unwrap();
    let mut assets = Vec::new();
    for (index, locator) in locators.iter().enumerate() {
        let asset = library.asset_by_locator(&source.id, locator).unwrap();
        library
            .db
            .execute(
                "INSERT INTO asset_directories(asset_id,source_id,directory_id,relative_directory) VALUES(?1,?2,?3,?3)",
                params![asset.id, source.id, if index < 2 {"Music"} else {"Other"}],
            )
            .unwrap();
        library
            .store_metadata(
                &asset,
                generation,
                &json!({"status":"parsed", "title":(["Café 张三 %_\\🙂", "Needle_", "Other"][index % 3]),
                    "artists":if index == 2 {vec!["Other", "Main"]} else {vec!["Main"]},
                    "album":if index == 2 {"Other Album"} else {"Shared Album"},
                    "fileName":format!("{index}.flac"), "durationMs":1000}),
            )
            .unwrap();
        assets.push(library.asset(&asset.id).unwrap());
    }
    (source.id, assets)
}

fn identity_set(value: &Value) -> BTreeSet<String> {
    let values = value.as_array().unwrap();
    let identities: BTreeSet<_> = values
        .iter()
        .map(|id| id.as_str().unwrap().to_owned())
        .collect();
    assert_eq!(identities.len(), values.len(), "duplicate identities");
    identities
}

fn compare(library: &Library, scope: &Value) -> Result<Value> {
    let mut preflight = scope.clone();
    preflight["sort"] = json!("sizeDesc");
    let expected = library.browse_index(&preflight).map(|index| {
        Value::Array(
            index["entries"]
                .as_array()
                .unwrap()
                .iter()
                .map(|row| row["trackId"].clone())
                .collect(),
        )
    });
    let actual = library.browse_track_ids(scope);
    assert_eq!(
        actual
            .as_ref()
            .map(identity_set)
            .map_err(ToString::to_string),
        expected
            .as_ref()
            .map(identity_set)
            .map_err(ToString::to_string),
        "scope={scope}"
    );
    actual
}

fn expect(library: &Library, scope: &Value, assets: &[&Asset]) {
    let actual = compare(library, scope).unwrap();
    let expected: BTreeSet<_> = assets.iter().map(|asset| asset.track_id.clone()).collect();
    assert_eq!(identity_set(&actual), expected, "scope={scope}");
}

#[test]
fn compact_membership_preserves_visibility_filters_and_literal_unicode_search() {
    let mut library = Library::open(":memory:").unwrap();
    expect(&library, &json!({}), &[]);
    let (source, assets) = source_fixture(
        &mut library,
        "directory",
        &[
            "Music/%_\\曲.flac",
            "Music/Needle_.flac",
            "Other/plain.flac",
        ],
    );
    let (other, peers) = source_fixture(
        &mut library,
        "mediaStore",
        &["content://media/1", "content://media/2"],
    );
    for asset in [&assets[0], &peers[0]] {
        assert!(
            library
                .record_original(asset, "same-original", 100, 1000)
                .unwrap()
        );
    }
    library
        .set_favorite(&peers[0].track_id, &peers[0].id, true)
        .unwrap();
    library
        .set_favorite(&assets[2].track_id, &assets[2].id, true)
        .unwrap();
    let album: String = library
        .db
        .query_row(
            "SELECT candidate_key FROM album_memberships WHERE asset_id=?1",
            [&assets[0].id],
            |row| row.get(0),
        )
        .unwrap();
    let all = [&assets[0], &assets[1], &assets[2], &peers[1]];
    expect(&library, &json!({}), &all);
    expect(
        &library,
        &json!({"source":source}),
        &[&assets[0], &assets[1], &assets[2]],
    );
    expect(&library, &json!({"source":other}), &[&peers[0], &peers[1]]);
    expect(
        &library,
        &json!({"favorites":true}),
        &[&assets[0], &assets[2]],
    );
    expect(
        &library,
        &json!({"source":other,"favorites":true}),
        &[&peers[0]],
    );
    // Artist membership includes secondary artists, not only the displayed first artist.
    expect(&library, &json!({"artist":"Main"}), &all);
    expect(&library, &json!({"artist":"Other"}), &[&assets[2]]);
    expect(&library, &json!({"album":album}), &[&assets[0], &assets[1]]);
    expect(
        &library,
        &json!({"folder":"Music"}),
        &[&assets[0], &assets[1], &peers[1]],
    );
    expect(
        &library,
        &json!({"source":source,"favorites":true,"artist":"Main","album":album,"folder":"Music","query":"曲"}),
        &[&assets[0]],
    );
    for query in ["%", "\\", "%_\\", "曲", "CAFÉ", "张三", "張三", "🙂"] {
        expect(&library, &json!({"query":query}), &[&assets[0]]);
    }
    expect(
        &library,
        &json!({"query":"_"}),
        &[&assets[0], &assets[1], &peers[1]],
    );
    expect(&library, &json!({"query":"plain"}), &[&assets[2]]);
    expect(&library, &json!({"query":"cafe"}), &[]);
    expect(&library, &json!({"query":"' OR 1=1 --"}), &[]);
    for scope in [
        json!({"source":"unknown"}),
        json!({"source":""}),
        json!({"artist":"unknown"}),
        json!({"album":"unknown"}),
        json!({"folder":"unknown"}),
    ] {
        expect(&library, &scope, &[]);
    }
    // Browse membership includes unavailable entries; playback handles availability.
    library
        .db
        .execute("UPDATE assets SET available=0 WHERE id=?1", [&assets[1].id])
        .unwrap();
    let generation = library.source(&source).unwrap().generation.parse().unwrap();
    library
        .set_source_availability(&source, generation, "offline")
        .unwrap();
    expect(
        &library,
        &json!({"source":source}),
        &[&assets[0], &assets[1], &assets[2]],
    );
    expect(
        &library,
        &json!({}),
        &[&peers[0], &assets[1], &assets[2], &peers[1]],
    );
    expect(
        &library,
        &json!({"favorites":true}),
        &[&peers[0], &assets[2]],
    );
}

#[test]
fn compact_preflight_keeps_permissive_fields_and_ignores_display_sort_and_counts() {
    let mut library = Library::open(":memory:").unwrap();
    let (source, assets) =
        source_fixture(&mut library, "directory", &["Music/a.flac", "Music/b.flac"]);
    for value in [Value::Null, json!(false), json!(42), json!([]), json!({})] {
        for field in ["source", "artist", "album", "folder", "query", "favorites"] {
            let mut scope = json!({});
            scope[field] = value.clone();
            expect(&library, &scope, &[&assets[0], &assets[1]]);
        }
    }
    expect(
        &library,
        &json!({"favorites":"true", "query":" \t "}),
        &[&assets[0], &assets[1]],
    );
    for sort in [
        "title",
        "titleDesc",
        "artist",
        "album",
        "fileName",
        "duration",
        "durationDesc",
        "modifiedDesc",
        "sizeDesc",
        "playCountDesc",
    ] {
        expect(
            &library,
            &json!({"source":source,"sort":sort}),
            &[&assets[0], &assets[1]],
        );
    }
    for sort in [Value::Null, json!(false), json!(42), json!("unknown")] {
        let scope = json!({"sort":sort,"playCounts":{"bad":-1}});
        expect(&library, &scope, &[&assets[0], &assets[1]]);
        assert!(library.browse_index(&scope).is_err());
    }
    for counts in [
        Value::Null,
        json!([]),
        json!({"bad":-1}),
        json!({"bad":"1"}),
    ] {
        let scope = json!({"sort":"playCountDesc","playCounts":counts});
        expect(&library, &scope, &[&assets[0], &assets[1]]);
        assert!(library.browse_index(&scope).is_err());
    }
    // A NUL remains an admitted search pattern under the existing policy.
    compare(&library, &json!({"query":"\0"})).unwrap();
    assert!(matches!(
        compare(&library, &json!({"query":"x".repeat(257)})),
        Err(Error::InvalidInput)
    ));
    assert!(matches!(
        compare(&library, &json!({"query":"🙂".repeat(257)})),
        Err(Error::InvalidInput)
    ));
    expect(&library, &json!({"query":"🙂".repeat(256)}), &[]);
    let retained = library.browse_track_ids(&json!({})).unwrap();
    let before = serde_json::to_vec(&retained).unwrap();
    library.remove_source(&source).unwrap();
    expect(&library, &json!({}), &[]);
    drop(library);
    assert_eq!(serde_json::to_vec(&retained).unwrap(), before);
}

fn bulk_fixture(count: usize) -> (Library, String) {
    let mut library = Library::open(":memory:").unwrap();
    let source = library.create_source().unwrap();
    library
        .db
        .execute(
            "WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM n WHERE i+1<?1)
         INSERT INTO assets(id,source_id,locator,size,modified_ms,available,seen_generation)
         SELECT printf('asset-%05d',i),?2,printf('%d.flac',i),?3,1000,1,1 FROM n",
            params![count as i64, source, i64::MAX],
        )
        .unwrap();
    library
        .db
        .execute(
            "INSERT INTO tracks(id,asset_id) SELECT 'track-'||id,id FROM assets",
            [],
        )
        .unwrap();
    (library, source)
}

#[test]
fn compact_preflight_preserves_exact_entry_limit() {
    let (library, source) = bulk_fixture(50_000);
    let scope = json!({"source":source});
    assert_eq!(
        compare(&library, &scope).unwrap().as_array().unwrap().len(),
        50_000
    );
    library.db.execute(
        "INSERT INTO assets(id,source_id,locator,size,available,seen_generation) VALUES('extra',?1,'extra.flac',1,1,1)",
        [&source],
    ).unwrap();
    library
        .db
        .execute(
            "INSERT INTO tracks(id,asset_id) VALUES('track-extra','extra')",
            [],
        )
        .unwrap();
    assert!(matches!(
        compare(&library, &scope),
        Err(Error::InvalidInput)
    ));
    assert_eq!(
        compare(&library, &json!({"source":"unknown"})).unwrap(),
        json!([])
    );
    assert_eq!(
        compare(&library, &json!({"source":source,"query":"extra"})).unwrap(),
        json!(["track-extra"])
    );
}

#[test]
fn compact_preflight_counts_rows_and_numeric_keys_at_exact_byte_limit() {
    const LIMIT: usize = 8 * 1024 * 1024;
    const COUNT: usize = 2048;
    let (library, source) = bulk_fixture(COUNT);
    library.db.execute(
        "INSERT INTO track_metadata(asset_id,payload) SELECT id,json_object('title',?1) FROM assets",
        ["x".repeat(3900)],
    ).unwrap();
    let scope = json!({"source":source,"sort":"sizeDesc"});
    let initial = library.browse_index(&scope).unwrap();
    let key_bytes = encoded_size(&vec![i64::MAX; COUNT]).unwrap();
    let remaining = LIMIT - encoded_size(&initial["entries"]).unwrap() - key_bytes;
    let title_len = 3900 + remaining / COUNT;
    assert!(title_len < 4096);
    library
        .db
        .execute(
            "UPDATE track_metadata SET payload=json_object('title',?1)",
            ["x".repeat(title_len)],
        )
        .unwrap();
    library.db.execute(
        "UPDATE track_metadata SET payload=json_object('title',?1) WHERE asset_id<printf('asset-%05d',?2)",
        params!["x".repeat(title_len + 1), (remaining % COUNT) as i64],
    ).unwrap();
    let index = library.browse_index(&scope).unwrap();
    assert_eq!(encoded_size(&index["entries"]).unwrap() + key_bytes, LIMIT);
    assert_eq!(
        compare(&library, &scope).unwrap().as_array().unwrap().len(),
        COUNT
    );
    // The full rows alone still fit after one extra byte; numeric keys decide admission.
    library.db.execute(
        "UPDATE track_metadata SET payload=json_set(payload,'$.title',json_extract(payload,'$.title')||'x') WHERE asset_id='asset-00000'", [],
    ).unwrap();
    assert!(encoded_size(&index["entries"]).unwrap() + 1 < LIMIT);
    assert!(matches!(
        compare(&library, &scope),
        Err(Error::InvalidInput)
    ));
}
