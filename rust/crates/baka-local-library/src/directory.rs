//! Incremental filesystem enumeration for explicitly selected local directories.
//! This is a desktop/path adapter, not an Android content-URI or iOS grant API.
use baka_core::local_library::{MAX_BATCH_SIZE, Observation};
use sha2::{Digest, Sha256};
use std::{
    fs::{self, ReadDir},
    io,
    path::{Path, PathBuf},
    time::UNIX_EPOCH,
};

const MAX_DEPTH: usize = 64;
pub const IOS_COPIED_MUSIC_GRANT: &str = "ios-music-copies-v1";
pub const IOS_DIRECTORY_GRANT_PREFIX: &str = "ios-music-directory-v1:";

/// Coordinate the read, then reject any remaining known placeholder before
/// opening/descending, so a partial tree never becomes an empty rescan.
pub fn materialized_metadata(path: &Path) -> io::Result<fs::Metadata> {
    baka_original_io::with_read(path, materialized_metadata_uncoordinated)
}
fn materialized_metadata_uncoordinated(path: &Path) -> io::Result<fs::Metadata> {
    let metadata = fs::symlink_metadata(path)?;
    let placeholder = path.extension().is_some_and(|ext| {
        ext.to_str()
            .is_some_and(|ext| ext.eq_ignore_ascii_case("icloud"))
    });
    #[cfg(target_vendor = "apple")]
    let dataless = {
        use std::os::darwin::fs::MetadataExt;
        // Darwin SF_DATALESS: see Apple TN3150 and xnu bsd/sys/stat.h.
        metadata.st_flags() & 0x4000_0000 != 0
    };
    #[cfg(not(target_vendor = "apple"))]
    let dataless = false;
    if placeholder || dataless {
        return Err(io::Error::new(
            io::ErrorKind::WouldBlock,
            "Original files are not downloaded",
        ));
    }
    Ok(metadata)
}

/// Parent evidence captured during enumeration, not parsed from an asset URI.
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DirectoryLocation {
    pub locator: String,
    /// Absolute parent path or OS document URI, scoped by source ID.
    pub directory_id: String,
    /// Relative display path; empty denotes the selected root itself.
    pub relative_directory: String,
}

#[derive(Debug)]
pub struct DirectoryBatch {
    pub observations: Vec<Observation>,
    /// One entry per observation, in the same order; never includes skipped files.
    pub locations: Vec<DirectoryLocation>,
    /// True only after every directory iterator finished successfully.
    pub complete: bool,
    pub examined: usize,
    pub skipped: usize,
}

pub struct DirectoryScan {
    stack: Vec<ReadDir>,
    root: PathBuf,
    terminal: bool,
    materialized_only: bool,
    scope: Option<baka_original_io::scope::ScopeLease>,
    copies: Option<CopyIdentity>,
}

#[derive(Default)]
struct CopyIdentity {
    preferred: std::collections::VecDeque<PathBuf>,
    seen: std::collections::HashMap<[u8; 32], PathBuf>,
    paths: std::collections::HashSet<PathBuf>,
    duplicates: Vec<(String, String)>,
}

