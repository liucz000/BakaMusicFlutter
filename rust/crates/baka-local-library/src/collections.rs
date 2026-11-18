use super::*;
use serde_json::{Value, json};

impl Library {
    pub fn browse_playback(&self, source: Option<&str>, query: Option<&str>) -> Result<Value> {
        self.browse_scope_playback(&json!({"source": source, "query": query}))
    }

    /// Capture the complete displayed scope in the same order as its lazy index.
    pub fn browse_scope_playback(&self, scope: &Value) -> Result<Value> {
        let transaction = self.db.unchecked_transaction()?;
        if let Some(source) = scope["source"].as_str() {
            self.source(source)?;
        }
        let index = self.browse_index(scope)?;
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
            for entry in self.metadata_by_ids(&ids)? {
                let available = match availability.get(&entry.asset.source_id) {
                    Some(available) => *available,
                    None => {
                        let available =
                            self.source(&entry.asset.source_id)?.availability == "available";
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

    pub fn collection_index(
        &self,
        kind: &str,
        source: Option<&str>,
        limit: u32,
    ) -> Result<Vec<Value>> {
        if limit == 0 || limit > 50000 {
            return Err(Error::InvalidInput);
        }
        if let Some(source) = source {
            self.source(source)?;
        }
        let (table, key, label) = match kind {
            "albums" => ("album_memberships", "candidate_key", "candidate_key"),
            "artists" => ("artist_memberships", "name", "name"),
            "folders" => (
                "asset_directories",
                "directory_id",
                "MIN(relative_directory)",
            ),
            _ => return Err(Error::InvalidInput),
        };
        let title = if kind == "albums" {
            "COALESCE(json_extract(m.payload,'$.album'),'')"
        } else {
            "CASE WHEN g.label='' THEN s.label ELSE g.label END"
        };
        let sql = format!(
            "WITH grouped AS (
                SELECT source_id,{key} AS group_key,{label} AS label,
                    COUNT(*) AS count,MIN(asset_id) AS representative
                FROM {table} WHERE (?1 IS NULL OR source_id=?1)
                AND (?1 IS NOT NULL OR asset_id IN (SELECT id FROM visible_assets))
                GROUP BY source_id,{key} LIMIT 50001
             ) SELECT g.source_id,s.label,s.availability,g.group_key,g.count,
                g.representative,m.payload,g.label,{title} AS title
             FROM grouped g JOIN sources s ON s.id=g.source_id
             LEFT JOIN track_metadata m ON m.asset_id=g.representative
             ORDER BY title COLLATE baka_natural_v1,g.source_id,g.group_key LIMIT ?2"
        );
        let mut statement = self.db.prepare(&sql)?;
        let rows = statement.query_map(params![source, limit + 1], |row| {
            Ok((
                row.get::<_, String>(0)?,
                row.get::<_, String>(1)?,
                row.get::<_, String>(2)?,
                row.get::<_, String>(3)?,
                row.get::<_, i64>(4)?,
                row.get::<_, String>(5)?,
                row.get::<_, Option<String>>(6)?,
                row.get::<_, String>(7)?,
                row.get::<_, String>(8)?,
            ))
        })?;
        let mut entries = Vec::new();
        let mut bytes = 0;
        for row in rows {
            if entries.len() == 50000 {
                return Err(Error::InvalidInput);
            }
            if entries.len() == limit as usize {
                break;
            }
            let (
                source_id,
                source_label,
                availability,
                key,
                count,
                first_asset,
                payload,
                directory,
                title,
            ) = row?;
            let metadata: Value = payload
                .map(|value| serde_json::from_str(&value))
                .transpose()?
                .unwrap_or(Value::Null);
            let album = if kind == "albums" {
                json!({"key": key, "candidate": serde_json::from_str::<Value>(&key)?,
                    "trackCount": count, "displayAlbum": metadata["album"],
                    "displayAlbumArtists": metadata["albumArtists"]})
            } else {
                Value::Null
            };
            let entry = json!({
                "key": key, "sourceId": source_id, "sourceLabel": source_label,
                "availability": availability, "title": title, "trackCount": count,
                "firstAssetId": first_asset, "relativeDirectory": directory, "album": album
            });
            bytes += serde_json::to_vec(&entry)?.len();
            if bytes > 8 * 1024 * 1024 {
                return Err(Error::BrowseTooLarge);
            }
            entries.push(entry);
        }
        Ok(entries)
    }
}
