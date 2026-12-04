//! Explicit per-original removal. Exclusions survive scans; files are never copied.
use super::*;
use std::path::Component;

fn checked_metadata(path: &Path) -> Result<std::fs::Metadata> {
    let metadata = crate::directory::materialized_metadata(path).map_err(Error::DirectoryIo)?;
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        if metadata.file_attributes() & 0x400 != 0 {
            return Err(Error::InvalidInput);
        }
    }
    if metadata.file_type().is_symlink() {
        return Err(Error::InvalidInput);
    }
    Ok(metadata)
}

// Raw metadata only: this runs inside the provider's deletion write accessor.
fn deletion_metadata(
    path: &Path,
    root: &Path,
    expected_root: &Path,
) -> std::io::Result<std::fs::Metadata> {
    let invalid = || std::io::Error::new(std::io::ErrorKind::InvalidInput, "Original path changed");
    let relative = path.strip_prefix(root).map_err(|_| invalid())?;
    if !root.is_absolute()
        || relative.as_os_str().is_empty()
        || relative
            .components()
            .any(|part| !matches!(part, Component::Normal(_)))
    {
        return Err(invalid());
    }
    let mut checked = root.to_owned();
    let mut metadata = std::fs::symlink_metadata(&checked)?;
    let mut parts = relative.components().peekable();
    loop {
        #[cfg(windows)]
        {
            use std::os::windows::fs::MetadataExt;
            if metadata.file_attributes() & 0x400 != 0 {
                return Err(invalid());
            }
        }
        if metadata.file_type().is_symlink() {
            return Err(invalid());
        }
        if parts.peek().is_none() {
            if !metadata.is_file() {
                return Err(invalid());
            }
            break;
        }
        if !metadata.is_dir() {
            return Err(invalid());
        }
        checked.push(parts.next().unwrap());
        metadata = std::fs::symlink_metadata(&checked)?;
    }
    if root.canonicalize()? != expected_root || !path.canonicalize()?.starts_with(expected_root) {
        return Err(invalid());
    }
    // These are point-in-time checks. External processes can still race the
    // final unlink; eliminating that requires platform-specific anchored handles.
    Ok(metadata)
}

