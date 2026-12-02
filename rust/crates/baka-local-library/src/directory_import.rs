//! A pull-driven directory import. The application must serialize access to the
//! library and session; each step performs at most one bounded enumeration batch.
use crate::{
    Error, Library, Result,
    directory::{DirectoryBatch, DirectoryScan},
};
use baka_core::local_library::{ImportError, MAX_BATCH_SIZE};
use std::path::Path;

pub struct DirectoryImport {
    source: String,
    generation: u64,
    sequence: u64,
    scan: DirectoryScan,
    pending: Option<DirectoryBatch>,
    ended: bool,
    materialized_only: bool,
}
#[derive(Debug, PartialEq, Eq)]
pub struct ImportStep {
    pub examined: usize,
    pub skipped: usize,
    pub imported: usize,
    pub complete: bool,
}
impl DirectoryImport {
    /// The caller resolves an explicitly authorized directory reference. This
    /// module does not interpret grant_ref as a path or acquire OS permissions.
    pub fn start(library: &mut Library, source: &str, root: &Path) -> Result<Self> {
        let descriptor = library.source(source)?;
        if descriptor.kind != "directory" {
            return Err(Error::InvalidInput);
        }
        if descriptor.availability != "available" {
            return Err(Error::SourceUnavailable);
        }
        let materialized_only = descriptor
            .grant_ref
            .as_deref()
            .is_some_and(|grant| grant.starts_with(crate::directory::IOS_DIRECTORY_GRANT_PREFIX));
        let mut scan = if materialized_only {
            DirectoryScan::open_materialized(root)
        } else {
            DirectoryScan::open(root)
        }
        .map_err(Error::DirectoryIo)?;
        if descriptor.grant_ref.as_deref() == Some(crate::directory::IOS_COPIED_MUSIC_GRANT) {
            // Keep an indexed representative when repairing old UUID batches.
            // Favorites/playlist members take precedence over unused duplicates.
            let mut statement = library.db.prepare(
                "SELECT a.locator FROM assets a JOIN tracks t ON t.asset_id=a.id
                 WHERE a.source_id=?1 ORDER BY
                 (EXISTS(SELECT 1 FROM favorites f WHERE f.track_id=t.id) OR
                  EXISTS(SELECT 1 FROM playlist_entries p WHERE p.track_id=t.id)) DESC,
                 a.rowid",
            )?;
            let paths = statement
                .query_map([source], |row| row.get::<_, String>(0))?
                .collect::<std::result::Result<Vec<_>, _>>()?;
            scan.deduplicate_copies(paths);
        }
        let generation = library.start_scan(source)?;
        Ok(Self {
            source: source.to_owned(),
            generation,
            sequence: 0,
            scan,
            pending: None,
            ended: false,
            materialized_only,
        })
    }
    pub fn generation(&self) -> u64 {
        self.generation
    }
    pub fn requires_materialization(&self) -> bool {
        self.materialized_only
    }
    pub fn step(&mut self, library: &mut Library, budget: usize) -> Result<ImportStep> {
        self.step_validated(library, budget, |_| true)
    }
    pub fn step_validated(
        &mut self,
        library: &mut Library,
        budget: usize,
        mut accept: impl FnMut(&baka_core::local_library::Observation) -> bool,
    ) -> Result<ImportStep> {
        self.step_checked(library, budget, |observation| Ok(accept(observation)))
    }
    /// An unreadable/provider-backed candidate is different from invalid audio:
    /// abort without publishing the completion that removes unseen members.
    pub fn step_checked(
        &mut self,
        library: &mut Library,
        budget: usize,
        mut accept: impl FnMut(&baka_core::local_library::Observation) -> std::io::Result<bool>,
    ) -> Result<ImportStep> {
        if budget == 0 || budget > MAX_BATCH_SIZE {
            return Err(Error::InvalidInput);
        }
        if self.ended {
            return Err(ImportError::NotRunning.into());
        }
        let progress = library.progress(&self.source)?;
        if progress.generation != self.generation {
            self.stop();
            return Err(ImportError::StaleGeneration.into());
        }
        if progress.state == "paused" {
            return Err(ImportError::NotRunning.into());
        }
        if progress.state != "running" {
            self.stop();
            return Err(ImportError::NotRunning.into());
        }
        if progress.next_sequence != self.sequence {
            self.stop();
            return Err(ImportError::CursorMismatch.into());
        }
        if self.pending.is_none() {
            match self.scan.next_batch(budget) {
                Ok(batch) => self.pending = Some(batch),
                Err(error) => {
                    self.stop();
                    // Failure to persist the terminal state is surfaced rather
                    // than treating an incomplete enumeration as success.
                    library.fail(&self.source, self.generation)?;
                    return Err(Error::DirectoryIo(error));
                }
            }
        }
        let batch = self.pending.as_mut().unwrap();
        let mut retained = Vec::new();
        let mut locations = Vec::new();
        for (observation, location) in batch.observations.iter().zip(&batch.locations) {
            let accepted = match accept(observation) {
                Ok(accepted) => accepted,
                Err(error) => {
                    self.stop();
                    library.fail(&self.source, self.generation)?;
                    return Err(Error::DirectoryIo(error));
                }
            };
            if accepted {
                retained.push(observation.clone());
                locations.push(location.clone());
            } else {
                batch.skipped += 1;
            }
        }
        batch.observations = retained;
        batch.locations = locations;
        let result = ImportStep {
            examined: batch.examined,
            skipped: batch.skipped,
            imported: batch.observations.len(),
            complete: batch.complete,
        };
        if !batch.observations.is_empty() || batch.complete {
            // Keep the exact batch on any SQL error. Never advance read_dir
            // again until this transaction succeeds or the session is cancelled.
            library.commit_copied_directory_batch(
                &self.source,
                self.generation,
                self.sequence,
                batch.observations.clone(),
                batch.complete,
                crate::DirectoryEvidence {
                    locations: &batch.locations,
                    duplicates: if batch.complete {
                        self.scan.copy_duplicates()
                    } else {
                        &[]
                    },
                },
            )?;
            self.sequence += 1;
        }
        self.pending = None;
        if result.complete {
            self.stop();
        }
        Ok(result)
    }
    pub fn pause(&mut self, library: &mut Library) -> Result<()> {
        if self.ended {
            return Err(ImportError::NotRunning.into());
        }
        library.pause(&self.source, self.generation)
    }
    pub fn resume(&mut self, library: &mut Library) -> Result<()> {
        if self.ended {
            return Err(ImportError::NotRunning.into());
        }
        library.resume(&self.source, self.generation)
    }
    pub fn cancel(&mut self, library: &mut Library) -> Result<()> {
        // Keep an active session retryable if durable cancellation fails.
        if self.ended {
            return Err(ImportError::NotRunning.into());
        }
        library.cancel(&self.source, self.generation)?;
        self.stop();
        Ok(())
    }
    fn stop(&mut self) {
        self.scan.cancel();
        self.pending = None;
        self.ended = true;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn copied_music_reimport_and_old_batches_remain_26_after_source_removal() {
        let media = tempfile::tempdir().unwrap();
        let storage = tempfile::tempdir().unwrap();
        let mut library = Library::open(storage.path().join("library.db")).unwrap();
        let grant = crate::directory::IOS_COPIED_MUSIC_GRANT;
        let source = library
            .register_source("Copies", "directory", grant)
            .unwrap()
            .id;
        library
            .set_source_availability(&source, 0, "available")
            .unwrap();
        for batch in 0..4 {
            let directory = media.path().join(format!("batch-{batch}"));
            std::fs::create_dir(&directory).unwrap();
            for song in 0..26u8 {
                std::fs::write(directory.join(format!("{song}.flac")), [song; 64]).unwrap();
            }
            let mut scan = DirectoryImport::start(&mut library, &source, media.path()).unwrap();
            let mut imported = 0;
            loop {
                let step = scan.step(&mut library, 3).unwrap();
                imported += step.imported;
                if step.complete {
                    break;
                }
            }
            assert_eq!(imported, 26);
            assert_eq!(library.page(&source, None, 100).unwrap().len(), 26);
        }
        library.remove_source(&source).unwrap();
        let source = library
            .register_source("Copies", "directory", grant)
            .unwrap()
            .id;
        library
            .set_source_availability(&source, 0, "available")
            .unwrap();
        let mut scan = DirectoryImport::start(&mut library, &source, media.path()).unwrap();
        while !scan.step(&mut library, 1).unwrap().complete {}
        assert_eq!(library.page(&source, None, 100).unwrap().len(), 26);
        // Copies are retained on disk. Index repair must never delete audio.
        assert_eq!(
            std::fs::read_dir(media.path().join("batch-0"))
                .unwrap()
                .count(),
            26
        );
    }

    #[test]
    fn copied_music_repair_keeps_existing_favorite_identity_and_distinct_bytes() {
        let media = tempfile::tempdir().unwrap();
        let storage = tempfile::tempdir().unwrap();
        let mut library = Library::open(storage.path().join("library.db")).unwrap();
        let source = library
            .register_source(
                "Copies",
                "directory",
                crate::directory::IOS_COPIED_MUSIC_GRANT,
            )
            .unwrap()
            .id;
        library
            .set_source_availability(&source, 0, "available")
            .unwrap();
        let original = media.path().join("original.flac");
        let duplicate = media.path().join("renamed.flac");
        std::fs::write(&original, [1; 64]).unwrap();
        std::fs::write(&duplicate, [1; 64]).unwrap();
        let original = std::fs::canonicalize(original).unwrap();
        let duplicate = std::fs::canonicalize(duplicate).unwrap();
        // Simulate a pre-fix index with both physical copies.
        let generation = library.start_scan(&source).unwrap();
        library
            .commit_batch(
                &source,
                generation,
                0,
                vec![
                    baka_core::local_library::Observation {
                        locator: original.to_str().unwrap().into(),
                        size: 64,
                        modified_ms: None,
                    },
                    baka_core::local_library::Observation {
                        locator: duplicate.to_str().unwrap().into(),
                        size: 64,
                        modified_ms: None,
                    },
                ],
                true,
            )
            .unwrap();
        let favorite = library
            .page(&source, None, 100)
            .unwrap()
            .into_iter()
            .find(|a| a.observed.locator == duplicate.to_str().unwrap())
            .unwrap();
        library
            .set_favorite(&favorite.track_id, &favorite.id, true)
            .unwrap();
        let playlist = library
            .create_playlist_with_track("Keep", &favorite.track_id, &favorite.id)
            .unwrap();
        let kept = library
            .page(&source, None, 100)
            .unwrap()
            .into_iter()
            .find(|a| a.observed.locator == original.to_str().unwrap())
            .unwrap();
        let other_playlist = library
            .create_playlist_with_track("Other", &kept.track_id, &kept.id)
            .unwrap();
        let other = media.path().join("other");
        std::fs::create_dir(&other).unwrap();
        std::fs::write(other.join("original.flac"), [2; 64]).unwrap();
        for pass in 0..2 {
            let mut scan = DirectoryImport::start(&mut library, &source, media.path()).unwrap();
            if pass == 0 {
                library.db.execute_batch("CREATE TRIGGER fail_copy_repair BEFORE DELETE ON assets BEGIN SELECT RAISE(ABORT,'fixture'); END;").unwrap();
                loop {
                    match scan.step(&mut library, 1) {
                        Err(Error::Sql(_)) => break,
                        Ok(step) => assert!(!step.complete),
                        Err(error) => panic!("unexpected failure: {error}"),
                    }
                }
                assert!(library.is_favorite(&favorite.track_id).unwrap());
                assert!(!library.is_favorite(&kept.track_id).unwrap());
                assert_eq!(library.playlist(&playlist.id).unwrap().track_count, 1);
                library
                    .db
                    .execute_batch("DROP TRIGGER fail_copy_repair")
                    .unwrap();
            }
            while !scan.step(&mut library, 1).unwrap().complete {}
            let assets = library.page(&source, None, 100).unwrap();
            assert_eq!(assets.len(), 2);
            assert!(assets.iter().any(|a| a.id == kept.id));
            assert!(library.is_favorite(&kept.track_id).unwrap());
            assert_eq!(library.playlist(&playlist.id).unwrap().track_count, 1);
            assert_eq!(library.playlist(&other_playlist.id).unwrap().track_count, 1);
        }
        // External original directories retain separate identical source files.
        let external = library
            .register_source("Originals", "directory", "external")
            .unwrap()
            .id;
        library
            .set_source_availability(&external, 0, "available")
            .unwrap();
        let mut scan = DirectoryImport::start(&mut library, &external, media.path()).unwrap();
        while !scan.step(&mut library, 2).unwrap().complete {}
        assert_eq!(library.page(&external, None, 100).unwrap().len(), 3);
    }
    #[test]
    fn ios_placeholder_rescan_failure_preserves_existing_favorite_and_playlist() {
        let media = tempfile::tempdir().unwrap();
        let storage = tempfile::tempdir().unwrap();
        let database = storage.path().join("library.db");
        let mut library = Library::open(&database).unwrap();
        let source = library
            .register_source(
                "Files",
                "directory",
                &format!("{}fixture", crate::directory::IOS_DIRECTORY_GRANT_PREFIX),
            )
            .unwrap();
        library
            .set_source_availability(&source.id, 0, "available")
            .unwrap();
        let original = media.path().join("song.flac");
        std::fs::write(&original, [0]).unwrap();
        let mut first = DirectoryImport::start(&mut library, &source.id, media.path()).unwrap();
        assert!(first.requires_materialization());
        while !first.step(&mut library, 1).unwrap().complete {}
        let asset = library.page(&source.id, None, 10).unwrap().remove(0);
        library
            .set_favorite(&asset.track_id, &asset.id, true)
            .unwrap();
        let playlist = library
            .create_playlist_with_track("Keep", &asset.track_id, &asset.id)
            .unwrap();
        std::fs::rename(&original, media.path().join(".song.flac.icloud")).unwrap();
        let mut second = DirectoryImport::start(&mut library, &source.id, media.path()).unwrap();
        assert!(matches!(
            second.step(&mut library, 1),
            Err(Error::DirectoryIo(_))
        ));
        assert_eq!(library.progress(&source.id).unwrap().state, "failed");
        assert!(second.step(&mut library, 1).is_err());
        drop(library);
        let library = Library::open(&database).unwrap();
        let unchanged = library.page(&source.id, None, 10).unwrap().remove(0);
        assert_eq!(unchanged.id, asset.id);
        assert!(unchanged.available);
        assert!(library.is_favorite(&asset.track_id).unwrap());
        assert_eq!(library.playlist(&playlist.id).unwrap().track_count, 1);
    }

    #[test]
    fn admission_io_failure_never_commits_completion_or_removes_previous_members() {
        let (media, _storage, mut library, source) = setup();
        std::fs::write(media.path().join("song.flac"), [0]).unwrap();
        let mut first = DirectoryImport::start(&mut library, &source, media.path()).unwrap();
        while !first.step(&mut library, 1).unwrap().complete {}
        let asset = library.page(&source, None, 10).unwrap().remove(0);
        let mut second = DirectoryImport::start(&mut library, &source, media.path()).unwrap();
        assert!(
            second
                .step_checked(&mut library, 1, |_| Err(std::io::Error::new(
                    std::io::ErrorKind::PermissionDenied,
                    "Provider access revoked"
                )))
                .is_err()
        );
        assert_eq!(library.progress(&source).unwrap().state, "failed");
        assert!(
            library
                .page(&source, None, 10)
                .unwrap()
                .iter()
                .any(|a| a.id == asset.id && a.available)
        );
        assert!(second.step(&mut library, 1).is_err());
    }
    fn setup() -> (tempfile::TempDir, tempfile::TempDir, Library, String) {
        let media = tempfile::tempdir().unwrap();
        let storage = tempfile::tempdir().unwrap();
        let mut library = Library::open(storage.path().join("local_library.db")).unwrap();
        let source = library
            .register_source("Music", "directory", "test-grant")
            .unwrap();
        library
            .set_source_availability(&source.id, 0, "available")
            .unwrap();
        (media, storage, library, source.id)
    }
    #[test]
    fn admission_retry_rechecks_disappeared_candidates_without_creating_missing_assets() {
        let (media, _storage, mut library, source) = setup();
        let path = media.path().join("one.flac");
        std::fs::write(&path, [0]).unwrap();
        let mut session = DirectoryImport::start(&mut library, &source, media.path()).unwrap();
        library.db.execute_batch("CREATE TRIGGER deny_directory BEFORE INSERT ON asset_directories BEGIN SELECT RAISE(ABORT,'fixture'); END;").unwrap();
        assert!(
            session
                .step_validated(&mut library, 1, |item| std::path::Path::new(&item.locator)
                    .is_file())
                .is_err()
        );
        std::fs::remove_file(path).unwrap();
        library
            .db
            .execute_batch("DROP TRIGGER deny_directory;")
            .unwrap();
        let retry = session
            .step_validated(&mut library, 1, |item| {
                std::path::Path::new(&item.locator).is_file()
            })
            .unwrap();
        assert_eq!(retry.imported, 0);
        assert_eq!(retry.skipped, 1);
        if !retry.complete {
            assert!(
                session
                    .step_validated(&mut library, 1, |_| false)
                    .unwrap()
                    .complete
            );
        }
        assert!(library.page(&source, None, 10).unwrap().is_empty());
        assert_eq!(library.progress(&source).unwrap().state, "complete");
    }
    #[test]
    fn directory_failure_retries_exact_batch_and_preserves_evidence_after_reopen() {
        let (media, storage, mut library, source) = setup();
        std::fs::write(media.path().join("one.flac"), [0]).unwrap();
        let mut session = DirectoryImport::start(&mut library, &source, media.path()).unwrap();
        library.db.execute_batch("CREATE TRIGGER deny_directory BEFORE INSERT ON asset_directories BEGIN SELECT RAISE(ABORT,'fixture'); END;").unwrap();
        assert!(session.step(&mut library, 1).is_err());
        assert!(library.page(&source, None, 10).unwrap().is_empty());
        assert_eq!(library.progress(&source).unwrap().next_sequence, 0);
        assert_eq!(
            library
                .db
                .query_row::<i64, _, _>("SELECT COUNT(*) FROM album_memberships", [], |r| r.get(0))
                .unwrap(),
            0
        );
        library
            .db
            .execute_batch("DROP TRIGGER deny_directory;")
            .unwrap();
        assert_eq!(session.step(&mut library, 1).unwrap().imported, 1);
        while !session.step(&mut library, 1).unwrap().complete {}
        let asset = library.page(&source, None, 1).unwrap().remove(0);
        drop(session);
        drop(library);
        let mut library = Library::open(storage.path().join("local_library.db")).unwrap();
        let (id, relative): (String, String) = library
            .db
            .query_row(
                "SELECT directory_id,relative_directory FROM asset_directories WHERE asset_id=?1",
                [&asset.id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        assert_eq!(
            std::path::PathBuf::from(id),
            media.path().canonicalize().unwrap()
        );
        assert!(relative.is_empty());
        std::fs::remove_file(media.path().join("one.flac")).unwrap();
        let mut session = DirectoryImport::start(&mut library, &source, media.path()).unwrap();
        assert!(session.step(&mut library, 1).unwrap().complete);
        assert!(matches!(library.asset(&asset.id), Err(Error::AssetMissing)));
        assert_eq!(
            library
                .db
                .query_row::<i64, _, _>("SELECT COUNT(*) FROM asset_directories", [], |r| r.get(0))
                .unwrap(),
            0
        );
    }

    #[test]
    fn directory_replay_checks_evidence_and_invalid_pairing_is_rejected() {
        let (media, _storage, mut library, source) = setup();
        std::fs::write(media.path().join("one.flac"), [0]).unwrap();
        let mut scan = DirectoryScan::open(media.path()).unwrap();
        let batch = scan.next_batch(1).unwrap();
        let generation = library.start_scan(&source).unwrap();
        assert!(
            library
                .commit_directory_batch(
                    &source,
                    generation,
                    0,
                    batch.observations.clone(),
                    false,
                    &[]
                )
                .is_err()
        );
        assert_eq!(
            library
                .commit_directory_batch(
                    &source,
                    generation,
                    0,
                    batch.observations.clone(),
                    false,
                    &batch.locations
                )
                .unwrap(),
            crate::Commit::Applied
        );
        assert_eq!(
            library
                .commit_directory_batch(
                    &source,
                    generation,
                    0,
                    batch.observations.clone(),
                    false,
                    &batch.locations
                )
                .unwrap(),
            crate::Commit::Replayed
        );
        let mut different = batch.locations.clone();
        different[0].relative_directory = "different".into();
        assert!(matches!(
            library.commit_directory_batch(
                &source,
                generation,
                0,
                batch.observations,
                false,
                &different
            ),
            Err(Error::ReplayMismatch)
        ));
    }

    #[test]
    fn v8_directory_migration_is_atomic_and_does_not_guess_old_parents() {
        for conflict in [false, true] {
            let (_media, storage, library, _source) = setup();
            library
                .db
                .execute_batch("DROP INDEX playlists_library_order; ALTER TABLE playlists DROP COLUMN library_position; DROP VIEW favorite_assets; DROP VIEW visible_assets; DROP VIEW original_members; DROP TABLE original_assets; DROP TABLE directory_roots; DROP TABLE asset_directories; PRAGMA user_version=8;")
                .unwrap();
            if conflict {
                library
                    .db
                    .execute_batch("CREATE INDEX asset_directories_source ON assets(id);")
                    .unwrap();
            }
            drop(library);
            let path = storage.path().join("local_library.db");
            if conflict {
                assert!(Library::open(&path).is_err());
                let db = rusqlite::Connection::open(path).unwrap();
                assert_eq!(
                    db.pragma_query_value::<i64, _>(None, "user_version", |r| r.get(0))
                        .unwrap(),
                    8
                );
                assert!(db.prepare("SELECT * FROM asset_directories").is_err());
            } else {
                let library = Library::open(path).unwrap();
                assert_eq!(
                    library
                        .db
                        .query_row::<i64, _, _>("SELECT COUNT(*) FROM asset_directories", [], |r| r
                            .get(0))
                        .unwrap(),
                    0
                );
            }
        }
    }

    #[test]
    fn real_tree_pause_resume_and_complete_are_transactional() {
        let (media, _storage, mut library, source) = setup();
        std::fs::write(media.path().join("song.flac"), [0, 1, 2]).unwrap();
        std::fs::write(media.path().join("cover.jpg"), [0]).unwrap();
        let mut session = DirectoryImport::start(&mut library, &source, media.path()).unwrap();
        session.pause(&mut library).unwrap();
        assert!(session.step(&mut library, 1).is_err());
        assert!(library.page(&source, None, 10).unwrap().is_empty());
        session.resume(&mut library).unwrap();
        let mut examined = 0;
        loop {
            let step = session.step(&mut library, 1).unwrap();
            examined += step.examined;
            if step.complete {
                break;
            }
        }
        assert_eq!(examined, 2);
        assert_eq!(library.page(&source, None, 10).unwrap().len(), 1);
        assert_eq!(library.progress(&source).unwrap().state, "complete");
        assert!(session.step(&mut library, 1).is_err());
    }
    #[test]
    fn sql_failure_retries_pending_observation_not_the_next_file() {
        let (media, _storage, mut library, source) = setup();
        let file = media.path().join("a.flac");
        std::fs::write(&file, [0, 1]).unwrap();
        let mut session = DirectoryImport::start(&mut library, &source, media.path()).unwrap();
        library.db.execute_batch("CREATE TRIGGER injected BEFORE INSERT ON assets BEGIN SELECT RAISE(ABORT,'disk failure'); END;").unwrap();
        assert!(session.step(&mut library, 1).is_err());
        assert!(session.pending.is_some());
        assert_eq!(library.progress(&source).unwrap().next_sequence, 0);
        // The retry uses the observation already enumerated, not a second scan.
        std::fs::write(&file, [0, 1, 2, 3]).unwrap();
        library.db.execute_batch("DROP TRIGGER injected").unwrap();
        assert_eq!(session.step(&mut library, 1).unwrap().imported, 1);
        assert_eq!(library.page(&source, None, 1).unwrap()[0].observed.size, 2);
        assert!(session.step(&mut library, 1).unwrap().complete);
    }
    #[test]
    fn cancel_keeps_partial_assets_and_old_generation_never_finishes_new_scan() {
        let (media, _storage, mut library, source) = setup();
        std::fs::write(media.path().join("a.mp3"), [0]).unwrap();
        let mut session = DirectoryImport::start(&mut library, &source, media.path()).unwrap();
        session.step(&mut library, 1).unwrap();
        session.cancel(&mut library).unwrap();
        assert!(session.step(&mut library, 1).is_err());
        assert!(library.page(&source, None, 1).unwrap()[0].available);
        let mut old = DirectoryImport::start(&mut library, &source, media.path()).unwrap();
        let mut new = DirectoryImport::start(&mut library, &source, media.path()).unwrap();
        assert!(matches!(
            old.step(&mut library, 1),
            Err(Error::Policy(ImportError::StaleGeneration))
        ));
        assert_eq!(
            library.progress(&source).unwrap().generation,
            new.generation()
        );
        while !new.step(&mut library, 1).unwrap().complete {}
    }
    #[test]
    fn unavailable_and_wrong_kind_sources_do_not_start_enumeration() {
        let (media, _storage, mut library, source) = setup();
        library
            .set_source_availability(&source, 1, "offline")
            .unwrap();
        assert!(matches!(
            DirectoryImport::start(&mut library, &source, media.path()),
            Err(Error::SourceUnavailable)
        ));
        let manual = library.create_source().unwrap();
        assert!(matches!(
            DirectoryImport::start(&mut library, &manual, media.path()),
            Err(Error::InvalidInput)
        ));
        assert_eq!(library.progress(&manual).unwrap().generation, 0);
    }
}
