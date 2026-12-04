//! Compact whole-result navigation; full metadata stays page-bounded.
use super::*;
use pinyin::ToPinyin;
use serde_json::{Value, json};

pub fn order(labels: &[String]) -> Value {
    order_text(labels.iter().map(String::as_str))
}

pub(crate) fn text_key(s: &str) -> (u8, String) {
    let mut key = String::new();
    for ch in s.trim().chars() {
        if let Some(py) = ch.to_pinyin() {
            key.push_str(py.plain());
        } else {
            key.extend(ch.to_lowercase());
        }
    }
    let initial = key
        .chars()
        .find(|ch| ch.is_alphanumeric())
        .filter(|ch| ch.is_ascii_alphabetic())
        .map(|ch| ch.to_ascii_uppercase() as u8)
        .unwrap_or(b'#');
    (initial, key)
}

pub(crate) fn order_text<'a>(labels: impl Iterator<Item = &'a str>) -> Value {
    let keys: Vec<_> = labels.map(text_key).collect();
    let mut indices: Vec<_> = (0..keys.len()).collect();
    indices.sort_by(|left, right| {
        let rank = |index: usize| {
            if keys[index].0 == b'#' {
                b'~'
            } else {
                keys[index].0
            }
        };
        rank(*left)
            .cmp(&rank(*right))
            .then_with(|| keys[*left].1.cmp(&keys[*right].1))
            .then_with(|| left.cmp(right))
    });
    let mut sections = serde_json::Map::new();
    let mut previous = None;
    for (position, index) in indices.iter().enumerate() {
        let initial = keys[*index].0;
        if previous != Some(initial) {
            sections.insert(char::from(initial).to_string(), json!(position));
            previous = Some(initial);
        }
    }
    json!({"indices":indices,"sections":sections})
}

