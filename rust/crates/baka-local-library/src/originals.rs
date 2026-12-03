//! Correspondence supplied by the OS, guarded by the observed file snapshot.
use super::*;

impl Library {
    /// Reconcile one OS-opened MediaStore original without starting/completing a
    /// library scan. The adapter must probe a stable, authorized descriptor first.
    /// Preserve user identities; invalidate metadata and correspondence atomically.
    pub fn refresh_media_observation(
        &mut self,
        expected: &Asset,
        generation: u64,
        observed: &Observation,
    ) -> Result<bool> {
        if observed.locator != expected.observed.locator
            || observed.modified_ms.is_none_or(|m| m < 0)
        {
            return Err(Error::InvalidInput);
        }
        if self.source(&expected.source_id)?.kind != "mediaStore" {
            return Ok(false);
        }
        self.refresh_embedded_observation(expected, generation, observed)
    }

    /// Refresh a validated original after an explicit authorized tag edit.
    pub fn refresh_embedded_observation(
        &mut self,
        expected: &Asset,
        generation: u64,
        observed: &Observation,
    ) -> Result<bool> {
        if observed.locator != expected.observed.locator
            || observed.modified_ms.is_none_or(|m| m < 0)
        {
            return Err(Error::InvalidInput);
        }
        let size = signed(observed.size)?;
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let current = tx.query_row(
            "SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision
             FROM assets a JOIN tracks t ON t.asset_id=a.id WHERE a.id=?1",
            [&expected.id], row_asset).optional()?;
        let source = sources::read(&tx, &expected.source_id)?;
        if current.as_ref() != Some(expected)
            || !expected.available
            || !matches!(
                source.kind.as_str(),
                "mediaStore" | "directory" | "documentTree"
            )
            || source.availability != "available"
            || source.generation != generation.to_string()
        {
            return Ok(false);
        }
        tx.execute(
            "UPDATE assets SET size=?2,modified_ms=?3 WHERE id=?1",
            params![expected.id, size, observed.modified_ms],
        )?;
        tx.execute(
            "UPDATE tracks SET metadata_stale=1 WHERE asset_id=?1",
            [&expected.id],
        )?;
        tx.execute(
            "DELETE FROM original_assets WHERE asset_id=?1",
            [&expected.id],
        )?;
        tx.commit()?;
        Ok(true)
    }

    /// Durable explicit lyric selection, independent of container tag vocabulary.
    pub fn prefer_embedded_lyrics(&mut self, asset_id: &str, select: bool) -> Result<bool> {
        self.asset(asset_id)?;
        self.db.execute_batch("CREATE TABLE IF NOT EXISTS embedded_lyric_preferences(asset_id TEXT PRIMARY KEY REFERENCES assets(id) ON DELETE CASCADE)")?;
        if select {
            self.db.execute(
                "INSERT OR IGNORE INTO embedded_lyric_preferences(asset_id) VALUES(?1)",
                [asset_id],
            )?;
        }
        Ok(self.db.query_row(
            "SELECT EXISTS(SELECT 1 FROM embedded_lyric_preferences WHERE asset_id=?1)",
            [asset_id],
            |row| row.get(0),
        )?)
    }

    pub fn record_original(
        &mut self,
        expected: &Asset,
        identity: &str,
        size: u64,
        modified_ms: i64,
    ) -> Result<bool> {
        if identity.is_empty()
            || identity.len() > 4096
            || identity.contains('\0')
            || modified_ms < 0
        {
            return Err(Error::InvalidInput);
        }
        if self.asset(&expected.id)? != *expected
            || expected.observed.size != size
            || !expected
                .observed
                .modified_ms
                .is_some_and(|m| m / 1000 == modified_ms / 1000)
        {
            return Ok(false);
        }
        self.db.execute("INSERT INTO original_assets(asset_id,identity,size,modified_seconds) VALUES(?1,?2,?3,?4)
          ON CONFLICT(asset_id) DO UPDATE SET identity=excluded.identity,size=excluded.size,modified_seconds=excluded.modified_seconds",
          params![expected.id,identity,signed(size)?,modified_ms/1000])?;
        Ok(true)
    }

