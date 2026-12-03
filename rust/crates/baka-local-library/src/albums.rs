//! Indexed album candidates and bounded projections; not permanent album identities.
use super::*;
use baka_core::local_album::{AlbumCandidate, AlbumContext, candidate};
use serde::{Deserialize, Serialize};

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AlbumCandidateEntry {
    pub entry: MetadataEntry,
    pub candidate: AlbumCandidate,
}

#[derive(Default, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Tags {
    album: Option<String>,
    #[serde(default)]
    album_artists: Vec<String>,
    release_date: Option<String>,
}

/// Reusable native policy for migration, scans and metadata transactions.
fn build_candidate(
    db: &Connection,
    source: &str,
    asset: &str,
    payload: Option<&serde_json::Value>,
) -> Result<AlbumCandidate> {
    let tags = payload
        .map(|value| serde_json::from_value::<Tags>(value.clone()))
        .transpose()?
        .unwrap_or_default();
    // Only committed directory evidence is trusted. Never infer a parent
    // from a URI or use a track artist as an album artist.
    let directory_id = db
        .query_row(
            "SELECT directory_id FROM asset_directories WHERE source_id=?1 AND asset_id=?2",
            params![source, asset],
            |r| r.get(0),
        )
        .optional()?;
    candidate(&AlbumContext {
        source_id: source.to_owned(),
        asset_id: asset.to_owned(),
        directory_id,
        album: tags.album,
        album_artists: tags.album_artists,
        edition: None,
        release_date: tags.release_date,
    })
    .map_err(|_| Error::InvalidInput)
}

pub(super) fn index_asset(
    db: &Connection,
    source: &str,
    asset: &str,
    payload: Option<&serde_json::Value>,
) -> Result<()> {
    let key = serde_json::to_string(&build_candidate(db, source, asset, payload)?)?;
    db.execute("INSERT INTO album_memberships(asset_id,source_id,candidate_key) VALUES(?1,?2,?3)
        ON CONFLICT(asset_id) DO UPDATE SET candidate_key=excluded.candidate_key,source_id=excluded.source_id",
        params![asset, source, key])?;
    Ok(())
}

pub(super) fn index_current_asset(db: &Connection, source: &str, asset: &str) -> Result<()> {
    let payload: Option<String> = db.query_row(
        "SELECT m.payload FROM assets a LEFT JOIN track_metadata m ON m.asset_id=a.id
         WHERE a.source_id=?1 AND a.id=?2",
        params![source, asset],
        |r| r.get(0),
    )?;
    let payload = payload
        .map(|value| serde_json::from_str(&value))
        .transpose()?;
    index_asset(db, source, asset, payload.as_ref())
}

/// Create the v8 index; backfill after the directory table exists in this upgrade.
pub(super) fn migrate(db: &Connection) -> Result<()> {
    db.execute_batch(include_str!("migration_v8.sql"))?;
    Ok(())
}

/// Rebuild after directory evidence exists, inside the schema migration transaction.
/// Bounded pages preserve original identities and do not access media files.
pub(super) fn reindex(db: &Connection) -> Result<()> {
    let mut cursor = String::new();
    loop {
        let mut stmt = db.prepare(
            "SELECT a.id,a.source_id,m.payload FROM assets a
            LEFT JOIN track_metadata m ON m.asset_id=a.id WHERE a.id>?1 ORDER BY a.id LIMIT 128",
        )?;
        let rows = stmt
            .query_map([&cursor], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, Option<String>>(2)?,
                ))
            })?
            .collect::<std::result::Result<Vec<_>, _>>()?;
        if rows.is_empty() {
            break;
        }
        for (asset, source, payload) in rows {
            let payload = payload.map(|p| serde_json::from_str(&p)).transpose()?;
            index_asset(db, &source, &asset, payload.as_ref())?;
            cursor = asset;
        }
    }
    Ok(())
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AlbumGroup {
    /// Opaque keyset cursor, not a persistent album ID or display label.
    pub key: String,
    pub candidate: AlbumCandidate,
    pub track_count: u64,
    pub display_album: Option<String>,
    pub display_album_artists: Vec<String>,
}

