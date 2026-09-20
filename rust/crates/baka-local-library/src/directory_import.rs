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
        let scan = DirectoryScan::open(root).map_err(Error::DirectoryIo)?;
        let generation = library.start_scan(source)?;
        Ok(Self {
            source: source.to_owned(),
            generation,
            sequence: 0,
            scan,
            pending: None,
            ended: false,
        })
    }
    pub fn generation(&self) -> u64 {
        self.generation
    }
    pub fn step(&mut self, library: &mut Library, budget: usize) -> Result<ImportStep> {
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
        let batch = self.pending.as_ref().unwrap();
        let result = ImportStep {
            examined: batch.examined,
            skipped: batch.skipped,
            imported: batch.observations.len(),
            complete: batch.complete,
        };
        if !batch.observations.is_empty() || batch.complete {
            // Keep the exact batch on any SQL error. Never advance read_dir
            // again until this transaction succeeds or the session is cancelled.
            library.commit_batch(
                &self.source,
                self.generation,
                self.sequence,
                batch.observations.clone(),
                batch.complete,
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