fn content_hash(path: &Path) -> io::Result<[u8; 32]> {
    use io::Read;
    let mut file = fs::File::open(path)?;
    let mut hash = Sha256::new();
    let mut buffer = [0; 64 * 1024];
    loop {
        let read = file.read(&mut buffer)?;
        if read == 0 {
            break;
        }
        hash.update(&buffer[..read]);
    }
    Ok(hash.finalize().into())
}
impl DirectoryScan {
    pub(crate) fn copy_duplicates(&self) -> &[(String, String)] {
        self.copies
            .as_ref()
            .map_or(&[], |copies| copies.duplicates.as_slice())
    }
    pub(crate) fn deduplicate_copies(&mut self, preferred: Vec<String>) {
        self.copies = Some(CopyIdentity {
            preferred: preferred.into_iter().map(PathBuf::from).collect(),
            ..Default::default()
        });
    }
    /// Caller owns user selection/permission and source registration. No network
    /// path detection or sandbox enforcement is claimed by this low-level API.
    pub fn open(root: &Path) -> io::Result<Self> {
        Self::open_with_policy(root, false)
    }
    pub fn open_materialized(root: &Path) -> io::Result<Self> {
        Self::open_with_policy(root, true)
    }
    fn open_with_policy(root: &Path, materialized_only: bool) -> io::Result<Self> {
        if materialized_only {
            baka_original_io::with_read(root, |root| Self::open_uncoordinated(root, true))
        } else {
            Self::open_uncoordinated(root, false)
        }
    }
    fn open_uncoordinated(root: &Path, materialized_only: bool) -> io::Result<Self> {
        if !root.is_absolute() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "absolute directory required",
            ));
        }
        let scope = baka_original_io::scope::acquire(root)?;
        let metadata = if materialized_only {
            materialized_metadata(root)?
        } else {
            fs::symlink_metadata(root)?
        };
        if metadata.file_type().is_symlink() || !metadata.is_dir() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "plain directory required",
            ));
        }
        let root = root.canonicalize()?;
        Ok(Self {
            stack: if has_nomedia(&root)? {
                Vec::new()
            } else {
                vec![fs::read_dir(&root)?]
            },
            root,
            terminal: false,
            materialized_only,
            scope: Some(scope),
            copies: None,
        })
    }
    pub fn cancel(&mut self) {
        self.stack.clear();
        self.scope.take();
        self.terminal = true;
    }

    /// Budget counts directory entries, not just matching audio candidates, so
    /// large non-audio trees yield too. Empty non-final batches are progress
    /// only; do not submit them to Library::commit_batch. Cancellation is checked
    /// between calls, never while a blocking OS read_dir operation is in flight.
    pub fn next_batch(&mut self, budget: usize) -> io::Result<DirectoryBatch> {
        if self.terminal {
            return Err(io::Error::other("directory scan finished or cancelled"));
        }
        if budget == 0 || budget > MAX_BATCH_SIZE {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "invalid enumeration budget",
            ));
        }
        let result = if self.materialized_only {
            let root = self.root.clone();
            baka_original_io::with_read(&root, |_| self.next_inner(budget))
        } else {
            self.next_inner(budget)
        };
        if result.is_err() {
            self.cancel();
        }
        result
    }
    fn next_inner(&mut self, budget: usize) -> io::Result<DirectoryBatch> {
        let mut batch = DirectoryBatch {
            observations: Vec::new(),
            locations: Vec::new(),
            complete: false,
            examined: 0,
            skipped: 0,
        };
        while batch.examined < budget {
            let preferred = self
                .copies
                .as_mut()
                .and_then(|copies| copies.preferred.pop_front());
            let path = if let Some(path) = preferred {
                batch.examined += 1;
                if !path.starts_with(&self.root) {
                    continue;
                }
                let mut excluded = has_nomedia(&self.root)?;
                for parent in path
                    .ancestors()
                    .skip(1)
                    .take_while(|parent| *parent != self.root)
                {
                    let metadata = match fs::symlink_metadata(parent) {
                        Ok(metadata) => metadata,
                        Err(error) if error.kind() == io::ErrorKind::NotFound => {
                            excluded = true;
                            break;
                        }
                        Err(error) => return Err(error),
                    };
                    if metadata.file_type().is_symlink() || ignored_directory(parent)? {
                        excluded = true;
                        break;
                    }
                }
                if excluded {
                    continue;
                }
                match fs::symlink_metadata(&path) {
                    Ok(metadata) if metadata.is_file() && !metadata.file_type().is_symlink() => {
                        path
                    }
                    Ok(_) => continue,
                    Err(error) if error.kind() == io::ErrorKind::NotFound => continue,
                    Err(error) => return Err(error),
                }
            } else {
                let Some(directory) = self.stack.last_mut() else {
                    self.terminal = true;
                    self.scope.take();
                    batch.complete = true;
                    return Ok(batch);
                };
                let Some(entry) = directory.next() else {
                    self.stack.pop();
                    continue;
                };
                let entry = entry?;
                batch.examined += 1;
                entry.path()
            };
            let kind = fs::symlink_metadata(&path)?.file_type();
            if kind.is_symlink() {
                batch.skipped += 1;
                continue;
            }
            if self.materialized_only {
                materialized_metadata(&path)?;
            }
            if kind.is_dir() {
                if ignored_directory(&path)? {
                    batch.skipped += 1;
                    continue;
                }
                if self.stack.len() >= MAX_DEPTH {
                    return Err(io::Error::other("directory depth limit exceeded"));
                }
                self.stack.push(fs::read_dir(&path)?);
                continue;
            }
            if !kind.is_file() || !audio_candidate(&path) {
                batch.skipped += 1;
                continue;
            }
            // Recheck without following symlinks. This reduces common races but
            // is not a handle-relative, adversarial TOCTOU containment boundary.
            let metadata = fs::symlink_metadata(&path)?;
            if !metadata.is_file() || metadata.file_type().is_symlink() {
                batch.skipped += 1;
                continue;
            }
            if let Some(copies) = &mut self.copies {
                if !copies.paths.insert(path.clone()) {
                    batch.skipped += 1;
                    continue;
                }
                let hash = content_hash(&path)?;
                if let Some(kept) = copies.seen.get(&hash) {
                    copies.duplicates.push((
                        path.to_string_lossy().into_owned(),
                        kept.to_string_lossy().into_owned(),
                    ));
                    batch.skipped += 1;
                    continue;
                }
                copies.seen.insert(hash, path.clone());
            }
            let locator = path
                .to_str()
                .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "non-UTF8 media path"))?
                .to_owned();
            let modified_ms = metadata
                .modified()
                .ok()
                .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                .and_then(|d| i64::try_from(d.as_millis()).ok());
            let parent = path
                .parent()
                .ok_or_else(|| io::Error::other("missing parent"))?;
            let relative = parent
                .strip_prefix(&self.root)
                .map_err(|_| io::Error::other("directory outside selected root"))?;
            let directory_id = parent
                .to_str()
                .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "non-UTF8 directory"))?
                .to_owned();
            let relative_directory = relative
                .to_str()
                .ok_or_else(|| {
                    io::Error::new(io::ErrorKind::InvalidData, "non-UTF8 relative directory")
                })?
                .to_owned();
            batch.locations.push(DirectoryLocation {
                locator: locator.clone(),
                directory_id,
                relative_directory,
            });
            batch.observations.push(Observation {
                locator,
                size: metadata.len(),
                modified_ms,
            });
        }
        Ok(batch)
    }
}
/// Media exclusion applies before descent, so marker position never matters.
fn ignored_directory(path: &Path) -> io::Result<bool> {
    if path
        .file_name()
        .is_some_and(|name| name.to_string_lossy().starts_with('.'))
    {
        return Ok(true);
    }
    has_nomedia(path)
}

