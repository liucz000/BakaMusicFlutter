//! Authorized directory rebinding changes paths, never asset/track identities.
use super::*;
use std::path::{Component, PathBuf};

fn plain(path: &Path) -> Result<()> {
    if !path.is_absolute()
        || path.to_str().is_none_or(|s| s.contains('\0'))
        || path
            .components()
            .any(|c| matches!(c, Component::CurDir | Component::ParentDir))
    {
        return Err(Error::InvalidInput);
    }
    Ok(())
}

fn relocated(path: &str, old: &Path, new: &Path) -> Result<PathBuf> {
    let path = Path::new(path);
    plain(path)?;
    let relative = path.strip_prefix(old).map_err(|_| Error::InvalidInput)?;
    Ok(new.join(relative))
}

impl Library {
    /// Called only after the platform resolved this exact opaque grant. `previous`
    /// bootstraps pre-v12 indexes; subsequently the durable root is authoritative.
    /// No file is moved/deleted and no availability is inferred from a path alone.
    pub fn bind_ios_directory(
        &mut self,
        source: &str,
        generation: u64,
        grant: &str,
        new: &Path,
        previous: Option<&Path>,
    ) -> Result<Source> {
        plain(new)?;
        if let Some(previous) = previous {
            plain(previous)?;
        }
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let descriptor = sources::read(&tx, source)?;
        if descriptor.kind != "directory"
            || descriptor.grant_ref.as_deref() != Some(grant)
            || !(grant.starts_with(directory::IOS_DIRECTORY_GRANT_PREFIX)
                || grant == directory::IOS_COPIED_MUSIC_GRANT)
        {
            return Err(Error::InvalidInput);
        }
        sources::require_available(&tx, source)?;
        if descriptor.generation != generation.to_string() {
            return Err(ImportError::StaleGeneration.into());
        }
        let stored: Option<String> = tx
            .query_row(
                "SELECT path FROM directory_roots WHERE source_id=?1",
                [source],
                |r| r.get(0),
            )
            .optional()?;
        if stored.as_deref().map(Path::new) == Some(new) {
            return Ok(descriptor); // Already bound; avoid rereading a large index.
        }
        let old = stored.as_deref().map(Path::new).or(previous).unwrap_or(new);
        plain(old)?;
        // Validate all persisted observations before changing anything. Prefixes
        // are path components, never SQL LIKE (folder names can contain %/_).
        for row in tx
            .prepare("SELECT locator FROM assets WHERE source_id=?1")?
            .query_map([source], |r| r.get::<_, String>(0))?
        {
            relocated(&row?, old, new)?;
        }
        let changed = old != new;
        if changed {
            // Temporary unique locators also support overlapping source/target
            // prefixes without transient UNIQUE(source_id,locator) collisions.
            let prefix = format!("baka-relocation:{}:", Uuid::new_v4());
            let mut cursor = String::new();
            loop {
                let rows = tx.prepare("SELECT id,locator FROM assets WHERE source_id=?1 AND id>?2 ORDER BY id LIMIT 256")?
                    .query_map(params![source, cursor], |r| Ok((r.get::<_,String>(0)?,r.get::<_,String>(1)?)))?
                    .collect::<std::result::Result<Vec<_>,_>>()?;
                if rows.is_empty() {
                    break;
                }
                for (id, locator) in rows {
                    let target = relocated(&locator, old, new)?
                        .to_str()
                        .ok_or(Error::InvalidInput)?
                        .to_owned();
                    tx.execute(
                        "UPDATE assets SET locator=?2 WHERE id=?1",
                        params![id, format!("{prefix}{target}")],
                    )?;
                    cursor = id;
                }
            }
            tx.execute(
                "UPDATE assets SET locator=substr(locator,?2) WHERE source_id=?1",
                params![source, (prefix.len() + 1) as i64],
            )?;
            let mut cursor = String::new();
            loop {
                let rows = tx.prepare("SELECT asset_id,directory_id FROM asset_directories WHERE source_id=?1 AND asset_id>?2 ORDER BY asset_id LIMIT 256")?
                    .query_map(params![source,cursor], |r| Ok((r.get::<_,String>(0)?,r.get::<_,String>(1)?)))?
                    .collect::<std::result::Result<Vec<_>,_>>()?;
                if rows.is_empty() {
                    break;
                }
                for (id, directory) in rows {
                    let target = relocated(&directory, old, new)?;
                    tx.execute(
                        "UPDATE asset_directories SET directory_id=?2 WHERE asset_id=?1",
                        params![id, target.to_str().ok_or(Error::InvalidInput)?],
                    )?;
                    albums::index_current_asset(&tx, source, &id)?;
                    cursor = id;
                }
            }
            let next = signed(generation)?
                .checked_add(1)
                .ok_or(Error::InvalidInput)?;
            tx.execute("UPDATE sources SET generation=?2,state=CASE WHEN state IN ('running','paused') THEN 'cancelled' ELSE state END WHERE id=?1",
                params![source,next])?;
            tx.execute("DELETE FROM batches WHERE source_id=?1", [source])?;
        }
        tx.execute("INSERT INTO directory_roots(source_id,path) VALUES(?1,?2) ON CONFLICT(source_id) DO UPDATE SET path=excluded.path",
            params![source,new.to_str().ok_or(Error::InvalidInput)?])?;
        let result = sources::read(&tx, source)?;
        tx.commit()?;
        Ok(result)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const GRANT: &str = "ios-music-directory-v1:00000000-0000-0000-0000-000000000001";
    #[test]
    fn copied_music_can_rebind_after_container_path_changes() {
        let dir = tempfile::tempdir().unwrap();
        let mut library = Library::open(dir.path().join("copies.sqlite")).unwrap();
        let grant = directory::IOS_COPIED_MUSIC_GRANT;
        let source = library
            .register_source("Imported Music", "directory", grant)
            .unwrap();
        let source = library
            .set_source_availability(&source.id, 0, "available")
            .unwrap();
        let old = dir.path().join("old/ImportedMusic");
        let new = dir.path().join("new/ImportedMusic");
        let source = library
            .bind_ios_directory(
                &source.id,
                source.generation.parse().unwrap(),
                grant,
                &old,
                None,
            )
            .unwrap();
        let rebound = library
            .bind_ios_directory(
                &source.id,
                source.generation.parse().unwrap(),
                grant,
                &new,
                None,
            )
            .unwrap();
        assert_eq!(source.id, rebound.id);
        assert!(
            library
                .bind_ios_directory(
                    &source.id,
                    rebound.generation.parse().unwrap(),
                    "unrelated-grant",
                    &old,
                    None
                )
                .is_err()
        );
    }

    fn seeded() -> (tempfile::TempDir, Library, Source, PathBuf, Asset, Playlist) {
        let dir = tempfile::tempdir().unwrap();
        let mut library = Library::open(dir.path().join("db.sqlite")).unwrap();
        let source = library
            .register_source("Music", "directory", GRANT)
            .unwrap();
        let source = library
            .set_source_availability(&source.id, 0, "available")
            .unwrap();
        let root = dir.path().join("old_%_音乐");
        library
            .bind_ios_directory(
                &source.id,
                source.generation.parse().unwrap(),
                GRANT,
                &root,
                None,
            )
            .unwrap();
        let generation = library.start_scan(&source.id).unwrap();
        let locator = root.join("album/song.flac").to_str().unwrap().to_owned();
        library
            .commit_directory_batch(
                &source.id,
                generation,
                0,
                vec![Observation {
                    locator: locator.clone(),
                    size: 10,
                    modified_ms: Some(1),
                }],
                true,
                &[directory::DirectoryLocation {
                    locator,
                    directory_id: root.join("album").to_str().unwrap().to_owned(),
                    relative_directory: "album".into(),
                }],
            )
            .unwrap();
        let asset = library.page(&source.id, None, 10).unwrap().remove(0);
        library
            .set_favorite(&asset.track_id, &asset.id, true)
            .unwrap();
        let playlist = library
            .create_playlist_with_track("Keep", &asset.track_id, &asset.id)
            .unwrap();
        let source = library.source(&source.id).unwrap();
        (dir, library, source, root, asset, playlist)
    }
    #[test]
    fn relocation_preserves_collections_and_survives_multiple_moves_and_reopen() {
        let (dir, mut library, source, old, asset, playlist) = seeded();
        let generation = library.start_scan(&source.id).unwrap();
        let new = dir.path().join("renamed/音乐_%_");
        let moved = library
            .bind_ios_directory(&source.id, generation, GRANT, &new, Some(&old))
            .unwrap();
        assert_eq!(library.progress(&source.id).unwrap().state, "cancelled");
        assert!(
            library
                .commit_batch(&source.id, generation, 0, vec![], true)
                .is_err()
        );
        let after = library.asset(&asset.id).unwrap();
        assert_eq!(after.track_id, asset.track_id);
        assert_eq!(
            after.observed.locator,
            new.join("album/song.flac").to_str().unwrap()
        );
        assert!(library.is_favorite(&asset.track_id).unwrap());
        assert_eq!(
            library.playlist_page(&playlist.id, 0, 10).unwrap()[0]
                .entry
                .asset
                .id,
            asset.id
        );
        assert_eq!(
            library
                .folder_tracks(&source.id, new.join("album").to_str().unwrap(), None, 10)
                .unwrap()[0]
                .asset
                .id,
            asset.id
        );
        let moved_again = library
            .bind_ios_directory(
                &source.id,
                moved.generation.parse().unwrap(),
                GRANT,
                &dir.path().join("third"),
                Some(&old),
            )
            .unwrap();
        drop(library);
        let mut library = Library::open(dir.path().join("db.sqlite")).unwrap();
        let repeated = library
            .bind_ios_directory(
                &source.id,
                moved_again.generation.parse().unwrap(),
                GRANT,
                &dir.path().join("third"),
                Some(&old),
            )
            .unwrap();
        assert_eq!(repeated.generation, moved_again.generation);
        assert_eq!(library.page(&source.id, None, 10).unwrap().len(), 1);
        assert_eq!(library.favorite_count().unwrap(), 1);
    }
    #[test]
    fn relocation_rolls_back_paths_generation_and_root_on_late_database_failure() {
        let (dir, mut library, source, old, asset, _) = seeded();
        library.db.execute_batch("CREATE TEMP TRIGGER relocation_fail BEFORE UPDATE OF directory_id ON asset_directories BEGIN SELECT RAISE(ABORT,'injected'); END;").unwrap();
        let new = dir.path().join("new");
        let generation = source.generation.parse().unwrap();
        assert!(
            library
                .bind_ios_directory(&source.id, generation, GRANT, &new, Some(&old))
                .is_err()
        );
        assert_eq!(
            library.asset(&asset.id).unwrap().observed.locator,
            asset.observed.locator
        );
        assert_eq!(
            library.source(&source.id).unwrap().generation,
            source.generation
        );
        assert_eq!(
            library
                .db
                .query_row(
                    "SELECT path FROM directory_roots WHERE source_id=?1",
                    [&source.id],
                    |r| r.get::<_, String>(0)
                )
                .unwrap(),
            old.to_str().unwrap()
        );
        library
            .db
            .execute_batch("DROP TRIGGER relocation_fail")
            .unwrap();
        library
            .bind_ios_directory(&source.id, generation, GRANT, &new, Some(&old))
            .unwrap();
        assert_eq!(library.favorite_count().unwrap(), 1);
    }
    #[test]
    fn legacy_v11_root_bootstrap_and_rejected_binding_leave_identity_intact() {
        let (dir, library, source, old, asset, _) = seeded();
        library
            .db
            .execute_batch("DROP INDEX playlists_library_order; ALTER TABLE playlists DROP COLUMN library_position; DROP VIEW favorite_assets; DROP VIEW visible_assets; DROP VIEW original_members; DROP TABLE original_assets; DROP TABLE directory_roots; PRAGMA user_version=11;")
            .unwrap();
        drop(library);
        let mut library = Library::open(dir.path().join("db.sqlite")).unwrap();
        let generation = source.generation.parse().unwrap();
        let new = dir.path().join("new");
        for previous in [
            dir.path().join("old"),
            dir.path().join("sibling"),
            old.join(".."),
        ] {
            assert!(
                library
                    .bind_ios_directory(&source.id, generation, GRANT, &new, Some(&previous))
                    .is_err()
            );
            assert_eq!(
                library.asset(&asset.id).unwrap().observed.locator,
                asset.observed.locator
            );
        }
        assert!(
            library
                .bind_ios_directory(&source.id, generation - 1, GRANT, &new, Some(&old))
                .is_err()
        );
        assert!(
            library
                .bind_ios_directory(&source.id, generation, "wrong-grant", &new, Some(&old))
                .is_err()
        );
        library
            .bind_ios_directory(&source.id, generation, GRANT, &new, Some(&old))
            .unwrap();
        assert_eq!(library.asset(&asset.id).unwrap().id, asset.id);
    }

    #[test]
    fn relocation_crosses_pages_and_overlapping_prefixes_without_locator_collisions() {
        let (dir, mut library, source, old, asset, _) = seeded();
        let generation = library.start_scan(&source.id).unwrap();
        let mut observations: Vec<_> = (0..510)
            .map(|i| Observation {
                locator: old
                    .join(format!("folder/song{i}.flac"))
                    .to_str()
                    .unwrap()
                    .to_owned(),
                size: 1,
                modified_ms: Some(1),
            })
            .collect();
        // Moving to the old parent makes this target equal the old seed locator.
        observations.push(Observation {
            locator: old
                .join(old.file_name().unwrap())
                .join("album/song.flac")
                .to_str()
                .unwrap()
                .to_owned(),
            size: 1,
            modified_ms: Some(1),
        });
        for (sequence, batch) in observations.chunks(256).enumerate() {
            library
                .commit_batch(
                    &source.id,
                    generation,
                    sequence as u64,
                    batch.to_vec(),
                    (sequence + 1) * 256 >= observations.len(),
                )
                .unwrap();
        }
        let before: i64 = library
            .db
            .query_row("SELECT count(*) FROM assets", [], |r| r.get(0))
            .unwrap();
        let new = dir.path();
        library
            .bind_ios_directory(&source.id, generation, GRANT, new, Some(&old))
            .unwrap();
        let after: i64 = library
            .db
            .query_row("SELECT count(*) FROM assets", [], |r| r.get(0))
            .unwrap();
        assert_eq!(before, after);
        assert_eq!(after, 512);
        assert_eq!(
            library.asset(&asset.id).unwrap().observed.locator,
            new.join("album/song.flac").to_str().unwrap()
        );
        assert_eq!(library.favorite_count().unwrap(), 1);
        assert!(
            library
                .db
                .prepare("SELECT locator FROM assets")
                .unwrap()
                .query_map([], |r| r.get::<_, String>(0))
                .unwrap()
                .all(|row| Path::new(&row.unwrap()).starts_with(new))
        );
    }
    #[test]
    fn failed_v12_schema_upgrade_keeps_v11_version_and_existing_collections() {
        let (dir, library, source, _, asset, playlist) = seeded();
        library.db.execute_batch("DROP INDEX playlists_library_order; ALTER TABLE playlists DROP COLUMN library_position; DROP VIEW favorite_assets; DROP VIEW visible_assets; DROP VIEW original_members; DROP TABLE original_assets; DROP TABLE directory_roots; CREATE TABLE directory_roots(keep TEXT); PRAGMA user_version=11;").unwrap();
        drop(library);
        let path = dir.path().join("db.sqlite");
        assert!(Library::open(&path).is_err());
        let db = Connection::open(path).unwrap();
        assert_eq!(
            db.pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
                .unwrap(),
            11
        );
        assert_eq!(
            db.query_row(
                "SELECT id FROM assets WHERE source_id=?1",
                [&source.id],
                |r| r.get::<_, String>(0)
            )
            .unwrap(),
            asset.id
        );
        assert_eq!(
            db.query_row(
                "SELECT count(*) FROM playlist_entries WHERE playlist_id=?1",
                [&playlist.id],
                |r| r.get::<_, i64>(0)
            )
            .unwrap(),
            1
        );
    }
}
