//! Manual collections contain stable local identities, never media copies.
use super::*;
use serde::Serialize;

const MAX_MANAGEMENT_ITEMS: usize = 50_000;

pub(crate) fn migrate_overview_order(tx: &rusqlite::Transaction<'_>) -> Result<()> {
    tx.execute_batch(include_str!("migration_v14.sql"))?;
    let ids = tx
        .prepare("SELECT id FROM playlists ORDER BY id")?
        .query_map([], |row| row.get::<_, String>(0))?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    let mut update = tx.prepare("UPDATE playlists SET library_position=?2 WHERE id=?1")?;
    for (position, id) in ids.iter().enumerate() {
        update.execute(params![id, position as i64])?;
    }
    Ok(())
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Playlist {
    pub id: String,
    pub title: String,
    pub track_count: u32,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaylistEntry {
    #[serde(flatten)]
    pub entry: MetadataEntry,
    pub position: String,
    pub source_availability: String,
}

fn title(value: &str) -> Result<&str> {
    let value = value.trim();
    if value.is_empty() || value.chars().count() > 120 || value.chars().any(char::is_control) {
        return Err(Error::InvalidInput);
    }
    Ok(value)
}

impl Library {
    /// Fixed queue candidate; playback still revalidates each file.
    pub fn playlist_playback(&self, id: &str) -> Result<serde_json::Value> {
        let tx = self.db.unchecked_transaction()?;
        if self.playlist(id)?.track_count > 10_000 {
            return Err(Error::PlaylistTooLarge);
        }
        let mut tracks = Vec::new();
        let mut skipped = 0;
        let mut cursor = 0;
        let mut bytes = 0;
        loop {
            let page = self.playlist_page(id, cursor, 256)?;
            if page.is_empty() {
                break;
            }
            for item in page {
                cursor = item.position.parse().map_err(|_| Error::InvalidInput)?;
                if !item.entry.asset.available || item.source_availability != "available" {
                    skipped += 1;
                    continue;
                }
                bytes += serde_json::to_vec(&item.entry)?.len();
                // Fail the whole request rather than silently truncating a queue.
                if bytes > 8 * 1024 * 1024 {
                    return Err(Error::PlaylistTooLarge);
                }
                tracks.push(item.entry);
            }
        }
        tx.commit()?;
        Ok(serde_json::json!({"tracks": tracks, "skipped": skipped}))
    }

    pub fn create_playlist(&mut self, name: &str) -> Result<Playlist> {
        let name = title(name)?;
        let id = Uuid::new_v4().to_string();
        self.db.execute(
            "INSERT INTO playlists(id,title,library_position) VALUES(?1,?2,(SELECT COALESCE(MIN(library_position),1)-1 FROM playlists))",
            params![id, name],
        )?;
        self.playlist(&id)
    }

    /// Create a manual destination and its first stable identity atomically.
    /// Missing/offline media remains collectable; no file I/O or copies occur.
    pub fn create_playlist_with_track(
        &mut self,
        name: &str,
        track: &str,
        asset: &str,
    ) -> Result<Playlist> {
        let name = title(name)?;
        let id = Uuid::new_v4().to_string();
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let valid: bool = tx.query_row(
            "SELECT EXISTS(SELECT 1 FROM tracks WHERE id=?1 AND asset_id=?2)",
            params![track, asset],
            |row| row.get(0),
        )?;
        if !valid {
            return Err(Error::AssetMissing);
        }
        tx.execute(
            "INSERT INTO playlists(id,title,next_position,library_position) VALUES(?1,?2,2,(SELECT COALESCE(MIN(library_position),1)-1 FROM playlists))",
            params![id, name],
        )?;
        tx.execute(
            "INSERT INTO playlist_entries(playlist_id,track_id,position) VALUES(?1,?2,1)",
            params![id, track],
        )?;
        tx.commit()?;
        Ok(Playlist {
            id,
            title: name.to_owned(),
            track_count: 1,
        })
    }

    pub fn playlist(&self, id: &str) -> Result<Playlist> {
        self.db.query_row(
            "SELECT id,title,(SELECT count(*) FROM playlist_entries e WHERE e.playlist_id=p.id) FROM playlists p WHERE id=?1",
            [id], |r| Ok(Playlist { id: r.get(0)?, title: r.get(1)?, track_count: r.get(2)? }),
        ).optional()?.ok_or(Error::PlaylistMissing)
    }

    pub fn playlists(&self, after_id: Option<&str>, limit: u32) -> Result<Vec<Playlist>> {
        if limit == 0 || limit > 256 {
            return Err(Error::InvalidInput);
        }
        let mut stmt = self.db.prepare("SELECT id,title,(SELECT count(*) FROM playlist_entries e WHERE e.playlist_id=p.id) FROM playlists p WHERE ?1 IS NULL OR (library_position,id)>(SELECT library_position,id FROM playlists WHERE id=?1) ORDER BY library_position,id LIMIT ?2")?;
        Ok(stmt
            .query_map(params![after_id, limit], |r| {
                Ok(Playlist {
                    id: r.get(0)?,
                    title: r.get(1)?,
                    track_count: r.get(2)?,
                })
            })?
            .collect::<std::result::Result<Vec<_>, _>>()?)
    }

    pub fn rename_playlist(&mut self, id: &str, name: &str) -> Result<()> {
        if self.db.execute(
            "UPDATE playlists SET title=?2 WHERE id=?1",
            params![id, title(name)?],
        )? == 0
        {
            return Err(Error::PlaylistMissing);
        }
        Ok(())
    }

    pub fn delete_playlist(&mut self, id: &str) -> Result<()> {
        // Idempotent deletion removes collection references only.
        self.db.execute("DELETE FROM playlists WHERE id=?1", [id])?;
        Ok(())
    }

    /// Save a complete observed snapshot. Concurrent additions/deletions require
    /// a refresh rather than silently losing or inventing a playlist position.
    pub fn save_playlist_order(&mut self, ids: &[String]) -> Result<()> {
        if ids.len() > MAX_MANAGEMENT_ITEMS {
            return Err(Error::InvalidInput);
        }
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let count: i64 = tx.query_row("SELECT count(*) FROM playlists", [], |r| r.get(0))?;
        let mut seen = std::collections::HashSet::new();
        if ids.len() as i64 != count || ids.iter().any(|id| !seen.insert(id)) {
            return Err(Error::InvalidInput);
        }
        for (position, id) in ids.iter().enumerate() {
            if tx.execute(
                "UPDATE playlists SET library_position=?2 WHERE id=?1",
                params![id, position as i64],
            )? != 1
            {
                return Err(Error::InvalidInput);
            }
        }
        tx.commit()?;
        Ok(())
    }

    /// Idempotently delete collection references only, as one durable operation.
    pub fn delete_playlists(&mut self, ids: &[String]) -> Result<u32> {
        if ids.len() > MAX_MANAGEMENT_ITEMS || ids.iter().any(|id| id.is_empty()) {
            return Err(Error::InvalidInput);
        }
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let mut removed = 0;
        for id in ids {
            removed += tx.execute("DELETE FROM playlists WHERE id=?1", [id])? as u32;
        }
        tx.commit()?;
        Ok(removed)
    }

    /// Validate stable identity even for missing/offline original media, then
    /// remove membership without changing tracks, sources, files or queues.
    pub fn remove_playlist_tracks(
        &mut self,
        playlist: &str,
        tracks: &[(&str, &str)],
    ) -> Result<u32> {
        if tracks.len() > MAX_MANAGEMENT_ITEMS {
            return Err(Error::InvalidInput);
        }
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let exists: bool = tx.query_row(
            "SELECT EXISTS(SELECT 1 FROM playlists WHERE id=?1)",
            [playlist],
            |r| r.get(0),
        )?;
        if !exists {
            return Err(Error::PlaylistMissing);
        }
        let mut removed = 0;
        for (track, asset) in tracks {
            let valid: bool = tx.query_row(
                "SELECT EXISTS(SELECT 1 FROM tracks WHERE id=?1 AND asset_id=?2)",
                params![track, asset],
                |r| r.get(0),
            )?;
            if !valid {
                return Err(Error::AssetMissing);
            }
            removed += tx.execute(
                "DELETE FROM playlist_entries WHERE playlist_id=?1 AND track_id=?2",
                params![playlist, track],
            )? as u32;
        }
        tx.commit()?;
        Ok(removed)
    }

    pub fn set_playlist_track(
        &mut self,
        playlist: &str,
        track: &str,
        asset: &str,
        present: bool,
    ) -> Result<()> {
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let next: i64 = tx
            .query_row(
                "SELECT next_position FROM playlists WHERE id=?1",
                [playlist],
                |r| r.get(0),
            )
            .optional()?
            .ok_or(Error::PlaylistMissing)?;
        let valid: bool = tx.query_row(
            "SELECT EXISTS(SELECT 1 FROM tracks WHERE id=?1 AND asset_id=?2)",
            params![track, asset],
            |r| r.get(0),
        )?;
        if !valid {
            return Err(Error::AssetMissing);
        }
        if present {
            let exists: bool = tx.query_row("SELECT EXISTS(SELECT 1 FROM playlist_entries WHERE playlist_id=?1 AND track_id=?2)", params![playlist, track], |r| r.get(0))?;
            if !exists {
                let following = next.checked_add(1).ok_or(Error::InvalidInput)?;
                tx.execute(
                    "INSERT INTO playlist_entries(playlist_id,track_id,position) VALUES(?1,?2,?3)",
                    params![playlist, track, next],
                )?;
                tx.execute(
                    "UPDATE playlists SET next_position=?2 WHERE id=?1",
                    params![playlist, following],
                )?;
            }
        } else {
            tx.execute(
                "DELETE FROM playlist_entries WHERE playlist_id=?1 AND track_id=?2",
                params![playlist, track],
            )?;
        }
        tx.commit()?;
        Ok(())
    }

    /// Add a bounded selection in one transaction and preserve its order.
    /// Missing originals remain valid members; playback checks availability.
    pub fn add_playlist_tracks(&mut self, playlist: &str, tracks: &[(&str, &str)]) -> Result<u32> {
        if tracks.len() > 1000 {
            return Err(Error::InvalidInput);
        }
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let mut next: i64 = tx
            .query_row(
                "SELECT next_position FROM playlists WHERE id=?1",
                [playlist],
                |r| r.get(0),
            )
            .optional()?
            .ok_or(Error::PlaylistMissing)?;

        let mut added = 0;
        for (track, asset) in tracks {
            let valid: bool = tx.query_row(
                "SELECT EXISTS(SELECT 1 FROM tracks WHERE id=?1 AND asset_id=?2)",
                params![track, asset],
                |r| r.get(0),
            )?;
            if !valid {
                return Err(Error::AssetMissing);
            }
            let exists: bool = tx.query_row(
                "SELECT EXISTS(SELECT 1 FROM playlist_entries WHERE playlist_id=?1 AND track_id=?2)",
                params![playlist, track],
                |r| r.get(0),
            )?;
            if !exists {
                let following = next.checked_add(1).ok_or(Error::InvalidInput)?;
                tx.execute(
                    "INSERT INTO playlist_entries(playlist_id,track_id,position) VALUES(?1,?2,?3)",
                    params![playlist, track, next],
                )?;
                next = following;
                added += 1;
            }
        }
        if added > 0 {
            tx.execute(
                "UPDATE playlists SET next_position=?2 WHERE id=?1",
                params![playlist, next],
            )?;
        }
        tx.commit()?;
        Ok(added)
    }

    /// Swap with a neighbor across page boundaries, without touching playback.
    /// The observed position prevents a stale/replayed move from moving twice.
    pub fn move_playlist_track(
        &mut self,
        playlist: &str,
        track: &str,
        asset: &str,
        expected_position: u64,
        direction: &str,
    ) -> Result<bool> {
        let neighbor_sql = match direction {
            "up" => {
                "SELECT track_id,position FROM playlist_entries WHERE playlist_id=?1 AND position<?2 ORDER BY position DESC LIMIT 1"
            }
            "down" => {
                "SELECT track_id,position FROM playlist_entries WHERE playlist_id=?1 AND position>?2 ORDER BY position LIMIT 1"
            }
            _ => return Err(Error::InvalidInput),
        };
        let expected = signed(expected_position)?;
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let spare: i64 = tx
            .query_row(
                "SELECT next_position FROM playlists WHERE id=?1",
                [playlist],
                |r| r.get(0),
            )
            .optional()?
            .ok_or(Error::PlaylistMissing)?;
        let current: i64 = tx.query_row(
            "SELECT e.position FROM playlist_entries e JOIN tracks t ON t.id=e.track_id WHERE e.playlist_id=?1 AND e.track_id=?2 AND t.asset_id=?3",
            params![playlist, track, asset], |r| r.get(0),
        ).optional()?.ok_or(Error::AssetMissing)?;
        if current != expected {
            return Err(Error::InvalidInput);
        }
        let neighbor: Option<(String, i64)> = tx
            .query_row(neighbor_sql, params![playlist, current], |r| {
                Ok((r.get(0)?, r.get(1)?))
            })
            .optional()?;
        let Some((other, position)) = neighbor else {
            return Ok(false);
        };
        // Positive spare slot respects UNIQUE and CHECK constraints throughout.
        tx.execute(
            "UPDATE playlist_entries SET position=?3 WHERE playlist_id=?1 AND track_id=?2",
            params![playlist, track, spare],
        )?;
        tx.execute(
            "UPDATE playlist_entries SET position=?3 WHERE playlist_id=?1 AND track_id=?2",
            params![playlist, other, current],
        )?;
        tx.execute(
            "UPDATE playlist_entries SET position=?3 WHERE playlist_id=?1 AND track_id=?2",
            params![playlist, track, position],
        )?;
        tx.commit()?;
        Ok(true)
    }

    pub fn playlist_page(
        &self,
        playlist: &str,
        after_position: u64,
        limit: u32,
    ) -> Result<Vec<PlaylistEntry>> {
        if limit == 0 || limit > 256 {
            return Err(Error::InvalidInput);
        }
        self.playlist(playlist)?;
        let mut stmt = self.db.prepare(
            "SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision,
                    m.payload,t.metadata_stale,EXISTS(SELECT 1 FROM favorites f WHERE f.track_id=t.id),e.position,s.availability
             FROM playlist_entries e JOIN tracks t ON t.id=e.track_id JOIN assets a ON a.id=t.asset_id
             JOIN sources s ON s.id=a.source_id LEFT JOIN track_metadata m ON m.asset_id=a.id
             WHERE e.playlist_id=?1 AND e.position>?2 ORDER BY e.position LIMIT ?3")?;
        let rows = stmt.query_map(params![playlist, signed(after_position)?, limit], |r| {
            Ok((
                row_asset(r)?,
                r.get::<_, Option<String>>(8)?,
                r.get::<_, bool>(9)?,
                r.get::<_, bool>(10)?,
                r.get::<_, i64>(11)?,
                r.get::<_, String>(12)?,
            ))
        })?;
        rows.map(|row| {
            let (asset, payload, stale, favorite, position, source_availability) = row?;
            Ok(PlaylistEntry {
                entry: MetadataEntry {
                    asset,
                    metadata: payload.map(|p| serde_json::from_str(&p)).transpose()?,
                    stale,
                    favorite,
                },
                position: position.to_string(),
                source_availability,
            })
        })
        .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ids(lib: &Library) -> Vec<String> {
        lib.playlists(None, 256)
            .unwrap()
            .into_iter()
            .map(|p| p.id)
            .collect()
    }

    #[test]
    fn overview_order_snapshot_is_atomic_paged_and_durable() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("library.db");
        let mut lib = Library::open(&path).unwrap();
        let a = lib.create_playlist("A").unwrap().id;
        let b = lib.create_playlist("B").unwrap().id;
        let c = lib.create_playlist("C").unwrap().id;
        assert_eq!(ids(&lib), vec![c.clone(), b.clone(), a.clone()]);
        let order = vec![b.clone(), a.clone(), c.clone()];
        lib.save_playlist_order(&order).unwrap();
        assert_eq!(lib.playlists(Some(&b), 1).unwrap()[0].id, a);
        assert!(lib.playlists(Some("missing"), 1).unwrap().is_empty());
        for invalid in [
            vec![a.clone()],
            vec![a.clone(), a.clone(), c.clone()],
            vec![a.clone(), b.clone(), "missing".into()],
        ] {
            assert!(lib.save_playlist_order(&invalid).is_err());
            assert_eq!(ids(&lib), order);
        }
        lib.db.execute_batch("CREATE TEMP TRIGGER fail_order BEFORE UPDATE OF library_position ON playlists WHEN NEW.library_position=1 BEGIN SELECT RAISE(ABORT,'fixture'); END;").unwrap();
        assert!(
            lib.save_playlist_order(&[a.clone(), c.clone(), b.clone()])
                .is_err()
        );
        assert_eq!(ids(&lib), order);
        lib.db.execute_batch("DROP TRIGGER fail_order;").unwrap();
        let source = lib.create_source().unwrap();
        let asset = import(&mut lib, &source);
        let d = lib
            .create_playlist_with_track("D", &asset.track_id, &asset.id)
            .unwrap()
            .id;
        assert!(lib.save_playlist_order(&order).is_err());
        drop(lib);
        let lib = Library::open(&path).unwrap();
        assert_eq!(ids(&lib), vec![d, b, a, c]);
    }

    #[test]
    fn management_bounds_reject_without_mutation() {
        let temp = tempfile::tempdir().unwrap();
        let mut lib = Library::open(temp.path().join("library.db")).unwrap();
        let id = lib.create_playlist("Keep").unwrap().id;
        let oversized = vec![id.clone(); MAX_MANAGEMENT_ITEMS + 1];
        assert!(lib.save_playlist_order(&oversized).is_err());
        assert!(lib.delete_playlists(&oversized).is_err());
        assert!(
            lib.remove_playlist_tracks(&id, &vec![("track", "asset"); MAX_MANAGEMENT_ITEMS + 1])
                .is_err()
        );
        assert_eq!(ids(&lib), vec![id]);
    }

    #[test]
    fn batch_collection_deletion_and_removal_roll_back_and_preserve_media() {
        let temp = tempfile::tempdir().unwrap();
        let mut lib = Library::open(temp.path().join("library.db")).unwrap();
        let source = lib.create_source().unwrap();
        let asset = import(&mut lib, &source);
        let other_source = lib.create_source().unwrap();
        let other = import(&mut lib, &other_source);
        let a = lib.create_playlist("A").unwrap().id;
        let b = lib.create_playlist("B").unwrap().id;
        for id in [&a, &b] {
            lib.add_playlist_tracks(
                id,
                &[(&asset.track_id, &asset.id), (&other.track_id, &other.id)],
            )
            .unwrap();
        }
        lib.db.execute("UPDATE assets SET available=0", []).unwrap();
        assert!(
            lib.remove_playlist_tracks(
                &a,
                &[(&asset.track_id, &asset.id), (&other.track_id, &asset.id)]
            )
            .is_err()
        );
        assert_eq!(lib.playlist(&a).unwrap().track_count, 2);
        lib.db.execute_batch("CREATE TEMP TRIGGER fail_remove BEFORE DELETE ON playlist_entries WHEN OLD.position=2 BEGIN SELECT RAISE(ABORT,'fixture'); END;").unwrap();
        assert!(
            lib.remove_playlist_tracks(
                &a,
                &[(&asset.track_id, &asset.id), (&other.track_id, &other.id)]
            )
            .is_err()
        );
        assert_eq!(lib.playlist(&a).unwrap().track_count, 2);
        assert!(lib.delete_playlists(&[a.clone(), b.clone()]).is_err());
        assert_eq!(ids(&lib).len(), 2);
        lib.db.execute_batch("DROP TRIGGER fail_remove;").unwrap();
        assert_eq!(
            lib.remove_playlist_tracks(
                &a,
                &[(&asset.track_id, &asset.id), (&asset.track_id, &asset.id)]
            )
            .unwrap(),
            1
        );
        assert_eq!(lib.playlist(&a).unwrap().track_count, 1);
        assert_eq!(
            lib.delete_playlists(&[a.clone(), a, b, "absent".into()])
                .unwrap(),
            2
        );
        assert!(ids(&lib).is_empty());
        assert_eq!(lib.page(&source, None, 10).unwrap().len(), 1);
        assert_eq!(lib.page(&other_source, None, 10).unwrap().len(), 1);
    }

    #[test]
    fn v13_upgrade_preserves_playlist_identity_membership_and_previous_order() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("library.db");
        let mut lib = Library::open(&path).unwrap();
        let source = lib.create_source().unwrap();
        let asset = import(&mut lib, &source);
        let a = lib
            .create_playlist_with_track("A", &asset.track_id, &asset.id)
            .unwrap()
            .id;
        let b = lib.create_playlist("B").unwrap().id;
        // Reconstruct the exact old tables using syntax supported on Android,
        // without depending on SQLite's recent DROP COLUMN implementation.
        lib.db.pragma_update(None, "foreign_keys", false).unwrap();
        lib.db.execute_batch("BEGIN; CREATE TABLE old_playlists(id TEXT PRIMARY KEY NOT NULL,title TEXT NOT NULL,next_position INTEGER NOT NULL DEFAULT 1 CHECK(next_position>0)); INSERT INTO old_playlists SELECT id,title,next_position FROM playlists; DROP TABLE playlists; ALTER TABLE old_playlists RENAME TO playlists; PRAGMA user_version=13; COMMIT;").unwrap();
        drop(lib);
        let lib = Library::open(&path).unwrap();
        let mut expected = vec![a.clone(), b];
        expected.sort();
        assert_eq!(ids(&lib), expected);
        assert_eq!(lib.playlist(&a).unwrap().track_count, 1);
        assert_eq!(
            lib.playlist_page(&a, 0, 1).unwrap()[0].entry.asset.id,
            asset.id
        );
    }

    #[test]
    fn v14_migration_failure_rolls_back_column_and_version_for_retry() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("library.db");
        let mut lib = Library::open(&path).unwrap();
        let id = lib.create_playlist("Preserved").unwrap().id;
        lib.db.execute_batch("DROP INDEX playlists_library_order; ALTER TABLE playlists DROP COLUMN library_position; CREATE INDEX playlists_library_order ON playlists(title); PRAGMA user_version=13;").unwrap();
        drop(lib);
        assert!(Library::open(&path).is_err());
        let db = Connection::open(&path).unwrap();
        assert_eq!(
            db.pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
                .unwrap(),
            13
        );
        assert!(
            db.prepare("SELECT library_position FROM playlists")
                .is_err()
        );
        assert_eq!(
            db.query_row::<String, _, _>("SELECT title FROM playlists WHERE id=?1", [&id], |r| r
                .get(0))
                .unwrap(),
            "Preserved"
        );
        db.execute_batch("DROP INDEX playlists_library_order;")
            .unwrap();
        drop(db);
        let lib = Library::open(&path).unwrap();
        assert_eq!(ids(&lib), vec![id]);
    }

    fn import(lib: &mut Library, source: &str) -> Asset {
        let generation = lib.start_scan(source).unwrap();
        lib.commit_batch(
            source,
            generation,
            0,
            vec![Observation {
                locator: "song.flac".into(),
                size: 42,
                modified_ms: Some(100),
            }],
            true,
        )
        .unwrap();
        lib.page(source, None, 1).unwrap().remove(0)
    }

    #[test]
    fn create_with_track_is_identity_checked_atomic_and_durable() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("library.db");
        let mut lib = Library::open(&path).unwrap();
        let source = lib.create_source().unwrap();
        let a = import(&mut lib, &source);
        let other = lib.create_source().unwrap();
        let b = import(&mut lib, &other);
        for invalid in ["", "  ", "bad\nname"] {
            assert!(
                lib.create_playlist_with_track(invalid, &a.track_id, &a.id)
                    .is_err()
            );
        }
        assert!(
            lib.create_playlist_with_track("Wrong identity", &a.track_id, &b.id)
                .is_err()
        );
        assert!(lib.playlists(None, 10).unwrap().is_empty());
        lib.db.execute_batch("CREATE TRIGGER fail_first_entry BEFORE INSERT ON playlist_entries BEGIN SELECT RAISE(ABORT,'fixture'); END;").unwrap();
        assert!(
            lib.create_playlist_with_track("Rolled back", &a.track_id, &a.id)
                .is_err()
        );
        assert!(lib.playlists(None, 10).unwrap().is_empty());
        lib.db
            .execute_batch("DROP TRIGGER fail_first_entry;")
            .unwrap();
        // Collection membership does not require an available original file.
        lib.db
            .execute("UPDATE assets SET available=0 WHERE id=?1", [&a.id])
            .unwrap();
        let playlist = lib
            .create_playlist_with_track("  Night 音乐  ", &a.track_id, &a.id)
            .unwrap();
        assert_eq!(playlist.title, "Night 音乐");
        assert_eq!(playlist.track_count, 1);
        lib.set_playlist_track(&playlist.id, &b.track_id, &b.id, true)
            .unwrap();
        drop(lib);
        let lib = Library::open(&path).unwrap();
        let entries = lib.playlist_page(&playlist.id, 0, 10).unwrap();
        assert_eq!(entries.len(), 2);
        assert_eq!(entries[0].entry.asset.id, a.id);
        assert_eq!(entries[0].position, "1");
        assert_eq!(entries[1].entry.asset.id, b.id);
        assert_eq!(entries[1].position, "2");
        assert!(!entries[0].entry.asset.available);
    }

    #[test]
    fn reorder_is_atomic_identity_checked_and_durable() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("library.db");
        let mut lib = Library::open(&path).unwrap();
        let first_source = lib.create_source().unwrap();
        let second_source = lib.create_source().unwrap();
        let a = import(&mut lib, &first_source);
        let b = import(&mut lib, &second_source);
        let list = lib.create_playlist("Order").unwrap();
        for asset in [&a, &b] {
            lib.set_playlist_track(&list.id, &asset.track_id, &asset.id, true)
                .unwrap();
        }
        let snapshot = lib.playlist_playback(&list.id).unwrap();
        assert!(
            !lib.move_playlist_track(&list.id, &a.track_id, &a.id, 1, "up")
                .unwrap()
        );
        assert!(
            !lib.move_playlist_track(&list.id, &b.track_id, &b.id, 2, "down")
                .unwrap()
        );
        assert!(
            lib.move_playlist_track(&list.id, &a.track_id, &b.id, 1, "down")
                .is_err()
        );
        assert!(
            lib.move_playlist_track(&list.id, &a.track_id, &a.id, 1, "invalid")
                .is_err()
        );
        assert!(
            lib.move_playlist_track(&list.id, &a.track_id, &a.id, 1, "down")
                .unwrap()
        );
        assert!(
            lib.move_playlist_track(&list.id, &a.track_id, &a.id, 1, "down")
                .is_err()
        );
        assert_eq!(
            lib.playlist_page(&list.id, 0, 1).unwrap()[0].entry.asset.id,
            b.id
        );
        assert_eq!(
            lib.playlist_page(&list.id, 1, 1).unwrap()[0].entry.asset.id,
            a.id
        );
        assert_eq!(snapshot["tracks"][0]["asset"]["id"], a.id);
        assert_eq!(
            lib.playlist_playback(&list.id).unwrap()["tracks"][0]["asset"]["id"],
            b.id
        );
        lib.db.execute_batch("CREATE TEMP TRIGGER fail_reorder BEFORE UPDATE OF position ON playlist_entries WHEN NEW.position=2 BEGIN SELECT RAISE(ABORT,'fixture'); END;").unwrap();
        assert!(
            lib.move_playlist_track(&list.id, &a.track_id, &a.id, 2, "up")
                .is_err()
        );
        assert_eq!(
            lib.playlist_page(&list.id, 0, 1).unwrap()[0].entry.asset.id,
            b.id
        );
        lib.db.execute_batch("DROP TRIGGER fail_reorder;").unwrap();
        lib.set_source_availability(&first_source, 1, "offline")
            .unwrap();
        assert!(
            lib.move_playlist_track(&list.id, &a.track_id, &a.id, 2, "up")
                .unwrap()
        );
        drop(lib);
        let lib = Library::open(path).unwrap();
        let entries = lib.playlist_page(&list.id, 0, 50).unwrap();
        assert_eq!(entries[0].entry.asset.id, a.id);
        assert_eq!(entries[1].entry.asset.id, b.id);
        assert_eq!(entries[0].source_availability, "offline");
    }

    #[test]
    fn playback_snapshot_crosses_pages_and_skips_unavailable() {
        let temp = tempfile::tempdir().unwrap();
        let mut lib = Library::open(temp.path().join("library.db")).unwrap();
        let source = lib.create_source().unwrap();
        let generation = lib.start_scan(&source).unwrap();
        for batch in 0..3 {
            let observations = (0..100)
                .map(|i| Observation {
                    locator: format!("{:03}.flac", batch * 100 + i),
                    size: 42,
                    modified_ms: None,
                })
                .collect();
            lib.commit_batch(&source, generation, batch, observations, batch == 2)
                .unwrap();
        }
        let playlist = lib.create_playlist("Snapshot").unwrap();
        let mut assets = lib.page(&source, None, 256).unwrap();
        assets.extend(
            lib.page(&source, Some(&assets.last().unwrap().id), 256)
                .unwrap(),
        );
        for asset in &assets {
            lib.set_playlist_track(&playlist.id, &asset.track_id, &asset.id, true)
                .unwrap();
        }
        lib.db
            .execute("UPDATE assets SET available=0 WHERE id=?1", [&assets[0].id])
            .unwrap();
        let snapshot = lib.playlist_playback(&playlist.id).unwrap();
        let tracks = snapshot["tracks"].as_array().unwrap();
        assert_eq!(tracks.len(), 299);
        assert_eq!(snapshot["skipped"], 1);
        for (track, asset) in tracks.iter().zip(&assets[1..]) {
            assert_eq!(track["asset"]["trackId"], asset.track_id);
        }
        let payload = serde_json::json!({"title": "x".repeat(30_000)}).to_string();
        lib.db
            .execute(
                "INSERT INTO track_metadata(asset_id,payload) SELECT id,?1 FROM assets",
                [payload],
            )
            .unwrap();
        assert!(matches!(
            lib.playlist_playback(&playlist.id),
            Err(Error::PlaylistTooLarge)
        ));
        // A failed snapshot releases its read transaction and changes no membership.
        assert_eq!(lib.playlist(&playlist.id).unwrap().track_count, 300);
        lib.set_source_availability(&source, generation, "offline")
            .unwrap();
        let offline = lib.playlist_playback(&playlist.id).unwrap();
        assert!(offline["tracks"].as_array().unwrap().is_empty());
        assert_eq!(offline["skipped"], 300);
        lib.delete_playlist(&playlist.id).unwrap();
        assert!(lib.playlist_playback(&playlist.id).is_err());
        assert_eq!(snapshot["tracks"].as_array().unwrap().len(), 299);
    }

    #[test]
    fn playlist_identity_order_and_missing_entries_survive_reopen() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("library.db");
        let mut lib = Library::open(&path).unwrap();
        let source = lib.create_source().unwrap();
        let other_source = lib.create_source().unwrap();
        let a = import(&mut lib, &source);
        let b = import(&mut lib, &other_source);
        let playlist = lib.create_playlist("  Night 音乐  ").unwrap();
        assert_eq!(playlist.title, "Night 音乐");
        for asset in [&b, &a, &b] {
            lib.set_playlist_track(&playlist.id, &asset.track_id, &asset.id, true)
                .unwrap();
        }
        assert_eq!(lib.playlist(&playlist.id).unwrap().track_count, 2);
        assert!(
            lib.set_playlist_track(&playlist.id, &a.track_id, &b.id, false)
                .is_err()
        );
        let first = lib.playlist_page(&playlist.id, 0, 1).unwrap().remove(0);
        assert_eq!(first.entry.asset.track_id, b.track_id);
        let second = lib
            .playlist_page(&playlist.id, first.position.parse().unwrap(), 1)
            .unwrap()
            .remove(0);
        assert_eq!(second.entry.asset.track_id, a.track_id);
        lib.set_playlist_track(&playlist.id, &a.track_id, &a.id, false)
            .unwrap();
        lib.set_playlist_track(&playlist.id, &a.track_id, &a.id, true)
            .unwrap();
        assert_eq!(
            lib.playlist_page(&playlist.id, second.position.parse().unwrap(), 1)
                .unwrap()[0]
                .entry
                .asset
                .track_id,
            a.track_id
        );
        let generation = lib.start_scan(&source).unwrap();
        lib.commit_batch(&source, generation, 0, vec![], true)
            .unwrap();
        lib.set_source_availability(&other_source, 1, "offline")
            .unwrap();
        lib.set_favorite(&a.track_id, &a.id, true).unwrap();
        lib.rename_playlist(&playlist.id, "Renamed").unwrap();
        drop(lib);
        let mut lib = Library::open(path).unwrap();
        assert_eq!(lib.playlist(&playlist.id).unwrap().title, "Renamed");
        let entries = lib.playlist_page(&playlist.id, 0, 10).unwrap();
        assert_eq!(entries[0].source_availability, "offline");
        assert!(!entries[1].entry.asset.available);
        assert!(entries[1].entry.favorite);
        lib.delete_playlist(&playlist.id).unwrap();
        lib.delete_playlist(&playlist.id).unwrap();
        assert!(lib.playlists(None, 10).unwrap().is_empty());
        assert!(lib.playlist_page(&playlist.id, 0, 10).is_err());
        assert!(lib.is_favorite(&a.track_id).unwrap());
        assert_eq!(lib.page(&source, None, 10).unwrap().len(), 1);
    }

    #[test]
    fn batch_add_preserves_order_skips_existing_and_rolls_back_invalid_identity() {
        let temp = tempfile::tempdir().unwrap();
        let mut lib = Library::open(temp.path().join("library.db")).unwrap();
        let source = lib.create_source().unwrap();
        let other_source = lib.create_source().unwrap();
        let a = import(&mut lib, &source);
        let b = import(&mut lib, &other_source);
        let playlist = lib.create_playlist("Batch").unwrap();

        assert!(matches!(
            lib.add_playlist_tracks(&playlist.id, &[(&a.track_id, &a.id), (&b.track_id, &a.id)],),
            Err(Error::AssetMissing)
        ));
        assert_eq!(lib.playlist(&playlist.id).unwrap().track_count, 0);
        assert!(matches!(
            lib.add_playlist_tracks(
                &playlist.id,
                &vec![(a.track_id.as_str(), a.id.as_str()); 1001],
            ),
            Err(Error::InvalidInput)
        ));
        assert_eq!(lib.add_playlist_tracks(&playlist.id, &[]).unwrap(), 0);
        assert!(matches!(
            lib.add_playlist_tracks("missing-playlist", &[(&a.track_id, &a.id)]),
            Err(Error::PlaylistMissing)
        ));
        assert_eq!(
            lib.add_playlist_tracks(
                &playlist.id,
                &[
                    (&a.track_id, &a.id),
                    (&b.track_id, &b.id),
                    (&a.track_id, &a.id),
                ],
            )
            .unwrap(),
            2
        );
        assert_eq!(
            lib.add_playlist_tracks(&playlist.id, &[(&b.track_id, &b.id)])
                .unwrap(),
            0
        );
        assert!(
            lib.add_playlist_tracks(&playlist.id, &[("missing-track", &a.id)],)
                .is_err()
        );

        let entries = lib.playlist_page(&playlist.id, 0, 10).unwrap();
        assert_eq!(entries.len(), 2);
        assert_eq!(entries[0].entry.asset.id, a.id);
        assert_eq!(entries[0].position, "1");
        assert_eq!(entries[1].entry.asset.id, b.id);
        assert_eq!(entries[1].position, "2");
    }

    #[test]
    fn playlist_validation_pagination_and_transaction_rollback() {
        let temp = tempfile::tempdir().unwrap();
        let mut lib = Library::open(temp.path().join("library.db")).unwrap();
        for invalid in [
            "".to_owned(),
            "  ".to_owned(),
            "a\nb".to_owned(),
            "曲".repeat(121),
        ] {
            assert!(lib.create_playlist(&invalid).is_err());
        }
        let playlist = lib.create_playlist("First").unwrap();
        lib.create_playlist("Second").unwrap();
        let first = lib.playlists(None, 1).unwrap().remove(0);
        assert_eq!(lib.playlists(Some(&first.id), 1).unwrap().len(), 1);
        assert!(lib.playlists(None, 257).is_err());
        assert!(lib.rename_playlist(&playlist.id, "\0").is_err());
        assert!(lib.rename_playlist("absent", "Valid").is_err());
        assert!(lib.playlist_page(&playlist.id, u64::MAX, 1).is_err());
        assert!(lib.playlist_page(&playlist.id, 0, 0).is_err());
        let source = lib.create_source().unwrap();
        let asset = import(&mut lib, &source);
        lib.db.execute_batch("CREATE TRIGGER fail_position BEFORE UPDATE OF next_position ON playlists BEGIN SELECT RAISE(ABORT,'fixture'); END;").unwrap();
        assert!(
            lib.set_playlist_track(&playlist.id, &asset.track_id, &asset.id, true)
                .is_err()
        );
        assert_eq!(lib.playlist(&playlist.id).unwrap().track_count, 0);
        lib.db.execute_batch("DROP TRIGGER fail_position;").unwrap();
        lib.set_playlist_track(&playlist.id, &asset.track_id, &asset.id, true)
            .unwrap();
        assert_eq!(
            lib.playlist_page(&playlist.id, 0, 1).unwrap()[0].position,
            "1"
        );
    }

    #[test]
    fn v5_migration_is_atomic_and_keeps_favorites() {
        for conflict in [false, true] {
            let temp = tempfile::tempdir().unwrap();
            let path = temp.path().join("library.db");
            let mut lib = Library::open(&path).unwrap();
            let source = lib.create_source().unwrap();
            let asset = import(&mut lib, &source);
            lib.set_favorite(&asset.track_id, &asset.id, true).unwrap();
            lib.db
                .execute_batch(
                    "DROP VIEW favorite_assets; DROP VIEW visible_assets; DROP VIEW original_members; DROP TABLE original_assets; DROP TABLE directory_roots; DROP TABLE asset_directories; DROP TABLE album_memberships; DROP TABLE artist_memberships; DROP TABLE playlist_entries; DROP TABLE playlists; PRAGMA user_version=5;",
                )
                .unwrap();
            if conflict {
                lib.db
                    .execute_batch("CREATE TABLE playlist_entries(keep TEXT);")
                    .unwrap();
            }
            drop(lib);
            if conflict {
                assert!(Library::open(&path).is_err());
                let db = Connection::open(&path).unwrap();
                assert_eq!(
                    db.pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
                        .unwrap(),
                    5
                );
                assert!(db.prepare("SELECT title FROM playlists").is_err());
                assert!(db.prepare("SELECT keep FROM playlist_entries").is_ok());
            } else {
                let lib = Library::open(&path).unwrap();
                assert!(lib.is_favorite(&asset.track_id).unwrap());
                assert!(lib.playlists(None, 1).unwrap().is_empty());
            }
        }
    }
}
