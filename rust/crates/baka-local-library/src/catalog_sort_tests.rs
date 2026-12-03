use super::*;
use crate::{Library, Observation};

#[test]
fn category_pinyin_descending_counts_and_invalid_input() {
    let items = json!([
        {"title":"张三","artist":"Z","trackCount":2},
        {"title":"Alpha","artist":"B","trackCount":1},
        {"title":"alpha","artist":"A","trackCount":2},
        {"title":"北京","trackCount":0}
    ]);
    assert_eq!(
        catalog_order(&items, &json!("title")).unwrap()["indices"],
        json!([1, 2, 3, 0])
    );
    assert_eq!(
        catalog_order(&items, &json!("titleDesc")).unwrap()["indices"],
        json!([0, 3, 1, 2])
    );
    assert_eq!(
        catalog_order(&items, &json!("countDesc")).unwrap()["indices"],
        json!([0, 2, 1, 3])
    );
    assert_eq!(
        catalog_order(&items, &json!("countAsc")).unwrap()["indices"],
        json!([3, 1, 0, 2])
    );
    assert_eq!(
        catalog_order(&items, &json!("artist")).unwrap()["indices"],
        json!([2, 1, 0, 3])
    );
    for sort in [json!("bad"), Value::Null, json!(3)] {
        assert!(catalog_order(&items, &sort).is_err());
    }
    assert!(catalog_order(&json!([{"title":"A","trackCount":-1}]), &json!("title")).is_err());
}

#[test]
fn browse_sort_validates_explicit_values() {
    assert_eq!(browse_sort(&json!({})).unwrap(), "title");
    for value in [Value::Null, json!(""), json!("countAsc"), json!(false)] {
        assert!(browse_sort(&json!({"sort":value})).is_err());
    }
}

#[test]
fn numeric_missing_values_are_last_and_ties_are_stable() {
    let rows = vec![json!({}); 4];
    let keys: Vec<_> = [Some(20), None, Some(10), Some(20)]
        .into_iter()
        .map(BrowseKey::Number)
        .collect();
    assert_eq!(
        browse_order(&rows, &keys, "duration")["indices"],
        json!([2, 0, 3, 1])
    );
    for sort in ["durationDesc", "modifiedDesc", "sizeDesc"] {
        let result = browse_order(&rows, &keys, sort);
        assert_eq!(result["indices"], json!([0, 3, 2, 1]));
        assert_eq!(result["sections"], json!({}));
    }
}

#[test]
fn whole_index_and_playback_share_all_sort_modes() {
    let mut library = Library::open(":memory:").unwrap();
    let source = library.create_source().unwrap();
    let generation = library.start_scan(&source).unwrap();
    library
        .commit_batch(
            &source,
            generation,
            0,
            (0..4)
                .map(|i| Observation {
                    locator: format!("{i}.flac"),
                    size: 10 + i,
                    modified_ms: Some(100 - i as i64),
                })
                .collect(),
            true,
        )
        .unwrap();
    let assets = library.page(&source, None, 10).unwrap();
    for (i, asset) in assets.iter().enumerate() {
        library.store_metadata(asset, generation, &json!({"status":"parsed", "title":(["Zebra","Alpha","北京","alpha"][i]),
            "artists":[(["B","Z","A","B"][i])], "album":(["Y","A","Z","A"][i]), "fileName":format!("{}.flac",3-i),
            "durationMs":if i==1 {None} else {Some((4-i)*1000)}, "sampleRate":8000,"channels":1,"bitDepth":16})).unwrap();
    }
    let mut sequences = Vec::new();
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
    ] {
        let scope = json!({"source":source,"sort":sort});
        let index = library.browse_index(&scope).unwrap();
        let playback = library.browse_scope_playback(&scope).unwrap();
        let ids: Vec<_> = index["entries"]
            .as_array()
            .unwrap()
            .iter()
            .map(|e| e["assetId"].clone())
            .collect();
        let played: Vec<_> = playback["tracks"]
            .as_array()
            .unwrap()
            .iter()
            .map(|e| e["asset"]["id"].clone())
            .collect();
        assert_eq!(ids, played, "sort={sort}");
        sequences.push(ids);
    }
    assert!(sequences.windows(2).any(|pair| pair[0] != pair[1]));
    assert_eq!(
        library.browse_index(&json!({"source":source})).unwrap(),
        library
            .browse_index(&json!({"source":source,"sort":"title"}))
            .unwrap()
    );
    assert!(library.browse_index(&json!({"sort":"unknown"})).is_err());
    assert!(
        library
            .browse_scope_playback(&json!({"sort":"unknown"}))
            .is_err()
    );
}

#[test]
fn selected_text_keys_share_index_budget_without_charging_unrelated_tags() {
    let mut library = Library::open(":memory:").unwrap();
    let source = library.create_source().unwrap();
    let generation = library.start_scan(&source).unwrap();
    for batch in 0..5 {
        library
            .commit_batch(
                &source,
                generation,
                batch,
                (0..120)
                    .map(|i| Observation {
                        locator: format!("{}.flac", batch * 120 + i),
                        size: 42,
                        modified_ms: Some(100),
                    })
                    .collect(),
                batch == 4,
            )
            .unwrap();
    }
    // Legal 4096-scalar tags can be 16 KiB each even with tiny browse titles.
    let long = "\u{1f600}".repeat(4096);
    let payload = json!({"status":"parsed","title":"A","artists":[long],
        "album":long,"fileName":long,"durationMs":1000,"sampleRate":8000,"channels":1});
    let mut after = None;
    loop {
        let assets = library.page(&source, after.as_deref(), 256).unwrap();
        if assets.is_empty() {
            break;
        }
        after = assets.last().map(|a| a.id.clone());
        for asset in assets {
            library
                .store_metadata(&asset, generation, &payload)
                .unwrap();
        }
    }
    for sort in [
        "title",
        "titleDesc",
        "duration",
        "durationDesc",
        "modifiedDesc",
        "sizeDesc",
    ] {
        assert_eq!(
            library
                .browse_index(&json!({"source":source,"sort":sort}))
                .unwrap()["entries"]
                .as_array()
                .unwrap()
                .len(),
            600,
            "sort={sort}"
        );
    }
    for sort in ["artist", "album", "fileName"] {
        assert!(
            matches!(
                library.browse_index(&json!({"source":source,"sort":sort})),
                Err(Error::InvalidInput)
            ),
            "sort={sort}"
        );
    }
    assert!(
        library
            .browse_index(&json!({"source":source,"sort":"sizeDesc"}))
            .is_ok()
    );
}
