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
    /// Actual parent recorded by a successful scan; never inferred from locator.
    pub fn asset_directory(&self, source: &str, asset: &str) -> Result<Option<String>> {
        Ok(self
            .db
            .query_row(
                "SELECT directory_id FROM asset_directories WHERE source_id=?1 AND asset_id=?2",
                params![source, asset],
                |row| row.get(0),
            )
            .optional()?)
    }

    /// Snapshot direct members in asset-ID order, matching folder_tracks.
    /// Not recursive, filename ordering, or an audiobook progress contract.
    pub fn folder_playback(&self, source: &str, directory_id: &str) -> Result<serde_json::Value> {
        let tx = self.db.unchecked_transaction()?;
        let available = self.source(source)?.availability == "available";
        let mut tracks = Vec::new();
        let mut skipped = 0;
        let mut count = 0;
        let mut bytes = 0;
        let mut cursor: Option<String> = None;
        loop {
            let page = self.folder_tracks(source, directory_id, cursor.as_deref(), 256)?;
            if page.is_empty() {
                break;
            }
            count += page.len();
            if count > 10_000 {
                return Err(Error::FolderTooLarge);
            }
            for entry in page {
                cursor = Some(entry.asset.id.clone());
                if !available || !entry.asset.available {
                    skipped += 1;
                    continue;
                }
                bytes += serde_json::to_vec(&entry)?.len();
                if bytes > 8 * 1024 * 1024 {
                    return Err(Error::FolderTooLarge);
                }
                tracks.push(entry);
            }
        }
        tx.commit()?;
        Ok(serde_json::json!({"tracks": tracks, "skipped": skipped}))
    }

    /// Natural relative-path order with exact directory-ID tie breaking.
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
            "WITH grouped AS (
                SELECT directory_id,MIN(relative_directory) AS label,COUNT(*) AS count
                FROM asset_directories WHERE source_id=?1 GROUP BY directory_id
             ), cursor AS (SELECT label FROM grouped WHERE directory_id=?2)
             SELECT directory_id,label,count FROM grouped
             WHERE ?2 IS NULL OR label COLLATE baka_natural_v1 > (SELECT label FROM cursor)
                OR (label COLLATE baka_natural_v1 = (SELECT label FROM cursor) AND directory_id>?2 COLLATE BINARY)
             ORDER BY label COLLATE baka_natural_v1,directory_id COLLATE BINARY LIMIT ?3",
        )?;
        let rows = stmt.query_map(params![source, after_id, limit], |r| {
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
    fn snapshot_crosses_pages_isolates_direct_members_and_recovers_after_failure() {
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
                        locator: format!("song{}.flac", batch * 100 + i),
                        size: 10,
                        modified_ms: None,
                    })
                    .collect(),
                batch == 2,
            )
            .unwrap();
        }
        lib.db
            .execute(
                "INSERT INTO track_metadata(asset_id,payload) SELECT id,'{}' FROM assets",
                [],
            )
            .unwrap();
        lib.db.execute("INSERT INTO asset_directories(source_id,directory_id,relative_directory,asset_id) SELECT source_id,'Ann','Music',id FROM assets", []).unwrap();
        // A descendant and another source with the same ID are not direct members.
        let other = lib.create_source().unwrap();
        let other_generation = lib.start_scan(&other).unwrap();
        lib.commit_batch(
            &other,
            other_generation,
            0,
            vec![Observation {
                locator: "other.flac".into(),
                size: 1,
                modified_ms: None,
            }],
            true,
        )
        .unwrap();
        lib.db.execute("INSERT INTO asset_directories(source_id,directory_id,relative_directory,asset_id) SELECT source_id,'Ann','Music',id FROM assets WHERE source_id=?1", [&other]).unwrap();
        let snapshot = lib.folder_playback(&source, "Ann").unwrap();
        let tracks = snapshot["tracks"].as_array().unwrap();
        assert_eq!(tracks.len(), 300);
        assert!(
            tracks
                .windows(2)
                .all(|w| w[0]["asset"]["id"].as_str() < w[1]["asset"]["id"].as_str())
        );
        assert!(
            lib.folder_playback(&source, "Anna").unwrap()["tracks"]
                .as_array()
                .unwrap()
                .is_empty()
        );
        assert!(matches!(
            lib.folder_playback(&source, ""),
            Err(Error::InvalidInput)
        ));
        assert!(matches!(
            lib.folder_playback("missing", "Ann"),
            Err(Error::SourceMissing)
        ));
        let payload = serde_json::json!({"title": "x".repeat(30_000)}).to_string();
        lib.db
            .execute("UPDATE track_metadata SET payload=?1", [payload])
            .unwrap();
        assert!(matches!(
            lib.folder_playback(&source, "Ann"),
            Err(Error::FolderTooLarge)
        ));
        lib.set_source_availability(&source, generation, "offline")
            .unwrap();
        let offline = lib.folder_playback(&source, "Ann").unwrap();
        assert_eq!(offline["skipped"], 300);
        assert!(offline["tracks"].as_array().unwrap().is_empty());
        lib.set_source_availability(
            &source,
            lib.source(&source).unwrap().generation.parse().unwrap(),
            "available",
        )
        .unwrap();
        lib.db
            .execute("UPDATE track_metadata SET payload='{}'", [])
            .unwrap();
        lib.db
            .execute(
                "UPDATE assets SET available=0 WHERE id=(SELECT MIN(asset_id) FROM asset_directories WHERE directory_id='Ann' AND source_id=?1)",
                [&source],
            )
            .unwrap();
        let restored = lib.folder_playback(&source, "Ann").unwrap();
        assert_eq!(restored["skipped"], 1);
        assert_eq!(restored["tracks"].as_array().unwrap().len(), 299);
        assert_eq!(snapshot["tracks"].as_array().unwrap().len(), 300);
        lib.db.execute("UPDATE asset_directories SET directory_id='Ann/child' WHERE asset_id=(SELECT MAX(id) FROM assets WHERE source_id=?1)", [&source]).unwrap();
        assert_eq!(
            lib.folder_playback(&source, "Ann").unwrap()["tracks"]
                .as_array()
                .unwrap()
                .len(),
            298
        );
        assert_eq!(
            lib.folder_playback(&source, "Ann/child").unwrap()["tracks"]
                .as_array()
                .unwrap()
                .len(),
            1
        );
        assert_eq!(
            lib.folder_playback(&other, "Ann").unwrap()["tracks"]
                .as_array()
                .unwrap()
                .len(),
            1
        );
    }

    #[test]
    fn natural_labels_page_without_duplicates_even_when_ids_sort_differently() {
        let storage = tempfile::tempdir().unwrap();
        let path = storage.path().join("library.db");
        let mut lib = Library::open(&path).unwrap();
        let source = lib.create_source().unwrap();
        let generation = lib.start_scan(&source).unwrap();
        let labels = ["专辑10", "专辑2", "专辑1", "专辑2", ""];
        let observations: Vec<_> = labels
            .iter()
            .enumerate()
            .map(|(i, _)| Observation {
                locator: format!("file{i}"),
                size: 1,
                modified_ms: Some(1),
            })
            .collect();
        let locations: Vec<_> = labels
            .iter()
            .enumerate()
            .map(|(i, label)| crate::directory::DirectoryLocation {
                locator: format!("file{i}"),
                directory_id: format!("opaque{i}"),
                relative_directory: label.to_string(),
            })
            .collect();
        lib.commit_directory_batch(&source, generation, 0, observations, true, &locations)
            .unwrap();
        drop(lib);
        let lib = Library::open(&path).unwrap();
        let all = lib.folders_page(&source, None, 10).unwrap();
        assert_eq!(
            all.iter()
                .map(|f| f.directory_id.as_str())
                .collect::<Vec<_>>(),
            vec!["opaque4", "opaque2", "opaque1", "opaque3", "opaque0"]
        );
        let mut cursor = None;
        let mut seen = Vec::new();
        loop {
            let page = lib.folders_page(&source, cursor.as_deref(), 1).unwrap();
            if page.is_empty() {
                break;
            }
            cursor = Some(page[0].directory_id.clone());
            seen.push(page[0].directory_id.clone());
            assert!(seen.len() <= labels.len());
        }
        assert_eq!(
            seen,
            all.into_iter().map(|f| f.directory_id).collect::<Vec<_>>()
        );
        assert!(
            lib.folders_page("other", Some("opaque1"), 1)
                .unwrap()
                .is_empty()
        );
    }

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
