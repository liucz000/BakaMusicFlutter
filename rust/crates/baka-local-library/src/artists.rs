//! Tag-name artist browsing. Names are not claimed to be resolved person IDs.
use super::*;
use serde::Serialize;

#[derive(Debug, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ArtistSummary {
    pub name: String,
    pub track_count: u64,
}

impl Library {
    /// Capture the complete exact category in one bounded read transaction.
    pub fn artist_playback(&self, source: &str, artist: &str) -> Result<serde_json::Value> {
        let tx = self.db.unchecked_transaction()?;
        let available = self.source(source)?.availability == "available";
        let mut tracks = Vec::new();
        let mut skipped = 0;
        let mut count = 0;
        let mut bytes = 0;
        let mut cursor: Option<String> = None;
        loop {
            let page = self.artist_tracks(source, artist, cursor.as_deref(), 256)?;
            if page.is_empty() {
                break;
            }
            count += page.len();
            if count > 10_000 {
                return Err(Error::ArtistTooLarge);
            }
            for entry in page {
                cursor = Some(entry.asset.id.clone());
                if !available || !entry.asset.available {
                    skipped += 1;
                    continue;
                }
                bytes += serde_json::to_vec(&entry)?.len();
                if bytes > 8 * 1024 * 1024 {
                    return Err(Error::ArtistTooLarge);
                }
                tracks.push(entry);
            }
        }
        tx.commit()?;
        Ok(serde_json::json!({"tracks": tracks, "skipped": skipped}))
    }

    /// Exact tag spelling, SQLite BINARY order, bounded keyset output.
    /// Keep offline and stale metadata visible, as in metadata_page.
    pub fn artists_page(
        &self,
        source: &str,
        after_name: Option<&str>,
        limit: u32,
    ) -> Result<Vec<ArtistSummary>> {
        if limit == 0 || limit > 256 {
            return Err(Error::InvalidInput);
        }
        let mut stmt = self.db.prepare(
            "SELECT name,COUNT(*) FROM artist_memberships
             WHERE source_id=?1 AND name>?2 COLLATE BINARY
             GROUP BY name COLLATE BINARY
             ORDER BY name COLLATE BINARY LIMIT ?3",
        )?;
        let rows = stmt.query_map(params![source, after_name.unwrap_or(""), limit], |r| {
            Ok(ArtistSummary {
                name: r.get(0)?,
                track_count: r.get::<_, i64>(1)? as u64,
            })
        })?;
        rows.map(|row| row.map_err(Error::from)).collect()
    }

    /// Exact artist membership: never use substring search for category details.
    pub fn artist_tracks(
        &self,
        source: &str,
        artist: &str,
        after_id: Option<&str>,
        limit: u32,
    ) -> Result<Vec<MetadataEntry>> {
        if artist.trim().is_empty() || artist.chars().count() > 4096 || limit == 0 || limit > 256 {
            return Err(Error::InvalidInput);
        }
        let mut stmt = self.db.prepare(
            "SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision,
                    m.payload,t.metadata_stale,EXISTS(SELECT 1 FROM favorite_assets f WHERE f.asset_id=a.id)
             FROM artist_memberships am JOIN assets a ON a.id=am.asset_id
             JOIN tracks t ON t.asset_id=a.id
             JOIN track_metadata m ON m.asset_id=a.id
             WHERE am.source_id=?1 AND am.asset_id>?2 AND am.name=?3 COLLATE BINARY
             ORDER BY am.asset_id LIMIT ?4",
        )?;
        let rows = stmt.query_map(
            params![source, after_id.unwrap_or(""), artist, limit],
            |r| {
                Ok((
                    row_asset(r)?,
                    r.get::<_, String>(8)?,
                    r.get::<_, bool>(9)?,
                    r.get::<_, bool>(10)?,
                ))
            },
        )?;
        rows.map(|row| {
            let (asset, payload, stale, favorite) = row?;
            Ok(MetadataEntry {
                asset,
                metadata: Some(serde_json::from_str(&payload)?),
                stale,
                favorite,
            })
        })
        .collect()
    }
}

#[cfg(test)]
mod playback_tests {
    use super::*;

    #[test]
    fn exact_snapshot_crosses_pages_and_recovers_after_budget_failure() {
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
            .execute(
                "INSERT INTO track_metadata(asset_id,payload) SELECT id,'{}' FROM assets",
                [],
            )
            .unwrap();
        lib.db.execute("INSERT INTO artist_memberships(source_id,name,asset_id) SELECT source_id,'Ann',id FROM assets", []).unwrap();
        let snapshot = lib.artist_playback(&source, "Ann").unwrap();
        let tracks = snapshot["tracks"].as_array().unwrap();
        assert_eq!(tracks.len(), 300);
        assert!(
            tracks
                .windows(2)
                .all(|w| w[0]["asset"]["id"].as_str() < w[1]["asset"]["id"].as_str())
        );
        assert!(
            lib.artist_playback(&source, "Anna").unwrap()["tracks"]
                .as_array()
                .unwrap()
                .is_empty()
        );
        assert!(matches!(
            lib.artist_playback(&source, ""),
            Err(Error::InvalidInput)
        ));
        assert!(matches!(
            lib.artist_playback("missing", "Ann"),
            Err(Error::SourceMissing)
        ));
        let payload = serde_json::json!({"title": "x".repeat(30_000)}).to_string();
        lib.db
            .execute("UPDATE track_metadata SET payload=?1", [payload])
            .unwrap();
        assert!(matches!(
            lib.artist_playback(&source, "Ann"),
            Err(Error::ArtistTooLarge)
        ));
        lib.set_source_availability(&source, generation, "offline")
            .unwrap();
        let offline = lib.artist_playback(&source, "Ann").unwrap();
        assert_eq!(offline["skipped"], 300);
        assert!(offline["tracks"].as_array().unwrap().is_empty());
        lib.set_source_availability(
            &source,
            lib.source(&source).unwrap().generation.parse().unwrap(),
            "available",
        )
        .unwrap();
        lib.db
            .execute("UPDATE track_metadata SET payload='{}'", [])
            .unwrap();
        lib.db
            .execute(
                "UPDATE assets SET available=0 WHERE id=(SELECT MIN(id) FROM assets)",
                [],
            )
            .unwrap();
        let restored = lib.artist_playback(&source, "Ann").unwrap();
        assert_eq!(restored["skipped"], 1);
        assert_eq!(restored["tracks"].as_array().unwrap().len(), 299);
        assert_eq!(snapshot["tracks"].as_array().unwrap().len(), 300);
    }
}
