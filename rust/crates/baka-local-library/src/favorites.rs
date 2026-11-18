//! User-owned favorites reference stable track IDs, independently of scan state.
use super::*;

impl Library {
    /// Bounded read transaction, preserving the same order/filter as the browser.
    pub fn favorites_playback(&self, query: Option<&str>) -> Result<serde_json::Value> {
        let tx = self.db.unchecked_transaction()?;
        let mut tracks = Vec::new();
        let mut skipped = 0;
        let mut count = 0;
        let mut bytes = 0;
        let mut cursor: Option<String> = None;
        let mut availability = std::collections::HashMap::new();
        loop {
            let page = self.all_favorites_page(query, cursor.as_deref(), 256)?;
            if page.is_empty() {
                break;
            }
            count += page.len();
            if count > 10_000 {
                return Err(Error::FavoritesTooLarge);
            }
            for entry in page {
                cursor = Some(entry.asset.id.clone());
                let available = match availability.get(&entry.asset.source_id) {
                    Some(value) => *value,
                    None => {
                        let value =
                            self.source(&entry.asset.source_id)?.availability == "available";
                        availability.insert(entry.asset.source_id.clone(), value);
                        value
                    }
                };
                if !entry.asset.available || !available {
                    skipped += 1;
                    continue;
                }
                bytes += serde_json::to_vec(&entry)?.len();
                if bytes > 8 * 1024 * 1024 {
                    return Err(Error::FavoritesTooLarge);
                }
                tracks.push(entry);
            }
        }
        tx.commit()?;
        Ok(serde_json::json!({"tracks": tracks, "skipped": skipped}))
    }

    /// Count the same cross-source records as the favorites browser, including
    /// offline sources and missing originals, without loading track metadata.
    pub fn favorite_count(&self) -> Result<i64> {
        Ok(self.db.query_row(
            "SELECT COUNT(*) FROM favorite_assets f JOIN visible_assets a ON a.id=f.asset_id",
            [],
            |row| row.get(0),
        )?)
    }

    pub fn is_favorite(&self, track_id: &str) -> Result<bool> {
        Ok(self.db.query_row(
            "SELECT EXISTS(SELECT 1 FROM favorite_assets f JOIN tracks t ON t.asset_id=f.asset_id WHERE t.id=?1)",
            [track_id],
            |row| row.get(0),
        )?)
    }

    /// Explicit desired state is replay-safe, unlike a toggle command. Source
    /// availability does not gate user data; missing files remain favoriteable.
    pub fn set_favorite(&mut self, track_id: &str, asset_id: &str, favorite: bool) -> Result<()> {
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let matches: bool = tx.query_row(
            "SELECT EXISTS(SELECT 1 FROM tracks WHERE id=?1 AND asset_id=?2)",
            params![track_id, asset_id],
            |row| row.get(0),
        )?;
        if !matches {
            return Err(Error::AssetMissing);
        }
        if favorite {
            tx.execute(
                "INSERT OR IGNORE INTO favorites(track_id) VALUES(?1)",
                [track_id],
            )?;
        } else {
            tx.execute("DELETE FROM favorites WHERE track_id=?1 OR track_id IN (
                SELECT t.id FROM original_members own JOIN original_members peer
                ON peer.identity=own.identity AND peer.size=own.size AND peer.modified_seconds=own.modified_seconds
                JOIN tracks t ON t.asset_id=peer.asset_id WHERE own.asset_id=?2)", params![track_id,asset_id])?;
        }
        tx.commit()?;
        Ok(())
    }

    /// Same bounded asset-id cursor and search semantics as the source browser.
    pub fn favorite_page(
        &self,
        source: &str,
        query: Option<&str>,
        after_id: Option<&str>,
        limit: u32,
    ) -> Result<Vec<MetadataEntry>> {
        self.favorite_page_filtered(Some(source), query, after_id, limit)
    }

    /// Cross-source favorites retain offline and missing assets for recovery.
    pub fn all_favorites_page(
        &self,
        query: Option<&str>,
        after_id: Option<&str>,
        limit: u32,
    ) -> Result<Vec<MetadataEntry>> {
        self.favorite_page_filtered(None, query, after_id, limit)
    }