impl Library {
    /// Capture the complete exact category in one bounded read transaction.
    pub fn album_playback(&self, source: &str, key: &str) -> Result<serde_json::Value> {
        let tx = self.db.unchecked_transaction()?;
        let available = self.source(source)?.availability == "available";
        let mut tracks = Vec::new();
        let mut skipped = 0;
        let mut count = 0;
        let mut bytes = 0;
        let mut cursor: Option<String> = None;
        loop {
            let page = self.album_group_tracks(source, key, cursor.as_deref(), 256)?;
            if page.is_empty() {
                break;
            }
            count += page.len();
            if count > 10_000 {
                return Err(Error::AlbumTooLarge);
            }
            for entry in page {
                cursor = Some(entry.asset.id.clone());
                if !available || !entry.asset.available {
                    skipped += 1;
                    continue;
                }
                bytes += serde_json::to_vec(&entry)?.len();
                if bytes > 8 * 1024 * 1024 {
                    return Err(Error::AlbumTooLarge);
                }
                tracks.push(entry);
            }
        }
        // Missing numbers sort after known numbers; never infer disc 1.
        tracks.sort_by(|a, b| {
            let number = |entry: &MetadataEntry, field: &str| {
                entry
                    .metadata
                    .as_ref()
                    .and_then(|m| m.get(field))
                    .and_then(|v| v.as_u64())
                    .filter(|n| *n > 0)
                    .unwrap_or(u64::MAX)
            };
            (
                number(a, "discNumber"),
                number(a, "trackNumber"),
                &a.asset.id,
            )
                .cmp(&(
                    number(b, "discNumber"),
                    number(b, "trackNumber"),
                    &b.asset.id,
                ))
        });
        tx.commit()?;
        Ok(serde_json::json!({"tracks": tracks, "skipped": skipped}))
    }

