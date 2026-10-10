//! Compact whole-result navigation; full metadata stays page-bounded.
use super::*;
use pinyin::ToPinyin;
use serde_json::{Value, json};

pub fn order(labels: &[String]) -> Value {
    let keys: Vec<_> = labels
        .iter()
        .map(|s| {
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
                .map(|ch| ch.to_ascii_uppercase().to_string())
                .unwrap_or("#".into());
            (initial, key)
        })
        .collect();
    let mut indices: Vec<_> = (0..labels.len()).collect();
    indices.sort_by(|a, b| {
        let rank = |i: usize| if keys[i].0 == "#" { "~" } else { &keys[i].0 };
        rank(*a)
            .cmp(rank(*b))
            .then(keys[*a].1.cmp(&keys[*b].1))
            .then(a.cmp(b))
    });
    let mut sections = serde_json::Map::new();
    for (position, i) in indices.iter().enumerate() {
        sections
            .entry(keys[*i].0.clone())
            .or_insert(json!(position));
    }
    json!({"indices":indices,"sections":sections})
}

impl Library {
    pub fn browse_index(&self, scope: &Value) -> Result<Value> {
        let field = |key: &str| scope[key].as_str();
        let pattern = field("query")
            .filter(|s| !s.trim().is_empty())
            .map(metadata::search_pattern)
            .transpose()?;
        let mut stmt = self.db.prepare(r#"SELECT a.id,t.id,a.source_id,
            COALESCE(NULLIF(json_extract(m.payload,'$.title'),''),NULLIF(json_extract(m.payload,'$.fileName'),''),'未读取标题')
            FROM assets a JOIN tracks t ON t.asset_id=a.id LEFT JOIN track_metadata m ON m.asset_id=a.id
            WHERE (?1 IS NULL OR a.source_id=?1)
            AND (?2=0 OR EXISTS(SELECT 1 FROM favorites f WHERE f.track_id=t.id))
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

    pub fn metadata_by_ids(&self, ids: &[String]) -> Result<Vec<MetadataEntry>> {
        if ids.len() > 64 {
            return Err(Error::InvalidInput);
        }
        let mut stmt = self.db.prepare(r#"SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision,
            m.payload,t.metadata_stale,EXISTS(SELECT 1 FROM favorites f WHERE f.track_id=t.id)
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
}

#[cfg(test)]
mod tests {
    use super::*;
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
