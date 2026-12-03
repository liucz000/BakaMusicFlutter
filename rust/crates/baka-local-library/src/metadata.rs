//! Durable parsed metadata, guarded against stale scans and concurrent writers.
use super::*;
use serde::{Deserialize, Serialize};
use serde_json::Value;

/// Lossy file quality from measured audio bitrate in kbps, after codec admission.
pub fn lossy_quality_tier(bitrate: Option<u32>) -> Option<&'static str> {
    match bitrate {
        Some(320..) => Some("HQ"),
        Some(192..=319) => Some("MQ"),
        Some(1..=191) => Some("LQ"),
        _ => None,
    }
}

fn normalize_legacy_quality(payload: &mut Value) {
    // The old classifier emitted standard only for confirmed lossy codecs.
    // Reuse that evidence, without guessing quality from a container suffix.
    if payload["quality"] == "standard" {
        let bitrate = payload["bitrateKbps"]
            .as_u64()
            .and_then(|value| u32::try_from(value).ok());
        payload["quality"] = lossy_quality_tier(bitrate).into();
    }
}

pub(super) fn migrate_quality_tiers(tx: &rusqlite::Transaction<'_>) -> Result<()> {
    let mut statement = tx.prepare(
        "SELECT asset_id,payload FROM track_metadata
         WHERE json_extract(payload,'$.quality')='standard'",
    )?;
    let mut rows = statement.query([])?;
    while let Some(row) = rows.next()? {
        let asset: String = row.get(0)?;
        let mut payload: Value = serde_json::from_str(&row.get::<_, String>(1)?)?;
        normalize_legacy_quality(&mut payload);
        tx.execute(
            "UPDATE track_metadata SET payload=?2 WHERE asset_id=?1",
            params![asset, serde_json::to_string(&payload)?],
        )?;
        tx.execute(
            "UPDATE tracks SET metadata_revision=metadata_revision+1 WHERE asset_id=?1",
            [asset],
        )?;
    }
    Ok(())
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Metadata {
    status: String,
    title: Option<String>,
    artists: Vec<String>,
    album: Option<String>,
    #[serde(default)]
    album_artists: Vec<String>,
    release_date: Option<String>,
    recording_date: Option<String>,
    original_release_date: Option<String>,
    disc_number: Option<u32>,
    track_number: Option<u32>,
    duration_ms: Option<u64>,
    sample_rate: Option<u32>,
    channels: Option<u8>,
    bit_depth: Option<u8>,
    file_name: Option<String>,
    format: Option<String>,
    codec: Option<String>,
    bitrate_kbps: Option<u32>,
    quality: Option<String>,
}
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MetadataEntry {
    pub asset: Asset,
    pub metadata: Option<Value>,
    pub stale: bool,
    pub favorite: bool,
}
impl Library {
    /// Exact indexed lookup for adapters preserving richer, current parsed tags.
    pub fn has_current_metadata(&self, id: &str) -> Result<bool> {
        Ok(self.db.query_row(
            "SELECT NOT t.metadata_stale AND m.payload IS NOT NULL FROM tracks t
             LEFT JOIN track_metadata m ON m.asset_id=t.asset_id WHERE t.asset_id=?1",
            [id],
            |r| r.get(0),
        )?)
    }
    /// One indexed identity lookup; readable without granting source access.
    pub fn track_details(&self, id: &str) -> Result<Value> {
        let asset = self.asset(id)?;
        let payload: Option<String> = self
            .db
            .query_row(
                "SELECT payload FROM track_metadata WHERE asset_id=?1",
                [id],
                |r| r.get(0),
            )
            .optional()?
            .flatten();
        let metadata: Value = payload
            .map(|p| serde_json::from_str(&p))
            .transpose()?
            .unwrap_or(Value::Null);
        let key: Option<String> = self
            .db
            .query_row(
                "SELECT candidate_key FROM album_memberships WHERE asset_id=?1",
                [id],
                |r| r.get(0),
            )
            .optional()?;
        let album = if let Some(key) = key {
            let count: i64 = self.db.query_row(
                "SELECT COUNT(*) FROM album_memberships WHERE source_id=?1 AND candidate_key=?2",
                params![asset.source_id, key],
                |r| r.get(0),
            )?;
            serde_json::json!({"key":key,"candidate":serde_json::from_str::<Value>(&key)?,
                "trackCount":count,"displayAlbum":metadata["album"],
                "displayAlbumArtists":metadata["albumArtists"].as_array().cloned().unwrap_or_default()})
        } else {
            Value::Null
        };
        Ok(serde_json::json!({"asset":asset,"metadata":metadata,"albumGroup":album}))
    }

    /// False means stale input. Failed transactions leave both payload and revision intact.
    pub fn store_metadata(
        &mut self,
        expected: &Asset,
        generation: u64,
        payload: &Value,
    ) -> Result<bool> {
        let metadata: Metadata = serde_json::from_value(payload.clone())?;
        let valid_text = |s: &str| !s.trim().is_empty() && s.chars().count() <= 4096;
        if metadata
            .file_name
            .as_deref()
            .is_some_and(|s| !valid_text(s) || s.contains(['/', '\\', '\0']))
            || metadata.format.as_deref().is_some_and(|s| !valid_text(s))
            || metadata.codec.as_deref().is_some_and(|s| !valid_text(s))
            || metadata.bitrate_kbps == Some(0)
            || metadata
                .quality
                .as_deref()
                .is_some_and(|q| !["HR", "SQ", "HQ", "MQ", "LQ", "standard"].contains(&q))
            || metadata.status != "parsed"
            || metadata.album_artists.len() > 32
            || metadata.album_artists.iter().any(|s| !valid_text(s))
            || [
                &metadata.release_date,
                &metadata.recording_date,
                &metadata.original_release_date,
            ]
            .into_iter()
            .flatten()
            .any(|s| !valid_text(s))
            || metadata.disc_number == Some(0)
            || metadata.track_number == Some(0)
            || metadata.artists.len() > 32
            || metadata.artists.iter().any(|s| !valid_text(s))
            || metadata.title.as_deref().is_some_and(|s| !valid_text(s))
            || metadata.album.as_deref().is_some_and(|s| !valid_text(s))
            || metadata
                .duration_ms
                .is_some_and(|n| n == 0 || n > i64::MAX as u64)
            || metadata.sample_rate == Some(0)
            || metadata.channels == Some(0)
            || metadata.bit_depth == Some(0)
        {
            return Err(Error::InvalidInput);
        }
        let mut normalized_payload = payload.clone();
        normalize_legacy_quality(&mut normalized_payload);
        let payload = &normalized_payload;
        let serialized = serde_json::to_string(payload)?;
        let search_text = searchable_text(&metadata);
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let current = tx.query_row(
            "SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision
             FROM assets a JOIN tracks t ON t.asset_id=a.id WHERE a.id=?1",
            [&expected.id], row_asset).optional()?;
        if current.as_ref() != Some(expected)
            || !expected.available
            || expected.observed.modified_ms.is_none()
        {
            return Ok(false);
        }
        let (epoch, availability): (i64, String) = tx.query_row(
            "SELECT generation,availability FROM sources WHERE id=?1",
            [&expected.source_id],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )?;
        if epoch != signed(generation)? || availability != "available" {
            return Ok(false);
        }
        let old: Option<String> = tx
            .query_row(
                "SELECT payload FROM track_metadata WHERE asset_id=?1",
                [&expected.id],
                |r| r.get(0),
            )
            .optional()?;
        if old.as_deref() != Some(&serialized) {
            let revision = expected
                .metadata_revision
                .checked_add(1)
                .ok_or(Error::InvalidInput)?;
            tx.execute(
                "INSERT INTO track_metadata(asset_id,payload,search_text) VALUES(?1,?2,?3)
                ON CONFLICT(asset_id) DO UPDATE SET payload=excluded.payload,
                search_text=excluded.search_text",
                params![expected.id, serialized, search_text],
            )?;
            tx.execute(
                "DELETE FROM artist_memberships WHERE asset_id=?1",
                [&expected.id],
            )?;
            albums::index_asset(&tx, &expected.source_id, &expected.id, Some(payload))?;
            for artist in &metadata.artists {
                tx.execute(
                    "INSERT OR IGNORE INTO artist_memberships(source_id,name,asset_id) VALUES(?1,?2,?3)",
                    params![expected.source_id, artist, expected.id],
                )?;
            }
            tx.execute(
                "UPDATE tracks SET metadata_revision=?1 WHERE asset_id=?2",
                params![signed(revision)?, expected.id],
            )?;
        }
        tx.execute(
            "UPDATE tracks SET metadata_stale=0 WHERE asset_id=?1",
            [&expected.id],
        )?;
        tx.commit()?;
        Ok(true)
    }

    /// Indexed, bounded keyset page including never-parsed and stale entries.
    pub fn metadata_page(
        &self,
        source: &str,
        after_id: Option<&str>,
        limit: u32,
    ) -> Result<Vec<MetadataEntry>> {
        if limit == 0 || limit > 256 {
            return Err(Error::InvalidInput);
        }
        let mut query = self.db.prepare(
            "SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision,
                m.payload,t.metadata_stale,EXISTS(SELECT 1 FROM favorite_assets f WHERE f.asset_id=a.id)
             FROM assets a JOIN tracks t ON t.asset_id=a.id
             LEFT JOIN track_metadata m ON m.asset_id=a.id
             WHERE a.source_id=?1 AND a.id>?2 ORDER BY a.id LIMIT ?3")?;
        let rows = query.query_map(params![source, after_id.unwrap_or(""), limit], |r| {
            Ok((
                row_asset(r)?,
                r.get::<_, Option<String>>(8)?,
                r.get::<_, bool>(9)?,
                r.get::<_, bool>(10)?,
            ))
        })?;
        rows.map(|row| {
            let (asset, payload, stale, favorite) = row?;
            Ok(MetadataEntry {
                asset,
                metadata: payload.map(|p| serde_json::from_str(&p)).transpose()?,
                stale,
                favorite,
            })
        })
        .collect()
    }

    /// One bounded asset-id page across sources. Offline/missing assets remain
    /// visible; reading this index does not grant permission or resolve audio.
    pub fn all_metadata_page(
        &self,
        query: Option<&str>,
        after_id: Option<&str>,
        limit: u32,
    ) -> Result<Vec<MetadataEntry>> {
        if limit == 0 || limit > 256 {
            return Err(Error::InvalidInput);
        }
        let pattern = query.map(search_pattern).transpose()?;
        let mut statement = self.db.prepare(
            r#"SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision,
                m.payload,t.metadata_stale,EXISTS(SELECT 1 FROM favorite_assets f WHERE f.asset_id=a.id)
             FROM visible_assets a JOIN tracks t ON t.asset_id=a.id
             LEFT JOIN track_metadata m ON m.asset_id=a.id
             WHERE a.id>?1 AND (?2 IS NULL OR
                baka_search_fold(a.locator) LIKE ?2 ESCAPE '\' OR baka_search_fold(COALESCE(m.search_text,'')) LIKE ?2 ESCAPE '\')
             ORDER BY a.id LIMIT ?3"#,
        )?;
        let rows = statement.query_map(params![after_id.unwrap_or(""), pattern, limit], |row| {
            Ok((
                row_asset(row)?,
                row.get::<_, Option<String>>(8)?,
                row.get::<_, bool>(9)?,
                row.get::<_, bool>(10)?,
            ))
        })?;
        rows.map(|row| {
            let (asset, payload, stale, favorite) = row?;
            Ok(MetadataEntry {
                asset,
                metadata: payload.map(|p| serde_json::from_str(&p)).transpose()?,
                stale,
                favorite,
            })
        })
        .collect()
    }

    /// Bounded local search over indexed metadata and the original locator.
    /// Lyrics and transliteration are intentionally absent until their own
    /// persistent index is built.
    pub fn search(
        &self,
        source: &str,
        query: &str,
        after_id: Option<&str>,
        limit: u32,
    ) -> Result<Vec<MetadataEntry>> {
        if limit == 0 || limit > 256 {
            return Err(Error::InvalidInput);
        }
        let pattern = search_pattern(query)?;
        let mut statement = self.db.prepare(
            r#"SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision,
                m.payload,t.metadata_stale,EXISTS(SELECT 1 FROM favorite_assets f WHERE f.asset_id=a.id)
             FROM assets a JOIN tracks t ON t.asset_id=a.id
             LEFT JOIN track_metadata m ON m.asset_id=a.id
             WHERE a.source_id=?1 AND a.id>?2 AND (
                baka_search_fold(a.locator) LIKE ?3 ESCAPE '\'
                OR baka_search_fold(COALESCE(m.search_text,'')) LIKE ?3 ESCAPE '\'
             )
             ORDER BY a.id LIMIT ?4"#,
        )?;
        let rows = statement.query_map(
            params![source, after_id.unwrap_or(""), pattern, limit],
            |r| {
                Ok((
                    row_asset(r)?,
                    r.get::<_, Option<String>>(8)?,
                    r.get::<_, bool>(9)?,
                    r.get::<_, bool>(10)?,
                ))
            },
        )?;
        rows.map(|row| {
            let (asset, payload, stale, favorite) = row?;
            Ok(MetadataEntry {
                asset,
                metadata: payload.map(|p| serde_json::from_str(&p)).transpose()?,
                stale,
                favorite,
            })
        })
        .collect()
    }
}

fn searchable_text(metadata: &Metadata) -> String {
    metadata
        .title
        .iter()
        .chain(metadata.artists.iter())
        .chain(metadata.album.iter())
        .chain(metadata.album_artists.iter())
        .chain(metadata.file_name.iter())
        .map(|value| baka_core::search_text::fold(value))
        .collect::<Vec<_>>()
        .join("\n")
}

pub(super) fn search_pattern(query: &str) -> Result<String> {
    let query = query.trim();
    if query.is_empty() || query.chars().count() > 256 {
        return Err(Error::InvalidInput);
    }
    let mut pattern = String::from("%");
    for ch in baka_core::search_text::fold(query).chars() {
        if matches!(ch, '\\' | '%' | '_') {
            pattern.push('\\');
        }
        pattern.push(ch);
    }
    pattern.push('%');
    Ok(pattern)
}

#[cfg(test)]
mod quality_tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn legacy_quality_migration_preserves_metadata_and_is_transactional_and_idempotent() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("library.db");
        let mut library = Library::open(&path).unwrap();
        let source = library.create_source().unwrap();
        let generation = library.start_scan(&source).unwrap();
        let fixtures = [
            (Some(128), "standard", Some("LQ")),
            (Some(192), "standard", Some("MQ")),
            (Some(256), "standard", Some("MQ")),
            (Some(320), "standard", Some("HQ")),
            (None, "standard", None),
            (Some(128), "SQ", Some("SQ")),
            (Some(128), "HR", Some("HR")),
            (Some(320), "HQ", Some("HQ")),
        ];
        library
            .commit_batch(
                &source,
                generation,
                0,
                (0..fixtures.len())
                    .map(|i| Observation {
                        locator: format!("missing-original-{i}.mp3"),
                        size: 42,
                        modified_ms: Some(100),
                    })
                    .collect(),
                true,
            )
            .unwrap();
        let assets = library.page(&source, None, 256).unwrap();
        let mut originals = Vec::new();
        for (asset, (bitrate, quality, expected)) in assets.iter().zip(fixtures) {
            let payload = json!({"status":"parsed","title":"Preserved title","artists":["Artist"],
                "album":"Album","sampleRate":44100,"channels":2,"bitrateKbps":bitrate,"quality":quality});
            library.store_metadata(asset, generation, &payload).unwrap();
            // Compatibility writes are immediately current, even without reopen.
            assert_eq!(
                library.track_details(&asset.id).unwrap()["metadata"]["quality"],
                json!(expected)
            );
            // Simulate the exact durable payload written by the previous version.
            library
                .db
                .execute(
                    "UPDATE track_metadata SET payload=?2 WHERE asset_id=?1",
                    params![asset.id, serde_json::to_string(&payload).unwrap()],
                )
                .unwrap();
            originals.push(payload);
        }
        library.db.pragma_update(None, "user_version", 14).unwrap();
        library
            .db
            .execute_batch(
                "CREATE TRIGGER refuse_quality_upgrade BEFORE UPDATE ON tracks
            BEGIN SELECT RAISE(ABORT, 'held upgrade'); END;",
            )
            .unwrap();
        drop(library);
        assert!(Library::open(&path).is_err());
        let database = Connection::open(&path).unwrap();
        assert_eq!(
            database
                .pragma_query_value::<i64, _>(None, "user_version", |row| row.get(0))
                .unwrap(),
            14
        );
        for (asset, original) in assets.iter().zip(&originals) {
            let payload: String = database
                .query_row(
                    "SELECT payload FROM track_metadata WHERE asset_id=?1",
                    [&asset.id],
                    |row| row.get(0),
                )
                .unwrap();
            assert_eq!(serde_json::from_str::<Value>(&payload).unwrap(), *original);
        }
        database
            .execute_batch("DROP TRIGGER refuse_quality_upgrade")
            .unwrap();
        drop(database);
        let library = Library::open(&path).unwrap();
        for ((asset, mut original), (_, old_quality, expected)) in
            assets.iter().zip(originals).zip(fixtures)
        {
            original["quality"] = json!(expected);
            let details = library.track_details(&asset.id).unwrap();
            assert_eq!(details["metadata"], original);
            let current = library.asset(&asset.id).unwrap();
            assert_eq!(current.track_id, asset.track_id);
            assert_eq!(current.observed, asset.observed);
            assert_eq!(
                current.metadata_revision,
                if old_quality == "standard" { 2 } else { 1 }
            );
        }
        let before = serde_json::to_value(
            library
                .metadata_by_ids(&assets.iter().map(|a| a.id.clone()).collect::<Vec<_>>())
                .unwrap(),
        )
        .unwrap();
        drop(library);
        let library = Library::open(&path).unwrap();
        let after = serde_json::to_value(
            library
                .metadata_by_ids(&assets.iter().map(|a| a.id.clone()).collect::<Vec<_>>())
                .unwrap(),
        )
        .unwrap();
        assert_eq!(before, after);
    }
}