    /// Indexed grouped candidates including missing/offline assets; no JSON scan.
    pub fn album_groups_page(
        &self,
        source: &str,
        after_key: Option<&str>,
        limit: u32,
    ) -> Result<Vec<AlbumGroup>> {
        if limit == 0 || limit > 256 {
            return Err(Error::InvalidInput);
        }
        let mut stmt = self.db.prepare(
            "SELECT g.candidate_key,g.track_count,m.payload FROM (
                SELECT candidate_key,COUNT(*) AS track_count,MIN(asset_id) AS representative
                FROM album_memberships WHERE source_id=?1 AND candidate_key>?2 COLLATE BINARY
                GROUP BY candidate_key ORDER BY candidate_key LIMIT ?3
             ) g LEFT JOIN track_metadata m ON m.asset_id=g.representative
             ORDER BY g.candidate_key",
        )?;
        let rows = stmt.query_map(params![source, after_key.unwrap_or(""), limit], |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, i64>(1)?,
                r.get::<_, Option<String>>(2)?,
            ))
        })?;
        rows.map(|r| {
            let (key, count, payload) = r?;
            let tags = payload
                .map(|p| serde_json::from_str::<Tags>(&p))
                .transpose()?
                .unwrap_or_default();
            Ok(AlbumGroup {
                candidate: serde_json::from_str(&key)?,
                key,
                track_count: count as u64,
                display_album: tags.album,
                display_album_artists: tags.album_artists,
            })
        })
        .collect()
    }

    /// Exact opaque candidate key, asset-ID order (not album playback order).
    pub fn album_group_tracks(
        &self,
        source: &str,
        key: &str,
        after_id: Option<&str>,
        limit: u32,
    ) -> Result<Vec<MetadataEntry>> {
        if key.is_empty() || limit == 0 || limit > 256 {
            return Err(Error::InvalidInput);
        }
        let mut stmt = self.db.prepare(
            "SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision,
                m.payload,t.metadata_stale,EXISTS(SELECT 1 FROM favorite_assets f WHERE f.asset_id=a.id)
             FROM album_memberships am JOIN assets a ON a.id=am.asset_id
             JOIN tracks t ON t.asset_id=a.id LEFT JOIN track_metadata m ON m.asset_id=a.id
             WHERE am.source_id=?1 AND am.candidate_key=?2 COLLATE BINARY AND am.asset_id>?3
             ORDER BY am.asset_id LIMIT ?4")?;
        let rows = stmt.query_map(params![source, key, after_id.unwrap_or(""), limit], |r| {
            Ok((
                row_asset(r)?,
                r.get::<_, Option<String>>(8)?,
                r.get::<_, bool>(9)?,
                r.get::<_, bool>(10)?,
            ))
        })?;
        rows.map(|r| {
            let (asset, payload, stale, favorite) = r?;
            Ok(MetadataEntry {
                asset,
                metadata: payload.map(|p| serde_json::from_str(&p)).transpose()?,
                stale,
                favorite,
            })
        })
        .collect()
    }

    /// Asset ID keyset; includes missing, stale and never-parsed assets.
    /// No filesystem I/O, scan mutation, persistent album ID or whole-library grouping.
    pub fn album_candidates_page(
        &self,
        source: &str,
        after_id: Option<&str>,
        limit: u32,
    ) -> Result<Vec<AlbumCandidateEntry>> {
        self.metadata_page(source, after_id, limit)?
            .into_iter()
            .map(|entry| {
                let candidate = build_candidate(
                    &self.db,
                    &entry.asset.source_id,
                    &entry.asset.id,
                    entry.metadata.as_ref(),
                )?;
                Ok(AlbumCandidateEntry { entry, candidate })
            })
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn playback_crosses_pages_sorts_numbers_and_recovers_after_budget_failure() {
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
                        locator: format!("{}.flac", batch * 100 + i),
                        size: 1,
                        modified_ms: Some(1),
                    })
                    .collect(),
                batch == 2,
            )
            .unwrap();
        }
        let mut cursor = None;
        let mut assets = Vec::new();
        loop {
            let page = lib.page(&source, cursor.as_deref(), 256).unwrap();
            if page.is_empty() {
                break;
            }
            cursor = Some(page.last().unwrap().id.clone());
            assets.extend(page);
        }
        for (i, asset) in assets.iter().enumerate() {
            let payload = serde_json::json!({"status":"parsed","artists":[],"album":"Album",
                "albumArtists":["Various"], "discNumber": if i < 298 { Some(if i % 2 == 0 {2} else {1}) } else {None},
                "trackNumber": if i == 297 {None} else {Some((300-i) as u32)}});
            lib.store_metadata(asset, generation, &payload).unwrap();
        }
        let key = lib
            .album_groups_page(&source, None, 1)
            .unwrap()
            .remove(0)
            .key;
        let snapshot = lib.album_playback(&source, &key).unwrap();
        let tracks = snapshot["tracks"].as_array().unwrap();
        assert_eq!(tracks.len(), 300);
        assert_eq!(tracks[0]["asset"]["id"], assets[295].id);
        assert_eq!(tracks[148]["asset"]["id"], assets[297].id); // unknown track last in disc 1
        assert_eq!(tracks[149]["asset"]["id"], assets[296].id);
        assert_eq!(tracks[298]["asset"]["id"], assets[299].id); // unknown disc last
        assert_eq!(tracks[299]["asset"]["id"], assets[298].id);
        let huge = serde_json::json!({"title":"x".repeat(30_000)}).to_string();
        lib.db
            .execute("UPDATE track_metadata SET payload=?1", [huge])
            .unwrap();
        assert!(matches!(
            lib.album_playback(&source, &key),
            Err(Error::AlbumTooLarge)
        ));
        lib.set_source_availability(&source, generation, "offline")
            .unwrap();
        let offline = lib.album_playback(&source, &key).unwrap();
        assert_eq!(offline["skipped"], 300);
        assert!(offline["tracks"].as_array().unwrap().is_empty());
        assert_eq!(snapshot["tracks"].as_array().unwrap().len(), 300);
        assert!(lib.album_playback(&source, "").is_err());
    }

    #[test]
    fn migration_backfills_multiple_pages_and_rolls_back_on_bad_payload() {
        for corrupt in [false, true] {
            let dir = tempfile::tempdir().unwrap();
            let path = dir.path().join("library.db");
            let mut lib = Library::open(&path).unwrap();
            let source = lib.create_source().unwrap();
            let generation = lib.start_scan(&source).unwrap();
            lib.commit_batch(
                &source,
                generation,
                0,
                (0..140)
                    .map(|i| Observation {
                        locator: format!("{i}.flac"),
                        size: 1,
                        modified_ms: Some(1),
                    })
                    .collect(),
                true,
            )
            .unwrap();
            let payload =
                serde_json::json!({"album":"Compilation","albumArtists":["Various"]}).to_string();
            lib.db
                .execute(
                    "INSERT INTO track_metadata(asset_id,payload) SELECT id,?1 FROM assets",
                    [payload],
                )
                .unwrap();
            lib.db
                .execute_batch("DROP INDEX playlists_library_order; ALTER TABLE playlists DROP COLUMN library_position; DROP VIEW favorite_assets; DROP VIEW visible_assets; DROP VIEW original_members; DROP TABLE original_assets; DROP TABLE directory_roots; DROP TABLE asset_directories; DROP TABLE album_memberships; PRAGMA user_version=7;")
                .unwrap();
            if corrupt {
                lib.db.execute("UPDATE track_metadata SET payload='null' WHERE asset_id=(SELECT MAX(id) FROM assets)", []).unwrap();
            }
            drop(lib);
            if corrupt {
                assert!(Library::open(&path).is_err());
                let db = Connection::open(&path).unwrap();
                assert_eq!(
                    db.pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
                        .unwrap(),
                    7
                );
                assert!(db.prepare("SELECT * FROM album_memberships").is_err());
                assert_eq!(
                    db.query_row::<i64, _, _>("SELECT COUNT(*) FROM assets", [], |r| r.get(0))
                        .unwrap(),
                    140
                );
            } else {
                let lib = Library::open(&path).unwrap();
                let groups = lib.album_groups_page(&source, None, 1).unwrap();
                assert_eq!(groups.len(), 1);
                assert_eq!(groups[0].track_count, 140);
                assert!(
                    lib.album_groups_page(&source, Some(&groups[0].key), 1)
                        .unwrap()
                        .is_empty()
                );
                drop(lib);
                assert_eq!(
                    Library::open(&path)
                        .unwrap()
                        .album_groups_page(&source, None, 1)
                        .unwrap()[0]
                        .track_count,
                    140
                );
            }
        }
    }

    #[test]
    fn index_failure_rolls_back_metadata_and_recovers_then_cascades() {
        let dir = tempfile::tempdir().unwrap();
        let mut lib = Library::open(dir.path().join("library.db")).unwrap();
        let source = lib.create_source().unwrap();
        let generation = lib.start_scan(&source).unwrap();
        lib.commit_batch(
            &source,
            generation,
            0,
            vec![Observation {
                locator: "a.flac".into(),
                size: 1,
                modified_ms: Some(1),
            }],
            true,
        )
        .unwrap();
        let before = lib.metadata_page(&source, None, 1).unwrap().remove(0);
        let fallback = lib.album_groups_page(&source, None, 1).unwrap().remove(0);
        lib.db.execute_batch("CREATE TRIGGER deny_album BEFORE UPDATE ON album_memberships BEGIN SELECT RAISE(ABORT,'fixture'); END;").unwrap();
        let payload = serde_json::json!({"status":"parsed","artists":["Guest"],"album":"Album","albumArtists":["Various"]});
        assert!(
            lib.store_metadata(&before.asset, generation, &payload)
                .is_err()
        );
        let unchanged = lib.metadata_page(&source, None, 1).unwrap().remove(0);
        assert_eq!(unchanged.asset, before.asset);
        assert!(unchanged.metadata.is_none());
        assert_eq!(
            lib.album_groups_page(&source, None, 1).unwrap()[0].key,
            fallback.key
        );
        lib.db.execute_batch("DROP TRIGGER deny_album;").unwrap();
        assert!(
            lib.store_metadata(&before.asset, generation, &payload)
                .unwrap()
        );
        assert_ne!(
            lib.album_groups_page(&source, None, 1).unwrap()[0].key,
            fallback.key
        );
        assert!(lib.album_groups_page(&source, None, 0).is_err());
        assert!(lib.album_groups_page(&source, None, 257).is_err());
        lib.db
            .execute("DELETE FROM tracks WHERE asset_id=?1", [&before.asset.id])
            .unwrap();
        lib.db
            .execute("DELETE FROM assets WHERE id=?1", [&before.asset.id])
            .unwrap();
        assert!(lib.album_groups_page(&source, None, 1).unwrap().is_empty());
    }

    #[test]
    fn persisted_candidates_page_preserves_identity_and_tracks_tag_edits() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("library.db");
        let mut lib = Library::open(&path).unwrap();
        let source = lib.create_source().unwrap();
        let generation = lib.start_scan(&source).unwrap();
        lib.commit_batch(
            &source,
            generation,
            0,
            (0..3)
                .map(|i| Observation {
                    locator: format!("content://provider/shared%2Ftrack{i}"),
                    size: 42,
                    modified_ms: Some(100),
                })
                .collect(),
            true,
        )
        .unwrap();
        let assets = lib.page(&source, None, 3).unwrap();
        let payload = serde_json::json!({"status":"parsed","artists":["Guest"],
            "album":" Compilation ","albumArtists":["Various Artists"],
            "releaseDate":"2026","discNumber":1});
        for asset in &assets[..2] {
            assert!(lib.store_metadata(asset, generation, &payload).unwrap());
        }
        lib.set_favorite(&assets[0].track_id, &assets[0].id, true)
            .unwrap();
        let page = lib.album_candidates_page(&source, None, 2).unwrap();
        assert_eq!(page[0].candidate, page[1].candidate);
        let key = serde_json::to_string(&page[0].candidate).unwrap();
        let members = lib.album_group_tracks(&source, &key, None, 1).unwrap();
        assert_eq!(members[0].asset.id, assets[0].id);
        assert!(members[0].favorite);
        let second = lib
            .album_group_tracks(&source, &key, Some(&members[0].asset.id), 1)
            .unwrap();
        assert_eq!(second[0].asset.id, assets[1].id);
        assert!(
            lib.album_group_tracks(&source, &key, Some(&second[0].asset.id), 1)
                .unwrap()
                .is_empty()
        );
        assert!(
            lib.album_group_tracks("other", &key, None, 1)
                .unwrap()
                .is_empty()
        );
        assert!(
            lib.album_group_tracks(&source, &format!("{key}extra"), None, 1)
                .unwrap()
                .is_empty()
        );
        assert!(lib.album_group_tracks(&source, "", None, 1).is_err());
        assert!(lib.album_group_tracks(&source, &key, None, 0).is_err());
        assert!(lib.album_group_tracks(&source, &key, None, 257).is_err());
        let first_group = lib.album_groups_page(&source, None, 1).unwrap();
        let next_group = lib
            .album_groups_page(&source, Some(&first_group[0].key), 1)
            .unwrap();
        assert_eq!(first_group.len(), 1);
        let all_groups = lib.album_groups_page(&source, None, 10).unwrap();
        let tagged = all_groups.iter().find(|g| g.track_count == 2).unwrap();
        assert_eq!(tagged.display_album.as_deref(), Some(" Compilation "));
        assert_eq!(tagged.display_album_artists, vec!["Various Artists"]);
        let unknown = all_groups.iter().find(|g| g.track_count == 1).unwrap();
        assert!(unknown.display_album.is_none());
        assert!(unknown.display_album_artists.is_empty());
        assert_eq!(next_group.len(), 1);
        assert_eq!(first_group[0].track_count + next_group[0].track_count, 3);
        assert!(lib.album_groups_page("other", None, 1).unwrap().is_empty());
        assert!(page[0].entry.favorite);
        assert!(!page[0].entry.stale);
        assert_eq!(page[0].entry.asset.track_id, assets[0].track_id);
        let next = lib
            .album_candidates_page(&source, Some(&page[1].entry.asset.id), 2)
            .unwrap();
        assert_eq!(next.len(), 1);
        assert!(next[0].entry.stale);
        assert!(
            matches!(&next[0].candidate, AlbumCandidate::Asset { asset_id, .. } if asset_id == &assets[2].id)
        );
        let mut changed = payload.clone();
        changed["releaseDate"] = serde_json::json!("2027");
        assert!(
            lib.store_metadata(&page[1].entry.asset, generation, &changed)
                .unwrap()
        );
        lib.set_source_availability(&source, generation, "offline")
            .unwrap();
        drop(lib);
        let lib = Library::open(&path).unwrap();
        let page = lib.album_candidates_page(&source, None, 3).unwrap();
        assert_ne!(page[0].candidate, page[1].candidate);
        assert_eq!(
            lib.album_group_tracks(&source, &key, None, 10)
                .unwrap()
                .len(),
            1
        );
        let fallback_key = serde_json::to_string(&page[2].candidate).unwrap();
        let unparsed = lib
            .album_group_tracks(&source, &fallback_key, None, 1)
            .unwrap();
        assert!(unparsed[0].metadata.is_none());
        assert!(unparsed[0].stale);
        assert_eq!(lib.album_groups_page(&source, None, 10).unwrap().len(), 3);
        assert!(page[0].entry.favorite);
        assert_eq!(page.len(), 3);
        assert!(lib.album_candidates_page(&source, None, 0).is_err());
        assert!(lib.album_candidates_page(&source, None, 257).is_err());
        assert!(
            lib.album_candidates_page("other", None, 3)
                .unwrap()
                .is_empty()
        );
    }
    fn observations(names: &[&str]) -> Vec<Observation> {
        names
            .iter()
            .map(|name| Observation {
                locator: (*name).into(),
                size: 42,
                modified_ms: Some(100),
            })
            .collect()
    }
    fn locations(names: &[&str], parents: &[&str]) -> Vec<directory::DirectoryLocation> {
        names
            .iter()
            .zip(parents)
            .map(|(name, parent)| directory::DirectoryLocation {
                locator: (*name).into(),
                directory_id: (*parent).into(),
                relative_directory: (*parent).into(),
            })
            .collect()
    }
    #[test]
    fn directory_candidates_group_missing_album_artists_without_merging_sources_or_folders() {
        let dir = tempfile::tempdir().unwrap();
        let mut lib = Library::open(dir.path().join("library.db")).unwrap();
        let source = lib.create_source().unwrap();
        let generation = lib.start_scan(&source).unwrap();
        let names = ["one", "two", "elsewhere", "different-album", "unknown"];
        let parents = ["disc-one", "disc-one", "disc-two", "disc-one", "disc-three"];
        lib.commit_directory_batch(
            &source,
            generation,
            0,
            observations(&names),
            true,
            &locations(&names, &parents),
        )
        .unwrap();
        // Before any tags, the known folder provides a bounded candidate rather
        // than a library-wide Unknown Album or separate assets in that folder.
        assert_eq!(lib.album_groups_page(&source, None, 10).unwrap().len(), 3);
        let assets = lib.page(&source, None, 10).unwrap();
        for asset in &assets {
            if asset.observed.locator == "unknown" {
                continue;
            }
            let album = if asset.observed.locator == "different-album" {
                "Other Album"
            } else {
                "Original Album"
            };
            lib.store_metadata(
                asset,
                generation,
                &serde_json::json!({"status":"parsed","album":album,
                "artists":[asset.observed.locator],"albumArtists":[]}),
            )
            .unwrap();
        }
        let groups = lib.album_groups_page(&source, None, 10).unwrap();
        assert_eq!(groups.len(), 4);
        let combined = groups.iter().find(|group| group.track_count == 2).unwrap();
        assert!(
            matches!(&combined.candidate, AlbumCandidate::Directory { directory_id, .. } if directory_id == "disc-one")
        );
        assert!(combined.display_album_artists.is_empty());
        assert_eq!(combined.display_album.as_deref(), Some("Original Album"));
        let members = lib
            .album_group_tracks(&source, &combined.key, None, 10)
            .unwrap();
        assert_eq!(members.len(), 2);
        let candidates = lib.album_candidates_page(&source, None, 10).unwrap();
        for member in &members {
            let candidate = candidates
                .iter()
                .find(|entry| entry.entry.asset.id == member.asset.id)
                .unwrap();
            assert_eq!(candidate.candidate, combined.candidate);
        }
        let other = lib.create_source().unwrap();
        let epoch = lib.start_scan(&other).unwrap();
        lib.commit_directory_batch(
            &other,
            epoch,
            0,
            observations(&["one"]),
            true,
            &locations(&["one"], &["disc-one"]),
        )
        .unwrap();
        let other_asset = lib.page(&other, None, 1).unwrap().remove(0);
        lib.store_metadata(
            &other_asset,
            epoch,
            &serde_json::json!({"status":"parsed","album":"Original Album","artists":[]}),
        )
        .unwrap();
        let group = lib.album_groups_page(&other, None, 1).unwrap().remove(0);
        assert_ne!(group.key, combined.key);
        // Known tags remain free to group across discs; track artists never
        // become album artists when those album tags are absent.
        for asset in lib.page(&source, None, 10).unwrap() {
            if matches!(asset.observed.locator.as_str(), "one" | "two" | "elsewhere") {
                lib.store_metadata(&asset,generation,&serde_json::json!({"status":"parsed",
                    "album":"Compilation","albumArtists":["Various"],"artists":[asset.observed.locator]})).unwrap();
            }
        }
        let tagged = lib
            .album_groups_page(&source, None, 10)
            .unwrap()
            .into_iter()
            .find(|group| group.display_album.as_deref() == Some("Compilation"))
            .unwrap();
        assert_eq!(tagged.track_count, 3);
        assert!(matches!(tagged.candidate, AlbumCandidate::Tagged { .. }));
    }
    #[test]
    fn late_directory_evidence_reindexes_unchanged_tags_atomically() {
        let dir = tempfile::tempdir().unwrap();
        let mut lib = Library::open(dir.path().join("library.db")).unwrap();
        let source = lib.create_source().unwrap();
        let generation = lib.start_scan(&source).unwrap();
        let names = ["one", "two"];
        lib.commit_batch(&source, generation, 0, observations(&names), true)
            .unwrap();
        for asset in lib.page(&source, None, 10).unwrap() {
            lib.store_metadata(
                &asset,
                generation,
                &serde_json::json!({"status":"parsed","album":"Album","artists":[]}),
            )
            .unwrap();
        }
        let before = lib.page(&source, None, 10).unwrap();
        let epoch = lib.start_scan(&source).unwrap();
        lib.db.execute_batch("CREATE TRIGGER deny_candidate BEFORE UPDATE ON album_memberships BEGIN SELECT RAISE(ABORT,'fixture'); END;").unwrap();
        assert!(
            lib.commit_directory_batch(
                &source,
                epoch,
                0,
                observations(&names),
                true,
                &locations(&names, &["disc", "disc"])
            )
            .is_err()
        );
        assert_eq!(lib.progress(&source).unwrap().next_sequence, 0);
        assert_eq!(
            lib.db
                .query_row::<i64, _, _>("SELECT COUNT(*) FROM asset_directories", [], |r| r.get(0))
                .unwrap(),
            0
        );
        assert_eq!(lib.album_groups_page(&source, None, 10).unwrap().len(), 2);
        lib.db
            .execute_batch("DROP TRIGGER deny_candidate;")
            .unwrap();
        lib.commit_directory_batch(
            &source,
            epoch,
            0,
            observations(&names),
            true,
            &locations(&names, &["disc", "disc"]),
        )
        .unwrap();
        assert_eq!(lib.page(&source, None, 10).unwrap(), before);
        assert_eq!(
            lib.album_groups_page(&source, None, 10).unwrap()[0].track_count,
            2
        );
        assert_eq!(
            lib.commit_directory_batch(
                &source,
                epoch,
                0,
                observations(&names),
                true,
                &locations(&names, &["disc", "disc"])
            )
            .unwrap(),
            Commit::Replayed
        );
        let next = lib.start_scan(&source).unwrap();
        lib.commit_directory_batch(
            &source,
            next,
            0,
            observations(&names),
            true,
            &locations(&names, &["corrected-disc", "disc"]),
        )
        .unwrap();
        assert_eq!(lib.page(&source, None, 10).unwrap(), before);
        assert_eq!(lib.album_groups_page(&source, None, 10).unwrap().len(), 2);
    }
    #[test]
    fn v9_directory_candidate_migration_crosses_pages_and_preserves_offline_collections() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("library.db");
        let mut lib = Library::open(&path).unwrap();
        let source = lib.create_source().unwrap();
        let generation = lib.start_scan(&source).unwrap();
        let names: Vec<String> = (0..140).map(|i| format!("original-{i}")).collect();
        let names: Vec<&str> = names.iter().map(String::as_str).collect();
        lib.commit_directory_batch(
            &source,
            generation,
            0,
            observations(&names),
            true,
            &locations(&names, &vec!["disc"; 140]),
        )
        .unwrap();
        for asset in lib.page(&source, None, 256).unwrap() {
            lib.store_metadata(
                &asset,
                generation,
                &serde_json::json!({"status":"parsed","album":"Album","artists":[]}),
            )
            .unwrap();
            // Simulate v9's asset fallback despite existing directory evidence.
            lib.db
                .execute(
                    "UPDATE album_memberships SET candidate_key=?1 WHERE asset_id=?2",
                    params![
                        serde_json::to_string(&AlbumCandidate::Asset {
                            source_id: source.clone(),
                            asset_id: asset.id.clone()
                        })
                        .unwrap(),
                        asset.id
                    ],
                )
                .unwrap();
        }
        let before = lib.page(&source, None, 256).unwrap();
        lib.set_favorite(&before[0].track_id, &before[0].id, true)
            .unwrap();
        let playlist = lib.create_playlist("Keep these").unwrap();
        lib.set_playlist_track(&playlist.id, &before[0].track_id, &before[0].id, true)
            .unwrap();
        lib.set_playlist_track(&playlist.id, &before[1].track_id, &before[1].id, true)
            .unwrap();
        lib.set_source_availability(&source, generation, "offline")
            .unwrap();
        // Fail after earlier keyset pages have been rebuilt: the whole migration
        // must roll back, including its version, not leave a partially merged UI.
        lib.db.execute_batch("DROP INDEX playlists_library_order; ALTER TABLE playlists DROP COLUMN library_position; DROP VIEW favorite_assets; DROP VIEW visible_assets; DROP VIEW original_members; DROP TABLE original_assets; DROP TABLE directory_roots;").unwrap();
        lib.db.pragma_update(None, "user_version", 9).unwrap();
        lib.db.execute_batch("CREATE TRIGGER deny_last BEFORE UPDATE ON album_memberships WHEN NEW.asset_id=(SELECT MAX(id) FROM assets) BEGIN SELECT RAISE(ABORT,'fixture'); END;").unwrap();
        drop(lib);
        assert!(Library::open(&path).is_err());
        let db = Connection::open(&path).unwrap();
        assert_eq!(
            db.pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
                .unwrap(),
            9
        );
        assert_eq!(
            db.query_row::<i64, _, _>(
                "SELECT COUNT(DISTINCT candidate_key) FROM album_memberships",
                [],
                |r| r.get(0)
            )
            .unwrap(),
            140
        );
        db.execute_batch("DROP TRIGGER deny_last;").unwrap();
        drop(db);
        let lib = Library::open(&path).unwrap();
        assert_eq!(
            lib.db
                .pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
                .unwrap(),
            15
        );
        assert_eq!(lib.page(&source, None, 256).unwrap(), before);
        let groups = lib.album_groups_page(&source, None, 10).unwrap();
        assert_eq!(groups.len(), 1);
        assert_eq!(groups[0].track_count, 140);
        assert!(
            lib.album_group_tracks(&source, &groups[0].key, None, 1)
                .unwrap()[0]
                .favorite
        );
        let entries = lib.playlist_page(&playlist.id, 0, 10).unwrap();
        assert_eq!(entries[0].entry.asset, before[0]);
        assert_eq!(entries[1].entry.asset, before[1]);
        assert_eq!(entries[0].source_availability, "offline");
        assert_eq!(entries[0].position, "1");
        assert_eq!(entries[1].position, "2");
        drop(lib);
        let lib = Library::open(&path).unwrap();
        assert_eq!(
            lib.album_groups_page(&source, None, 10).unwrap()[0].key,
            groups[0].key
        );
    }
    #[test]
    fn unknown_uri_parents_remain_asset_candidates_after_upgrade() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("library.db");
        let mut lib = Library::open(&path).unwrap();
        let source = lib.create_source().unwrap();
        let generation = lib.start_scan(&source).unwrap();
        let names = [
            "content://provider/same%2Fone",
            "content://provider/same%2Ftwo",
        ];
        lib.commit_batch(&source, generation, 0, observations(&names), true)
            .unwrap();
        for asset in lib.page(&source, None, 10).unwrap() {
            lib.store_metadata(
                &asset,
                generation,
                &serde_json::json!({"status":"parsed",
                "album":"Same Album","artists":["Same Artist"]}),
            )
            .unwrap();
        }
        lib.db.execute_batch("DROP INDEX playlists_library_order; ALTER TABLE playlists DROP COLUMN library_position; DROP VIEW favorite_assets; DROP VIEW visible_assets; DROP VIEW original_members; DROP TABLE original_assets; DROP TABLE directory_roots;").unwrap();
        lib.db.pragma_update(None, "user_version", 9).unwrap();
        drop(lib);
        let lib = Library::open(&path).unwrap();
        let groups = lib.album_groups_page(&source, None, 10).unwrap();
        assert_eq!(groups.len(), 2);
        assert!(
            groups
                .iter()
                .all(|group| matches!(group.candidate, AlbumCandidate::Asset { .. }))
        );
        assert_eq!(
            lib.db
                .query_row::<i64, _, _>("SELECT COUNT(*) FROM asset_directories", [], |r| r.get(0))
                .unwrap(),
            0
        );
    }
}