pub(super) fn is_excluded(db: &Connection, source: &str, locator: &str) -> Result<bool> {
    Ok(db.query_row(
        "SELECT EXISTS(SELECT 1 FROM excluded_assets WHERE source_id=?1 AND locator=?2)",
        params![source, locator],
        |row| row.get(0),
    )?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn raw_deletion_guard_rechecks_root_and_ancestor_links() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("root");
        let outside = dir.path().join("outside");
        std::fs::create_dir(&root).unwrap();
        std::fs::create_dir(&outside).unwrap();
        std::fs::write(outside.join("song.flac"), b"audio").unwrap();
        let expected_root = root.canonicalize().unwrap();
        let link = root.join("linked");
        #[cfg(unix)]
        std::os::unix::fs::symlink(&outside, &link).unwrap();
        #[cfg(windows)]
        assert!(
            std::process::Command::new("cmd")
                .args(["/C", "mklink", "/J"])
                .arg(&link)
                .arg(&outside)
                .output()
                .unwrap()
                .status
                .success()
        );
        #[cfg(any(unix, windows))]
        {
            assert!(deletion_metadata(&link.join("song.flac"), &root, &expected_root).is_err());
            assert!(
                deletion_metadata(
                    &link.join("song.flac"),
                    &link,
                    &outside.canonicalize().unwrap()
                )
                .is_err()
            );
            #[cfg(windows)]
            std::fs::remove_dir(&link).unwrap();
            #[cfg(unix)]
            std::fs::remove_file(&link).unwrap();
        }
        let file = root.join("song.flac");
        std::fs::write(&file, b"audio").unwrap();
        assert!(deletion_metadata(&file, &root, &expected_root).is_ok());
        assert!(deletion_metadata(&file, &root, &outside.canonicalize().unwrap()).is_err());
        assert!(outside.join("song.flac").exists());
    }

    fn fixture() -> (tempfile::TempDir, Library, String, Asset) {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("song.flac");
        std::fs::write(&path, b"audio").unwrap();
        let mut lib = Library::open(dir.path().join("library.db")).unwrap();
        let source = lib.register_source("Music", "directory", "grant").unwrap();
        lib.set_source_availability(&source.id, 0, "available")
            .unwrap();
        let metadata = std::fs::metadata(&path).unwrap();
        let observed = Observation {
            locator: path.to_str().unwrap().into(),
            size: metadata.len(),
            modified_ms: Some(
                metadata
                    .modified()
                    .unwrap()
                    .duration_since(std::time::UNIX_EPOCH)
                    .unwrap()
                    .as_millis() as i64,
            ),
        };
        let generation = lib.start_scan(&source.id).unwrap();
        lib.commit_batch(&source.id, generation, 0, vec![observed], true)
            .unwrap();
        let asset = lib.page(&source.id, None, 1).unwrap().remove(0);
        (dir, lib, source.id, asset)
    }

    #[test]
    fn index_removal_retains_original_excludes_rescans_and_cleans_collections() {
        let (dir, mut lib, source, asset) = fixture();
        lib.set_favorite(&asset.track_id, &asset.id, true).unwrap();
        let playlist = lib.create_playlist("Songs").unwrap();
        lib.set_playlist_track(&playlist.id, &asset.track_id, &asset.id, true)
            .unwrap();
        assert!(lib.remove_asset(&asset.id, "wrong").is_err());
        assert_eq!(lib.asset(&asset.id).unwrap(), asset);
        lib.remove_asset(&asset.id, &asset.track_id).unwrap();
        assert!(Path::new(&asset.observed.locator).is_file());
        assert_eq!(lib.favorite_count().unwrap(), 0);
        assert!(lib.playlist_page(&playlist.id, 0, 10).unwrap().is_empty());
        assert!(lib.all_metadata_page(None, None, 10).unwrap().is_empty());
        drop(lib);
        let mut lib = Library::open(dir.path().join("library.db")).unwrap();
        let generation = lib.start_scan(&source).unwrap();
        lib.commit_batch(&source, generation, 0, vec![asset.observed], true)
            .unwrap();
        assert!(lib.page(&source, None, 10).unwrap().is_empty());
    }

    #[test]
    fn deletion_checks_identity_root_snapshot_and_io_before_removing_records() {
        let (dir, mut lib, source, asset) = fixture();
        let root = dir.path().canonicalize().unwrap();
        // Fixture locator must use the same canonical binding as the scanner.
        let root = if Path::new(&asset.observed.locator).starts_with(&root) {
            root
        } else {
            dir.path().to_owned()
        };
        assert!(
            lib.delete_directory_asset(&asset.id, "wrong", &root)
                .is_err()
        );
        assert!(
            lib.delete_directory_asset(&asset.id, &asset.track_id, &root.join("elsewhere"))
                .is_err()
        );
        std::fs::write(&asset.observed.locator, b"changed original").unwrap();
        assert!(
            lib.delete_directory_asset(&asset.id, &asset.track_id, &root)
                .is_err()
        );
        assert_eq!(lib.asset(&asset.id).unwrap(), asset);
        assert!(
            !lib.is_asset_excluded(&source, &asset.observed.locator)
                .unwrap()
        );
        std::fs::remove_file(&asset.observed.locator).unwrap();
        assert!(
            lib.delete_directory_asset(&asset.id, &asset.track_id, &root)
                .is_err()
        );
        assert!(lib.asset(&asset.id).is_ok());
    }

    #[test]
    fn directory_deletion_removes_original_and_index() {
        let (dir, mut lib, _, asset) = fixture();
        lib.delete_directory_asset(&asset.id, &asset.track_id, dir.path())
            .unwrap();
        assert!(!Path::new(&asset.observed.locator).exists());
        assert!(lib.asset(&asset.id).is_err());
    }

    #[test]
    fn denied_source_and_external_type_mismatch_keep_index() {
        let (dir, mut lib, source, asset) = fixture();
        assert!(
            lib.complete_external_deletion(&asset.id, &asset.track_id)
                .is_err()
        );
        let generation = lib.progress(&source).unwrap().generation;
        lib.set_source_availability(&source, generation, "offline")
            .unwrap();
        assert!(
            lib.delete_directory_asset(&asset.id, &asset.track_id, dir.path())
                .is_err()
        );
        assert!(lib.asset(&asset.id).is_ok());
        assert!(Path::new(&asset.observed.locator).exists());
    }
}

impl Library {
    pub fn is_asset_excluded(&self, source: &str, locator: &str) -> Result<bool> {
        is_excluded(&self.db, source, locator)
    }

    pub fn remove_asset(&mut self, asset_id: &str, track_id: &str) -> Result<bool> {
        self.remove_asset_with(asset_id, track_id, |_, _| Ok(()))
    }