    /// Reuse already parsed properties only for the exact same OS-confirmed original.
    pub fn reuse_original_metadata(&mut self, asset: &Asset, generation: u64) -> Result<bool> {
        let payload: Option<String> = self.db.query_row(
            "SELECT m.payload FROM original_members own JOIN original_members peer
             ON peer.identity=own.identity AND peer.size=own.size AND peer.modified_seconds=own.modified_seconds
             JOIN tracks t ON t.asset_id=peer.asset_id JOIN track_metadata m ON m.asset_id=peer.asset_id
             WHERE own.asset_id=?1 AND peer.asset_id<>?1 AND NOT t.metadata_stale
               AND json_extract(m.payload,'$.format') IS NOT NULL ORDER BY peer.asset_id LIMIT 1",
            [&asset.id], |r| r.get(0)).optional()?;
        if let Some(payload) = payload {
            return self.store_metadata(asset, generation, &serde_json::from_str(&payload)?);
        }
        Ok(false)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn media_refresh_checks_scope_snapshot_and_generation_and_invalidates_evidence() {
        for kind in ["mediaStore", "directory"] {
            let dir = tempfile::tempdir().unwrap();
            let mut library = Library::open(dir.path().join("library.db")).unwrap();
            let source = library.register_source("Original", kind, "grant").unwrap();
            library
                .set_source_availability(&source.id, 0, "available")
                .unwrap();
            let generation = library.start_scan(&source.id).unwrap();
            let before = Observation {
                locator: "content://media/external_primary/audio/media/1".into(),
                size: 123,
                modified_ms: Some(1000),
            };
            library
                .commit_batch(&source.id, generation, 0, vec![before.clone()], true)
                .unwrap();
            let asset = library
                .asset_by_locator(&source.id, &before.locator)
                .unwrap();
            assert!(
                library
                    .record_original(&asset, &before.locator, 123, 1000)
                    .unwrap()
            );
            let after = Observation {
                size: 456,
                modified_ms: Some(2000),
                ..before.clone()
            };
            assert!(
                !library
                    .refresh_media_observation(&asset, generation + 1, &after)
                    .unwrap()
            );
            let mut stale = asset.clone();
            stale.metadata_revision += 1;
            assert!(
                !library
                    .refresh_media_observation(&stale, generation, &after)
                    .unwrap()
            );
            let wrong = Observation {
                locator: "content://media/external_primary/audio/media/2".into(),
                ..after.clone()
            };
            assert!(
                library
                    .refresh_media_observation(&asset, generation, &wrong)
                    .is_err()
            );
            assert_eq!(library.asset(&asset.id).unwrap(), asset);
            assert_eq!(
                library
                    .refresh_media_observation(&asset, generation, &after)
                    .unwrap(),
                kind == "mediaStore"
            );
            let refreshed = library.asset(&asset.id).unwrap();
            assert_eq!(
                refreshed.observed,
                if kind == "mediaStore" {
                    after.clone()
                } else {
                    before
                }
            );
            let evidence: i64 = library
                .db
                .query_row(
                    "SELECT COUNT(*) FROM original_assets WHERE asset_id=?1",
                    [&asset.id],
                    |r| r.get(0),
                )
                .unwrap();
            assert_eq!(evidence, if kind == "mediaStore" { 0 } else { 1 });
            library
                .set_source_availability(&source.id, generation, "offline")
                .unwrap();
            let epoch = library
                .source(&source.id)
                .unwrap()
                .generation
                .parse()
                .unwrap();
            assert!(
                !library
                    .refresh_media_observation(&refreshed, epoch, &after)
                    .unwrap()
            );
            assert_eq!(library.asset(&asset.id).unwrap(), refreshed);
        }
    }

    #[test]
    fn v12_upgrade_preserves_records_and_rolls_back_schema_conflicts() {
        for conflict in [false, true] {
            let dir = tempfile::tempdir().unwrap();
            let path = dir.path().join("library.db");
            let mut lib = Library::open(&path).unwrap();
            let source = lib.create_source().unwrap();
            let generation = lib.start_scan(&source).unwrap();
            lib.commit_batch(
                &source,
                generation,
                0,
                vec![Observation {
                    locator: "original.flac".into(),
                    size: 123,
                    modified_ms: Some(1000),
                }],
                true,
            )
            .unwrap();
            let before = lib.page(&source, None, 1).unwrap();
            lib.db.execute_batch("DROP INDEX playlists_library_order; ALTER TABLE playlists DROP COLUMN library_position; DROP VIEW favorite_assets; DROP VIEW visible_assets; DROP VIEW original_members; DROP TABLE original_assets; PRAGMA user_version=12;").unwrap();
            if conflict {
                lib.db
                    .execute_batch("CREATE TABLE original_assets(keep TEXT);")
                    .unwrap();
            }
            drop(lib);
            if conflict {
                assert!(Library::open(&path).is_err());
                let db = Connection::open(&path).unwrap();
                assert_eq!(
                    db.pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
                        .unwrap(),
                    12
                );
                assert!(db.prepare("SELECT keep FROM original_assets").is_ok());
                db.execute_batch("DROP TABLE original_assets;").unwrap();
            }
            let lib = Library::open(&path).unwrap();
            assert_eq!(lib.page(&source, None, 1).unwrap(), before);
        }
    }

    #[test]
    fn same_original_keeps_ids_queues_collections_and_quality_with_available_fallback() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("library.db");
        let mut lib = Library::open(&path).unwrap();
        let mut assets = Vec::new();
        let mut sources = Vec::new();
        for (kind, locator, modified) in [
            ("documentTree", "content://documents/song", 1234),
            (
                "mediaStore",
                "content://media/external_primary/audio/media/1",
                1000,
            ),
        ] {
            let s = lib.register_source(kind, kind, locator).unwrap();
            lib.set_source_availability(&s.id, 0, "available").unwrap();
            let generation = lib.start_scan(&s.id).unwrap();
            lib.commit_batch(
                &s.id,
                generation,
                0,
                vec![Observation {
                    locator: locator.into(),
                    size: 123,
                    modified_ms: Some(modified),
                }],
                true,
            )
            .unwrap();
            assets.push(lib.page(&s.id, None, 1).unwrap().remove(0));
            sources.push(s.id);
        }
        let old = &assets[0];
        let media = &assets[1];
        let rich = json!({"status":"parsed","title":"Same song","artists":["Artist"],"album":"Album",
          "fileName":"Song.flac","format":"FLAC","codec":"FLAC","sampleRate":96000,"bitDepth":24,"channels":2,"quality":"HR"});
        lib.store_metadata(old, lib.progress(&sources[0]).unwrap().generation, &rich)
            .unwrap();
        lib.set_favorite(&old.track_id, &old.id, true).unwrap();
        let playlist = lib.create_playlist("Existing playlist").unwrap();
        lib.set_playlist_track(&playlist.id, &old.track_id, &old.id, true)
            .unwrap();
        // Until the OS confirms correspondence, titles/sizes never deduplicate.
        assert_eq!(lib.all_metadata_page(None, None, 10).unwrap().len(), 2);
        for asset in &assets {
            assert!(
                lib.record_original(
                    &lib.asset(&asset.id).unwrap(),
                    &media.observed.locator,
                    123,
                    1000
                )
                .unwrap()
            );
        }
        assert!(
            lib.reuse_original_metadata(media, lib.progress(&sources[1]).unwrap().generation)
                .unwrap()
        );
        assert_eq!(
            lib.track_details(&media.id).unwrap()["metadata"]["quality"],
            "HR"
        );
        assert_eq!(
            lib.all_metadata_page(None, None, 1).unwrap()[0].asset.id,
            old.id
        );
        assert_eq!(
            lib.browse_index(&json!({})).unwrap()["entries"]
                .as_array()
                .unwrap()
                .len(),
            1
        );
        assert_eq!(
            lib.browse_playback(None, None).unwrap()["tracks"]
                .as_array()
                .unwrap()
                .len(),
            1
        );
        assert_eq!(lib.collection_index("artists", None, 10).unwrap().len(), 1);
        assert_eq!(lib.metadata_page(&sources[1], None, 10).unwrap().len(), 1);
        assert_eq!(lib.favorite_count().unwrap(), 1);
        assert!(lib.is_favorite(&media.track_id).unwrap());
        assert_eq!(lib.all_favorites_page(None, None, 10).unwrap().len(), 1);
        assert_eq!(
            lib.playlist_page(&playlist.id, 0, 10).unwrap()[0]
                .entry
                .asset
                .id,
            old.id
        );
        // Both preexisting queue identities still resolve, without retargeting.
        for asset in &assets {
            assert_eq!(lib.asset(&asset.id).unwrap().track_id, asset.track_id);
        }
        lib.set_source_availability(
            &sources[0],
            lib.progress(&sources[0]).unwrap().generation,
            "offline",
        )
        .unwrap();
        assert_eq!(
            lib.all_metadata_page(None, None, 10).unwrap()[0].asset.id,
            media.id
        );
        assert!(lib.all_metadata_page(None, None, 10).unwrap()[0].favorite);
        lib.set_favorite(&media.track_id, &media.id, false).unwrap();
        assert_eq!(lib.favorite_count().unwrap(), 0);
        drop(lib);
        let mut lib = Library::open(&path).unwrap();
        assert_eq!(lib.all_metadata_page(None, None, 10).unwrap().len(), 1);
        // A changed observation invalidates correspondence, even if a media ID is reused.
        let generation = lib.start_scan(&sources[1]).unwrap();
        lib.commit_batch(
            &sources[1],
            generation,
            0,
            vec![Observation {
                locator: media.observed.locator.clone(),
                size: 124,
                modified_ms: Some(2000),
            }],
            true,
        )
        .unwrap();
        assert_eq!(lib.all_metadata_page(None, None, 10).unwrap().len(), 2);
        assert!(
            !lib.record_original(
                &lib.asset(&media.id).unwrap(),
                &media.observed.locator,
                123,
                1000
            )
            .unwrap()
        );
    }
}
