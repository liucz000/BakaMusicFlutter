//! Source-scoped immediate-parent groups; no recursive URI/path inference.
use super::*;
use serde::Serialize;

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FolderSummary {
    pub directory_id: String,
    /// Empty means the selected root, not an unknown directory.
    pub relative_directory: String,
    pub track_count: u64,
}

impl Library {
    /// BINARY directory-ID keyset order, not natural filename order.
    /// Only persisted parents with direct audio members appear, including missing assets.
    pub fn folders_page(
        &self,
        source: &str,
        after_id: Option<&str>,
        limit: u32,
    ) -> Result<Vec<FolderSummary>> {
        if limit == 0 || limit > 256 {
            return Err(Error::InvalidInput);
        }
        let mut stmt = self.db.prepare(
            "SELECT directory_id,MIN(relative_directory),COUNT(*)
            FROM asset_directories WHERE source_id=?1 AND directory_id>?2 COLLATE BINARY
            GROUP BY directory_id ORDER BY directory_id LIMIT ?3",
        )?;
        let rows = stmt.query_map(params![source, after_id.unwrap_or(""), limit], |r| {
            Ok(FolderSummary {
                directory_id: r.get(0)?,
                relative_directory: r.get(1)?,
                track_count: r.get::<_, i64>(2)? as u64,
            })
        })?;
        rows.map(|r| r.map_err(Error::from)).collect()
    }

    /// Exact immediate-parent membership, ordered by stable asset ID.
    pub fn folder_tracks(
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
                m.payload,t.metadata_stale,EXISTS(SELECT 1 FROM favorites f WHERE f.track_id=t.id)
             FROM asset_directories am JOIN assets a ON a.id=am.asset_id
             JOIN tracks t ON t.asset_id=a.id LEFT JOIN track_metadata m ON m.asset_id=a.id
             WHERE am.source_id=?1 AND am.directory_id=?2 COLLATE BINARY AND am.asset_id>?3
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
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::directory_import::DirectoryImport;

    #[test]
    fn folders_page_exact_membership_and_missing_assets_survive_reopen() {
        let media = tempfile::tempdir().unwrap();
        let storage = tempfile::tempdir().unwrap();
        let path = storage.path().join("library.db");
        std::fs::create_dir_all(media.path().join("sub")).unwrap();
        for name in ["one.flac", "two.flac", "sub/three.flac"] {
            std::fs::write(media.path().join(name), [0]).unwrap();
        }
        let mut lib = Library::open(&path).unwrap();
        let source = lib.register_source("Music", "directory", "grant").unwrap();
        lib.set_source_availability(&source.id, 0, "available")
            .unwrap();
        let mut scan = DirectoryImport::start(&mut lib, &source.id, media.path()).unwrap();
        while !scan.step(&mut lib, 1).unwrap().complete {}
        let first = lib.folders_page(&source.id, None, 1).unwrap();
        let next = lib
            .folders_page(&source.id, Some(&first[0].directory_id), 1)
            .unwrap();
        assert_eq!(first.len(), 1);
        assert_eq!(next.len(), 1);
        assert_eq!(first[0].relative_directory, "");
        assert_eq!(first[0].track_count, 2);
        assert_eq!(next[0].relative_directory, "sub");
        let root = &first[0].directory_id;
        let member = lib
            .folder_tracks(&source.id, root, None, 1)
            .unwrap()
            .remove(0);
        let second = lib
            .folder_tracks(&source.id, root, Some(&member.asset.id), 1)
            .unwrap()
            .remove(0);
        assert_ne!(member.asset.id, second.asset.id);
        assert!(
            lib.folder_tracks(&source.id, root, Some(&second.asset.id), 1)
                .unwrap()
                .is_empty()
        );
        assert!(member.metadata.is_none() && member.stale);
        lib.set_favorite(&member.asset.track_id, &member.asset.id, true)
            .unwrap();
        assert!(
            lib.folder_tracks("other", root, None, 10)
                .unwrap()
                .is_empty()
        );
        assert!(
            lib.folder_tracks(&source.id, &format!("{root}-extra"), None, 10)
                .unwrap()
                .is_empty()
        );
        assert!(lib.folder_tracks(&source.id, "", None, 1).is_err());
        assert!(lib.folder_tracks(&source.id, root, None, 257).is_err());
        assert!(lib.folders_page(&source.id, None, 0).is_err());
        std::fs::remove_file(&member.asset.observed.locator).unwrap();
        let mut scan = DirectoryImport::start(&mut lib, &source.id, media.path()).unwrap();
        while !scan.step(&mut lib, 2).unwrap().complete {}
        drop(lib);
        let lib = Library::open(path).unwrap();
        assert_eq!(
            lib.folders_page(&source.id, None, 1).unwrap()[0].track_count,
            2
        );
        let members = lib.folder_tracks(&source.id, root, None, 10).unwrap();
        let missing = members
            .iter()
            .find(|m| m.asset.id == member.asset.id)
            .unwrap();
        assert!(!missing.asset.available);
        assert!(missing.favorite);
    }
}
