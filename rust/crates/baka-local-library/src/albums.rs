//! Bounded candidate projection for future album indexing, not a grouped album browser.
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

impl Library {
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
                let tags = entry
                    .metadata
                    .as_ref()
                    .map(|value| serde_json::from_value::<Tags>(value.clone()))
                    .transpose()?
                    .unwrap_or_default();
                let candidate = candidate(&AlbumContext {
                    source_id: entry.asset.source_id.clone(),
                    asset_id: entry.asset.id.clone(),
                    // Locators are opaque. Only adapters may supply directory identities.
                    directory_id: None,
                    album: tags.album,
                    album_artists: tags.album_artists,
                    edition: None,
                    release_date: tags.release_date,
                })
                .map_err(|_| Error::InvalidInput)?;
                Ok(AlbumCandidateEntry { entry, candidate })
            })
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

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
}