fn has_nomedia(path: &Path) -> io::Result<bool> {
    match fs::symlink_metadata(path.join(".nomedia")) {
        Ok(_) => Ok(true),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(false),
        Err(error) => Err(error),
    }
}

/// Candidate selection only, not a decoder capability or valid-audio verdict.
pub fn audio_candidate(path: &Path) -> bool {
    if path
        .file_name()
        .is_some_and(|name| name.to_string_lossy().starts_with('.'))
    {
        return false;
    }
    path.extension().and_then(|s| s.to_str()).is_some_and(|s| {
        matches!(
            s.to_ascii_lowercase().as_str(),
            "mp3"
                | "flac"
                | "m4a"
                | "aac"
                | "ogg"
                | "opus"
                | "wav"
                | "aiff"
                | "aif"
                | "alac"
                | "ape"
                | "wv"
                | "wma"
                | "dsf"
                | "dff"
        )
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn materialized_scan_rejects_placeholders_before_hidden_file_filtering() {
        for name in [".song.flac.icloud", "song.mp3.ICLOUD", "album.icloud"] {
            let dir = tempfile::tempdir().unwrap();
            fs::write(dir.path().join(name), []).unwrap();
            let mut strict = DirectoryScan::open_materialized(dir.path()).unwrap();
            assert_eq!(
                strict.next_batch(1).unwrap_err().kind(),
                io::ErrorKind::WouldBlock
            );
            assert!(strict.next_batch(1).is_err());
            // Other platform path adapters retain their existing exclusion policy.
            let mut ordinary = DirectoryScan::open(dir.path()).unwrap();
            assert!(ordinary.next_batch(1).unwrap().observations.is_empty());
            assert!(ordinary.next_batch(1).unwrap().complete);
        }
    }

    #[test]
    fn materialized_directory_placeholder_never_becomes_an_empty_subtree() {
        let dir = tempfile::tempdir().unwrap();
        let placeholder = dir.path().join("album.icloud");
        fs::create_dir(&placeholder).unwrap();
        assert!(DirectoryScan::open_materialized(&placeholder).is_err());
        assert!(
            DirectoryScan::open_materialized(dir.path())
                .unwrap()
                .next_batch(1)
                .is_err()
        );
    }
    #[test]
    fn nomedia_and_hidden_subtrees_are_never_enumerated() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(dir.path().join("visible.mp3"), [1]).unwrap();
        for folder in [".thumbnails/nested", "ignored/nested", "visible"] {
            fs::create_dir_all(dir.path().join(folder)).unwrap();
            fs::write(dir.path().join(folder).join("song.mp3"), [1]).unwrap();
        }
        fs::write(dir.path().join("ignored/.nomedia"), []).unwrap();
        let mut scan = DirectoryScan::open(dir.path()).unwrap();
        let mut found = Vec::new();
        let mut examined = 0;
        loop {
            let batch = scan.next_batch(1).unwrap();
            examined += batch.examined;
            found.extend(batch.observations);
            if batch.complete {
                break;
            }
        }
        assert_eq!(found.len(), 2);
        assert_eq!(examined, 5); // root's four entries plus visible/song.mp3
        assert!(
            found
                .iter()
                .all(|item| !item.locator.contains(".thumbnails")
                    && !item.locator.contains("ignored"))
        );
        // A marker in the selected root excludes the entire tree too.
        fs::write(dir.path().join(".nomedia"), []).unwrap();
        let batch = DirectoryScan::open(dir.path())
            .unwrap()
            .next_batch(1)
            .unwrap();
        assert!(batch.complete);
        assert!(batch.observations.is_empty());
        assert_eq!(batch.examined, 0);
    }

    #[test]
    fn directory_evidence_preserves_unicode_and_separates_equal_leaf_names() {
        let dir = tempfile::tempdir().unwrap();
        for folder in ["first/合集", "second/合集"] {
            fs::create_dir_all(dir.path().join(folder)).unwrap();
            fs::write(dir.path().join(folder).join("01.flac"), [0]).unwrap();
        }
        let mut scan = DirectoryScan::open(dir.path()).unwrap();
        let mut locations = Vec::new();
        loop {
            let batch = scan.next_batch(2).unwrap();
            assert_eq!(batch.observations.len(), batch.locations.len());
            locations.extend(batch.locations);
            if batch.complete {
                break;
            }
        }
        assert_eq!(locations.len(), 2);
        assert_ne!(locations[0].directory_id, locations[1].directory_id);
        assert_ne!(
            locations[0].relative_directory,
            locations[1].relative_directory
        );
        for location in locations {
            assert!(Path::new(&location.relative_directory).ends_with("合集"));
            assert!(!Path::new(&location.relative_directory).is_absolute());
        }
    }

    #[test]
    fn real_tree_is_incremental_and_preserves_short_and_unicode_candidates() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("album")).unwrap();
        fs::write(dir.path().join("album/短曲.FLAC"), []).unwrap();
        fs::write(dir.path().join("track.mp3"), [1, 2, 3]).unwrap();
        fs::write(dir.path().join("cover.png"), [0]).unwrap();
        let mut scan = DirectoryScan::open(dir.path()).unwrap();
        let mut found = Vec::new();
        let mut locations = Vec::new();
        let mut examined = 0;
        loop {
            let batch = scan.next_batch(1).unwrap();
            assert!(batch.examined <= 1);
            assert!(batch.observations.len() <= 1);
            examined += batch.examined;
            assert_eq!(batch.locations.len(), batch.observations.len());
            for (location, observation) in batch.locations.iter().zip(&batch.observations) {
                assert_eq!(location.locator, observation.locator);
                assert_eq!(
                    Path::new(&location.locator).parent().unwrap(),
                    Path::new(&location.directory_id)
                );
                assert_eq!(
                    dir.path()
                        .canonicalize()
                        .unwrap()
                        .join(&location.relative_directory),
                    PathBuf::from(&location.directory_id)
                );
            }
            locations.extend(batch.locations);
            found.extend(batch.observations);
            if batch.complete {
                break;
            }
        }
        assert_eq!(examined, 4);
        assert_eq!(found.len(), 2);
        assert_eq!(
            locations
                .iter()
                .filter(|l| l.relative_directory.is_empty())
                .count(),
            1
        );
        assert_eq!(
            locations
                .iter()
                .filter(|l| l.relative_directory == "album")
                .count(),
            1
        );
        assert!(
            found
                .iter()
                .any(|o| o.size == 0 && o.locator.ends_with("短曲.FLAC"))
        );
        assert!(found.iter().all(|o| Path::new(&o.locator).is_absolute()));
        assert!(scan.next_batch(1).is_err());
    }
    #[test]
    fn empty_non_audio_and_cancelled_scans_do_not_fabricate_completion() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(dir.path().join("note.txt"), []).unwrap();
        let mut scan = DirectoryScan::open(dir.path()).unwrap();
        let batch = scan.next_batch(1).unwrap();
        assert!(batch.observations.is_empty());
        assert!(!batch.complete);
        assert_eq!(batch.skipped, 1);
        scan.cancel();
        assert!(scan.next_batch(1).is_err());
        let empty = tempfile::tempdir().unwrap();
        assert!(
            DirectoryScan::open(empty.path())
                .unwrap()
                .next_batch(1)
                .unwrap()
                .complete
        );
    }
    #[test]
    fn invalid_budget_does_not_consume_entries_and_file_root_is_rejected() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("a.wav");
        fs::write(&file, [0]).unwrap();
        assert!(DirectoryScan::open(&file).is_err());
        assert!(DirectoryScan::open(Path::new("relative")).is_err());
        let mut scan = DirectoryScan::open(dir.path()).unwrap();
        assert!(scan.next_batch(0).is_err());
        assert!(scan.next_batch(257).is_err());
        assert_eq!(scan.next_batch(1).unwrap().observations.len(), 1);
    }
    #[test]
    fn complete_scan_batches_persist_real_file_observations() {
        let media = tempfile::tempdir().unwrap();
        fs::write(media.path().join("a.flac"), [0, 1]).unwrap();
        let storage = tempfile::tempdir().unwrap();
        let mut lib = crate::Library::open(storage.path().join("local_library.db")).unwrap();
        let source = lib.create_source().unwrap();
        let generation = lib.start_scan(&source).unwrap();
        let mut scan = DirectoryScan::open(media.path()).unwrap();
        let mut sequence = 0;
        loop {
            let batch = scan.next_batch(1).unwrap();
            if !batch.observations.is_empty() || batch.complete {
                lib.commit_batch(
                    &source,
                    generation,
                    sequence,
                    batch.observations,
                    batch.complete,
                )
                .unwrap();
                sequence += 1;
            }
            if batch.complete {
                break;
            }
        }
        assert_eq!(lib.page(&source, None, 10).unwrap()[0].observed.size, 2);
        assert_eq!(lib.progress(&source).unwrap().state, "complete");
    }
    #[test]
    fn depth_failure_is_terminal_not_successful_empty_enumeration() {
        let root = tempfile::tempdir().unwrap();
        let mut path = root.path().to_path_buf();
        for _ in 0..MAX_DEPTH {
            path.push("d");
            fs::create_dir(&path).unwrap();
        }
        let mut scan = DirectoryScan::open(root.path()).unwrap();
        assert!(scan.next_batch(256).is_err());
        assert!(scan.stack.is_empty());
        assert!(scan.next_batch(256).is_err());
    }

    #[cfg(unix)]
    #[test]
    fn symlinks_are_not_traversed_or_imported() {
        let root = tempfile::tempdir().unwrap();
        let outside = tempfile::tempdir().unwrap();
        fs::write(outside.path().join("a.mp3"), [0]).unwrap();
        std::os::unix::fs::symlink(outside.path(), root.path().join("linked")).unwrap();
        std::os::unix::fs::symlink(outside.path().join("a.mp3"), root.path().join("a.mp3"))
            .unwrap();
        let batch = DirectoryScan::open(root.path())
            .unwrap()
            .next_batch(256)
            .unwrap();
        assert!(batch.complete);
        assert_eq!(batch.skipped, 2);
        assert!(batch.observations.is_empty());
    }
}