    fn favorite_page_filtered(
        &self,
        source: Option<&str>,
        query: Option<&str>,
        after_id: Option<&str>,
        limit: u32,
    ) -> Result<Vec<MetadataEntry>> {
        if limit == 0 || limit > 256 {
            return Err(Error::InvalidInput);
        }
        let pattern = query.map(metadata::search_pattern).transpose()?;
        let mut statement = self.db.prepare(
            r#"SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision,
                m.payload,t.metadata_stale
             FROM assets a JOIN tracks t ON t.asset_id=a.id
             JOIN favorite_assets f ON f.asset_id=a.id
             LEFT JOIN track_metadata m ON m.asset_id=a.id
             WHERE (?1 IS NULL OR a.source_id=?1) AND (?1 IS NOT NULL OR a.id IN (SELECT id FROM visible_assets)) AND a.id>?2 AND (?3 IS NULL OR
                baka_search_fold(a.locator) LIKE ?3 ESCAPE '\' OR baka_search_fold(COALESCE(m.search_text,'')) LIKE ?3 ESCAPE '\')
             ORDER BY a.id LIMIT ?4"#)?;
        let rows = statement.query_map(
            params![source, after_id.unwrap_or(""), pattern, limit],
            |row| {
                Ok((
                    row_asset(row)?,
                    row.get::<_, Option<String>>(8)?,
                    row.get::<_, bool>(9)?,
                ))
            },
        )?;
        rows.map(|row| {
            let (asset, payload, stale) = row?;
            Ok(MetadataEntry {
                asset,
                metadata: payload.map(|p| serde_json::from_str(&p)).transpose()?,
                stale,
                favorite: true,
            })
        })
        .collect()
    }
}

#[cfg(test)]
mod playback_tests {
    use super::*;
    #[test]
    fn snapshot_crosses_pages_retains_order_and_rolls_back_budget_failure() {
        let dir = tempfile::tempdir().unwrap();
        let mut lib = Library::open(dir.path().join("library.db")).unwrap();
        let source = lib.create_source().unwrap();
        let generation = lib.start_scan(&source).unwrap();
        for batch in 0..3 {
            lib.commit_batch(
                &source,
                generation,
                batch,
                (0..100)
                    .map(|i| Observation {
                        locator: format!("song{}.flac", batch * 100 + i),
                        size: 10,
                        modified_ms: None,
                    })
                    .collect(),
                batch == 2,
            )
            .unwrap();
        }
        lib.db
            .execute("INSERT INTO favorites(track_id) SELECT id FROM tracks", [])
            .unwrap();
        let snapshot = lib.favorites_playback(None).unwrap();
        let tracks = snapshot["tracks"].as_array().unwrap();
        assert_eq!(tracks.len(), 300);
        assert_eq!(lib.favorite_count().unwrap(), 300);
        assert!(
            tracks
                .windows(2)
                .all(|w| w[0]["asset"]["id"].as_str() < w[1]["asset"]["id"].as_str())
        );
        assert_eq!(
            lib.favorites_playback(Some("song299")).unwrap()["tracks"]
                .as_array()
                .unwrap()
                .len(),
            1
        );
        assert!(lib.favorites_playback(Some("")).is_err());
        let payload = serde_json::json!({"title":"x".repeat(30_000)}).to_string();
        lib.db
            .execute(
                "INSERT INTO track_metadata(asset_id,payload) SELECT id,?1 FROM assets",
                [payload],
            )
            .unwrap();
        assert!(matches!(
            lib.favorites_playback(None),
            Err(Error::FavoritesTooLarge)
        ));
        lib.set_source_availability(&source, generation, "offline")
            .unwrap();
        let unavailable = lib.favorites_playback(None).unwrap();
        assert_eq!(unavailable["skipped"], 300);
        assert_eq!(lib.favorite_count().unwrap(), 300);
        assert!(unavailable["tracks"].as_array().unwrap().is_empty());
        assert_eq!(snapshot["tracks"].as_array().unwrap().len(), 300);
    }
}