impl Library {
    pub fn browse_index(&self, scope: &Value) -> Result<Value> {
        let sort = crate::catalog_sort::browse_sort(scope)?;
        let (mut rows, keys) = self.browse_rows(scope, sort)?;
        // Sort the complete scope; the returned permutation owns no row borrows.
        let mut sorted = crate::catalog_sort::browse_order(&rows, &keys, sort);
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

    /// Scope membership for statistics, without ordering or bridge metadata.
    pub fn browse_track_ids(&self, scope: &Value) -> Result<Value> {
        // Match the sizeDesc preflight admission regardless of the eventual
        // display sort or supplied counts, including its numeric-key budget.
        let (rows, _) = self.browse_rows(scope, "sizeDesc")?;
        Ok(Value::Array(
            rows.into_iter()
                .map(|mut row| row["trackId"].take())
                .collect(),
        ))
    }

    fn browse_rows(
        &self,
        scope: &Value,
        sort: &str,
    ) -> Result<(Vec<Value>, Vec<crate::catalog_sort::BrowseKey>)> {
        let counts = if sort == "playCountDesc" {
            match scope.get("playCounts") {
                None => None,
                Some(Value::Object(counts))
                    if counts.len() <= 50_000
                        && encoded_size(counts)? <= 8 * 1024 * 1024
                        && counts.values().all(|v| v.as_i64().is_some_and(|n| n >= 0)) =>
                {
                    Some(counts)
                }
                _ => return Err(Error::InvalidInput),
            }
        } else {
            None
        };
        let field = |key: &str| scope[key].as_str();
        let pattern = field("query")
            .filter(|s| !s.trim().is_empty())
            .map(metadata::search_pattern)
            .transpose()?;
        let mut stmt = self.db.prepare(r#"SELECT a.id,t.id,a.source_id,
            COALESCE(NULLIF(json_extract(m.payload,'$.title'),''),NULLIF(json_extract(m.payload,'$.fileName'),''),'未读取标题'),
            CASE ?7
                WHEN 'artist' THEN json_extract(m.payload,'$.artists[0]')
                WHEN 'album' THEN json_extract(m.payload,'$.album')
                WHEN 'fileName' THEN json_extract(m.payload,'$.fileName')
                WHEN 'duration' THEN json_extract(m.payload,'$.durationMs')
                WHEN 'durationDesc' THEN json_extract(m.payload,'$.durationMs')
                WHEN 'modifiedDesc' THEN a.modified_ms
                WHEN 'sizeDesc' THEN a.size END
            FROM assets a JOIN tracks t ON t.asset_id=a.id LEFT JOIN track_metadata m ON m.asset_id=a.id
            WHERE (?1 IS NULL OR a.source_id=?1)
            AND (?1 IS NOT NULL OR a.id IN (SELECT id FROM visible_assets))
            AND (?2=0 OR EXISTS(SELECT 1 FROM favorite_assets f WHERE f.asset_id=a.id))
            AND (?3 IS NULL OR EXISTS(SELECT 1 FROM artist_memberships x WHERE x.asset_id=a.id AND x.name=?3))
            AND (?4 IS NULL OR EXISTS(SELECT 1 FROM album_memberships x WHERE x.asset_id=a.id AND x.candidate_key=?4))
            AND (?5 IS NULL OR EXISTS(SELECT 1 FROM asset_directories x WHERE x.asset_id=a.id AND x.directory_id=?5))
            AND (?6 IS NULL OR baka_search_fold(a.locator) LIKE ?6 ESCAPE '\' OR baka_search_fold(COALESCE(m.search_text,'')) LIKE ?6 ESCAPE '\')
            ORDER BY a.id LIMIT 50001"#)?;
        let mut keys = Vec::new();
        let mut key_bytes = 0;
        let mut rows = Vec::new();
        let mut cursor = stmt.query(params![
            field("source"),
            scope["favorites"].as_bool().unwrap_or(false),
            field("artist"),
            field("album"),
            field("folder"),
            pattern,
            sort
        ])?;
        while let Some(row) = cursor.next()? {
            let key = match sort {
                "playCountDesc" => {
                    let track_id: String = row.get(1)?;
                    Some(crate::catalog_sort::BrowseKey::Number(Some(
                        counts
                            .and_then(|c| c.get(&track_id))
                            .and_then(Value::as_i64)
                            .unwrap_or(0),
                    )))
                }
                "title" | "titleDesc" => None,
                "artist" | "album" | "fileName" => Some(crate::catalog_sort::BrowseKey::Text(
                    row.get::<_, Option<String>>(4)?.unwrap_or_default(),
                )),
                _ => Some(crate::catalog_sort::BrowseKey::Number(row.get(4)?)),
            };
            if let Some(key) = key {
                // Count the selected-key array, including delimiters, without
                // allocating a temporary JSON buffer.
                key_bytes += encoded_size(&key)? + if keys.is_empty() { 2 } else { 1 };
                if key_bytes > 8 * 1024 * 1024 {
                    return Err(Error::InvalidInput);
                }
                keys.push(key);
            }
            rows.push(json!({"assetId":row.get::<_,String>(0)?,"trackId":row.get::<_,String>(1)?,"sourceId":row.get::<_,String>(2)?,"title":row.get::<_,String>(3)?}));
            if rows.len() > 50000 {
                return Err(Error::InvalidInput);
            }
        }
        if encoded_size(&rows)? + key_bytes > 8 * 1024 * 1024 {
            return Err(Error::InvalidInput);
        }
        Ok((rows, keys))
    }

    pub fn metadata_by_ids(&self, ids: &[String]) -> Result<Vec<MetadataEntry>> {
        if ids.len() > 64 {
            return Err(Error::InvalidInput);
        }
        let sql = if ids.len() <= 1 {
            // Artwork cards read one asset: avoid JSON expansion and sorting.
            r#"SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision,
            m.payload,t.metadata_stale,EXISTS(SELECT 1 FROM favorite_assets f WHERE f.asset_id=a.id)
            FROM assets a JOIN tracks t ON t.asset_id=a.id
            LEFT JOIN track_metadata m ON m.asset_id=a.id WHERE a.id=?1"#
        } else {
            r#"SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision,
            m.payload,t.metadata_stale,EXISTS(SELECT 1 FROM favorite_assets f WHERE f.asset_id=a.id)
            FROM json_each(?1) requested
            CROSS JOIN assets a ON a.id=requested.value
            JOIN tracks t ON t.asset_id=a.id
            LEFT JOIN track_metadata m ON m.asset_id=a.id
            ORDER BY requested.key"#
        };
        let mut stmt = self.db.prepare_cached(sql)?;
        // The request ordinal preserves duplicates and caller order, while the
        // bound JSON array keeps arbitrary IDs out of the SQL grammar.
        let batch_input;
        let input = if ids.len() <= 1 {
            ids.first().map(String::as_str)
        } else {
            batch_input = serde_json::to_string(ids)?;
            Some(batch_input.as_str())
        };
        let mut cursor = stmt.query([input])?;
        let mut result = Vec::with_capacity(ids.len());
        // Unique joins return at most one row per requested occurrence. Stop
        // at that bound so single-ID reads keep the original one-step path.
        for _ in 0..ids.len() {
            let Some(row) = cursor.next()? else { break };
            let asset = row_asset(row)?;
            let payload: Option<String> = row.get(8)?;
            let stale = row.get(9)?;
            let favorite = row.get(10)?;
            result.push(MetadataEntry {
                asset,
                metadata: payload.map(|p| serde_json::from_str(&p)).transpose()?,
                stale,
                favorite,
            });
        }
        Ok(result)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reference_order(labels: &[String]) -> Value {
        let keys: Vec<_> = labels
            .iter()
            .map(|label| {
                let mut key = String::new();
                for character in label.trim().chars() {
                    if let Some(pinyin) = character.to_pinyin() {
                        key.push_str(pinyin.plain());
                    } else {
                        key.extend(character.to_lowercase());
                    }
                }
                let initial = key
                    .chars()
                    .find(|character| character.is_alphanumeric())
                    .filter(|character| character.is_ascii_alphabetic())
                    .map(|character| character.to_ascii_uppercase().to_string())
                    .unwrap_or("#".into());
                (initial, key)
            })
            .collect();
        let mut indices: Vec<_> = (0..labels.len()).collect();
        indices.sort_by(|left, right| {
            let rank = |index: usize| {
                if keys[index].0 == "#" {
                    "~"
                } else {
                    &keys[index].0
                }
            };
            rank(*left)
                .cmp(rank(*right))
                .then(keys[*left].1.cmp(&keys[*right].1))
                .then(left.cmp(right))
        });
        let mut sections = serde_json::Map::new();
        for (position, index) in indices.iter().enumerate() {
            sections
                .entry(keys[*index].0.clone())
                .or_insert(json!(position));
        }
        json!({"indices":indices,"sections":sections})
    }

    fn labels_for_measurement(count: usize) -> Vec<String> {
        let prefixes = [
            "周杰倫",
            "愛樂 LIVE",
            "Alpha",
            "Zebra",
            "123",
            "😀",
            "Été",
            "カタカナ",
        ];
        (0..count)
            .map(|index| {
                format!(
                    "{} {:04}",
                    prefixes[index % prefixes.len()],
                    (count - index) % 1000
                )
            })
            .collect()
    }

    #[test]
    fn alphabetic_order_matches_original_for_unicode_and_duplicate_labels() {
        let corpus = [
            "",
            " ",
            "\0",
            "#",
            "9音乐",
            "😀",
            "爱",
            "愛",
            "张三",
            "张三",
            "alice",
            "ALICE",
            "  Alpha",
            "八",
            "Zebra",
            "𠮷",
            "İ",
            "ΣΟΣ",
            "éclair",
            "Cafe\u{301}",
            "カタカナ",
            "한글",
            "العربية",
            "123abc",
            "!Alpha",
            "\u{2003}Beta\u{2003}",
        ];
        assert_eq!(order(&[]), reference_order(&[]));
        for rotation in 0..corpus.len() {
            let labels: Vec<_> = corpus
                .iter()
                .cycle()
                .skip(rotation)
                .take(corpus.len() * 2)
                .map(|label| label.to_string())
                .collect();
            assert_eq!(order(&labels), reference_order(&labels));
        }
        let labels = labels_for_measurement(5000);
        assert_eq!(order(&labels), reference_order(&labels));
    }

    #[test]
    #[ignore = "manual host timing; not a device benchmark"]
    fn alphabetic_order_measurement() {
        use std::hint::black_box;
        use std::time::Instant;
        for count in [1000, 10000, 50000] {
            let labels = labels_for_measurement(count);
            assert_eq!(order(&labels), reference_order(&labels));
            let mut samples = [Vec::new(), Vec::new()];
            for sample in 0..10 {
                for slot in 0..2 {
                    let variant = (sample + slot) % 2;
                    let planner = if variant == 0 { reference_order } else { order };
                    let started = Instant::now();
                    black_box(planner(black_box(&labels)));
                    if sample >= 3 {
                        samples[variant].push(started.elapsed());
                    }
                }
            }
            for durations in &mut samples {
                durations.sort_unstable();
            }
            eprintln!(
                "alphabetic labels={count}: reference={:?} production={:?}",
                samples[0][3], samples[1][3]
            );
        }
    }

    #[test]
    fn chinese_case_symbols_and_duplicates_are_stable() {
        let labels = [
            "张三", "alice", "  Alpha", "八", "9音乐", "😀", "爱", "alice",
        ]
        .map(str::to_owned);
        let result = order(&labels);
        assert_eq!(result["indices"], json!([6, 1, 7, 2, 3, 0, 4, 5]));
        assert_eq!(result["sections"], json!({"A":0,"B":4,"Z":5,"#":6}));
    }
}

#[cfg(test)]
#[path = "alphabetic_ownership_tests.rs"]
mod ownership_tests;

#[cfg(test)]
#[path = "metadata_batch_tests.rs"]
mod metadata_batch_tests;

#[cfg(test)]
#[path = "browse_track_ids_tests.rs"]
mod browse_track_ids_tests;