    /// The OS adapter calls this only after successful provider deletion.
    pub fn complete_external_deletion(&mut self, asset_id: &str, track_id: &str) -> Result<bool> {
        self.remove_asset_with(asset_id, track_id, |asset, source| {
            if !matches!(source.kind.as_str(), "documentTree" | "mediaStore")
                || !asset.observed.locator.starts_with("content://")
            {
                return Err(Error::InvalidInput);
            }
            Ok(())
        })
    }

    /// Root is supplied exclusively by the live authorized platform binding.
    /// The caller holds its security scope throughout this operation.
    pub fn delete_directory_asset(
        &mut self,
        asset_id: &str,
        track_id: &str,
        root: &Path,
    ) -> Result<bool> {
        self.remove_asset_with(asset_id, track_id, |asset, source| {
            if source.kind != "directory" || source.availability != "available" || !asset.available
            {
                return Err(Error::SourceUnavailable);
            }
            let path = Path::new(&asset.observed.locator);
            let relative = path.strip_prefix(root).map_err(|_| Error::InvalidInput)?;
            if !root.is_absolute()
                || relative.as_os_str().is_empty()
                || relative
                    .components()
                    .any(|part| !matches!(part, Component::Normal(_)))
            {
                return Err(Error::InvalidInput);
            }
            let mut checked = root.to_owned();
            let mut parts = relative.components().peekable();
            let root_metadata = checked_metadata(root)?;
            if !root_metadata.is_dir() || root_metadata.file_type().is_symlink() {
                return Err(Error::InvalidInput);
            }
            while let Some(part) = parts.next() {
                checked.push(part);
                let metadata = checked_metadata(&checked)?;
                if metadata.file_type().is_symlink()
                    || (parts.peek().is_some() && !metadata.is_dir())
                {
                    return Err(Error::InvalidInput);
                }
                if parts.peek().is_none() {
                    let modified = metadata
                        .modified()
                        .ok()
                        .and_then(|time| time.duration_since(std::time::UNIX_EPOCH).ok())
                        .and_then(|time| i64::try_from(time.as_millis()).ok());
                    if !metadata.is_file()
                        || metadata.len() != asset.observed.size
                        || modified != asset.observed.modified_ms
                    {
                        return Err(Error::InvalidInput);
                    }
                }
            }
            // Recheck containment after walking each component without following links.
            let expected_root = root.canonicalize().map_err(Error::DirectoryIo)?;
            if !path
                .canonicalize()
                .map_err(Error::DirectoryIo)?
                .starts_with(&expected_root)
            {
                return Err(Error::InvalidInput);
            }
            baka_original_io::with_delete(path, |actual| {
                // Do not start a nested read coordinator inside the write accessor.
                let metadata = deletion_metadata(actual, root, &expected_root)?;
                let modified = metadata
                    .modified()
                    .ok()
                    .and_then(|time| time.duration_since(std::time::UNIX_EPOCH).ok())
                    .and_then(|time| i64::try_from(time.as_millis()).ok());
                if !metadata.is_file()
                    || metadata.file_type().is_symlink()
                    || metadata.len() != asset.observed.size
                    || modified != asset.observed.modified_ms
                {
                    return Err(std::io::Error::new(
                        std::io::ErrorKind::InvalidInput,
                        "Original file changed",
                    ));
                }
                std::fs::remove_file(actual)
            })
            .map_err(Error::DirectoryIo)
        })
    }

    fn remove_asset_with(
        &mut self,
        asset_id: &str,
        track_id: &str,
        perform: impl FnOnce(&Asset, &sources::Source) -> Result<()>,
    ) -> Result<bool> {
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let asset = tx.query_row(
            "SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision FROM assets a JOIN tracks t ON t.asset_id=a.id WHERE a.id=?1",
            [asset_id], row_asset).optional()?.ok_or(Error::AssetMissing)?;
        if asset.track_id != track_id {
            return Err(Error::InvalidInput);
        }
        let source = sources::read(&tx, &asset.source_id)?;
        // Prepare every fallible database write before touching the original.
        tx.execute(
            "INSERT OR IGNORE INTO excluded_assets(source_id,locator) VALUES(?1,?2)",
            params![asset.source_id, asset.observed.locator],
        )?;
        tx.execute("DELETE FROM favorites WHERE track_id=?1", [track_id])?;
        tx.execute("DELETE FROM playlist_entries WHERE track_id=?1", [track_id])?;
        tx.execute("DELETE FROM tracks WHERE id=?1", [track_id])?;
        tx.execute("DELETE FROM assets WHERE id=?1", [asset_id])?;
        perform(&asset, &source)?;
        tx.commit()?;
        Ok(true)
    }
}
