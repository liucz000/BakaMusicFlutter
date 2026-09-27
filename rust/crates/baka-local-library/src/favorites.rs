//! User-owned favorites reference stable track IDs, independently of scan state.
use super::*;

impl Library {
    pub fn is_favorite(&self, track_id: &str) -> Result<bool> {
        Ok(self.db.query_row(
            "SELECT EXISTS(SELECT 1 FROM favorites WHERE track_id=?1)",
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
            tx.execute("DELETE FROM favorites WHERE track_id=?1", [track_id])?;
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
             JOIN favorites f ON f.track_id=t.id
             LEFT JOIN track_metadata m ON m.asset_id=a.id
             WHERE (?1 IS NULL OR a.source_id=?1) AND a.id>?2 AND (?3 IS NULL OR
                lower(a.locator) LIKE ?3 ESCAPE '\' OR COALESCE(m.search_text,'') LIKE ?3 ESCAPE '\')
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
