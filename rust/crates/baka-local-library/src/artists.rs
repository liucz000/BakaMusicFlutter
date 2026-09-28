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
            "SELECT j.value,COUNT(DISTINCT a.id)
             FROM assets a JOIN track_metadata m ON m.asset_id=a.id,
                  json_each(m.payload,'$.artists') j
             WHERE a.source_id=?1 AND j.type='text' AND j.value>?2 COLLATE BINARY
             GROUP BY j.value COLLATE BINARY
             ORDER BY j.value COLLATE BINARY LIMIT ?3",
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
                    m.payload,t.metadata_stale,EXISTS(SELECT 1 FROM favorites f WHERE f.track_id=t.id)
             FROM assets a JOIN tracks t ON t.asset_id=a.id
             JOIN track_metadata m ON m.asset_id=a.id
             WHERE a.source_id=?1 AND a.id>?2 AND EXISTS(
                 SELECT 1 FROM json_each(m.payload,'$.artists') j
                 WHERE j.type='text' AND j.value=?3 COLLATE BINARY)
             ORDER BY a.id LIMIT ?4",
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
