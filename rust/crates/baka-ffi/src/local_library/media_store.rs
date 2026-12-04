//! Fast Android system-index ingestion. The OS adapter supplies cursor metadata;
//! Rust owns validation, identity, folder membership and scan transactions.
use super::{Owner, documents};
use baka_core::local_library::Observation;
use baka_local_library::{Source, directory::DirectoryLocation};
use serde::Deserialize;
use serde_json::{Value, json};

pub(super) const GRANT: &str = "android-media-store-v1:external";
fn counter(value: &str) -> Result<u64, String> {
    super::counter(value).map_err(|e| e.to_string())
}
pub(super) fn is_source(source: &Source) -> bool {
    source.kind == "mediaStore" && source.grant_ref.as_deref() == Some(GRANT)
}
pub(super) fn valid_uri(uri: &str) -> bool {
    documents::valid_uri(uri)
        && reqwest::Url::parse(uri).is_ok_and(|u| {
            u.host_str() == Some("media")
                && u.query().is_none()
                && u.path_segments().is_some_and(|s| {
                    let p: Vec<_> = s.collect();
                    p.len() == 4
                        && !p[0].is_empty()
                        && p[0] != "internal"
                        && p[1] == "audio"
                        && p[2] == "media"
                        && p[3].parse::<u64>().is_ok()
                })
        })
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct Input {
    uri: String,
    name: Option<String>,
    size: u64,
    modified_ms: Option<i64>,
    title: Option<String>,
    artist: Option<String>,
    album: Option<String>,
    duration_ms: Option<u64>,
    volume: String,
    relative_directory: String,
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct Original {
    asset_id: String,
    locator: String,
    media_uri: String,
    size: u64,
    modified_ms: i64,
}
fn text(value: &Option<String>) -> Option<String> {
    value
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty() && *s != "<unknown>" && !s.contains('\0'))
        .map(|s| s.chars().take(4096).collect())
}
impl Owner {
    pub(super) fn record_media_store_originals(
        &mut self,
        handle: &str,
        source: &str,
        generation: &str,
        entries: Vec<Original>,
    ) -> Result<Value, String> {
        let library = self.library(handle)?;
        let descriptor = library.source(source).map_err(|e| e.to_string())?;
        if !is_source(&descriptor)
            || descriptor.generation != generation
            || descriptor.availability != "available"
            || entries.len() > 128
            || entries.iter().any(|e| !valid_uri(&e.media_uri))
        {
            return Err("local_library_media_store_invalid_originals".into());
        }
        for entry in entries {
            let asset = library.asset(&entry.asset_id).map_err(|e| e.to_string())?;
            let origin = library
                .source(&asset.source_id)
                .map_err(|e| e.to_string())?;
            if asset.observed.locator != entry.locator
                || !matches!(origin.kind.as_str(), "documentTree" | "directory")
            {
                return Err("local_library_media_store_invalid_originals".into());
            }
            library
                .record_original(&asset, &entry.media_uri, entry.size, entry.modified_ms)
                .map_err(|e| e.to_string())?;
        }
        Ok(Value::Null)
    }
    pub(super) fn start_media_store(&mut self, handle: &str) -> Result<Value, String> {
        let library = self.library(handle)?;
        let source = library
            .register_source("设备音乐", "mediaStore", GRANT)
            .map_err(|e| e.to_string())?;
        library
            .set_source_availability(&source.id, counter(&source.generation)?, "available")
            .map_err(|e| e.to_string())?;
        library.start_scan(&source.id).map_err(|e| e.to_string())?;
        Ok(json!({"source":library.source(&source.id).map_err(|e| e.to_string())?}))
    }
    pub(super) fn import_media_store_batch(
        &mut self,
        handle: &str,
        source: &str,
        generation: &str,
        sequence: &str,
        entries: Vec<Input>,
        complete: bool,
    ) -> Result<Value, String> {
        let library = self.library(handle)?;
        let descriptor = library.source(source).map_err(|e| e.to_string())?;
        if !is_source(&descriptor)
            || entries.len() > 256
            || entries.iter().any(|e| {
                !valid_uri(&e.uri)
                    || e.size > i64::MAX as u64
                    || e.modified_ms.is_some_and(|n| n < 0)
                    || e.volume.is_empty()
                    || e.volume.len() > 128
                    || e.volume.contains(['/', '\\', '\0'])
                    || !e
                        .uri
                        .starts_with(&format!("content://media/{}/audio/media/", e.volume))
                    || e.relative_directory.len() > 4096
                    || e.relative_directory.contains(['\\', '\0'])
                    || (!e.relative_directory.is_empty()
                        && e.relative_directory
                            .split('/')
                            .any(|p| p.is_empty() || p == "." || p == ".."))
            })
        {
            return Err("local_library_media_store_invalid_batch".into());
        }
        let observations = entries
            .iter()
            .map(|e| Observation {
                locator: e.uri.clone(),
                size: e.size,
                modified_ms: e.modified_ms,
            })
            .collect();
        let locations: Vec<_> = entries
            .iter()
            .map(|e| DirectoryLocation {
                locator: e.uri.clone(),
                directory_id: format!("media-store:{}/{}", e.volume, e.relative_directory),
                relative_directory: e.relative_directory.clone(),
            })
            .collect();
        let generation = counter(generation)?;
        library
            .commit_directory_batch(
                source,
                generation,
                counter(sequence)?,
                observations,
                complete,
                &locations,
            )
            .map_err(|e| e.to_string())?;
        for entry in &entries {
            if library
                .is_asset_excluded(source, &entry.uri)
                .map_err(|e| e.to_string())?
            {
                continue;
            }
            let asset = library
                .asset_by_locator(source, &entry.uri)
                .map_err(|e| e.to_string())?;
            if let Some(modified) = entry.modified_ms {
                library
                    .record_original(&asset, &entry.uri, entry.size, modified)
                    .map_err(|e| e.to_string())?;
            }
            let details = library
                .track_details(&asset.id)
                .map_err(|e| e.to_string())?;
            if details["metadata"]["format"].is_null()
                && library
                    .reuse_original_metadata(&asset, generation)
                    .map_err(|e| e.to_string())?
            {
                continue;
            }
            // Retain richer tags parsed on demand when the OS observation is unchanged.
            if library
                .has_current_metadata(&asset.id)
                .map_err(|e| e.to_string())?
            {
                continue;
            }
            let name = text(&entry.name).filter(|n| !n.contains(['/', '\\']));
            let title = text(&entry.title).or_else(|| {
                name.as_deref().map(|n| {
                    std::path::Path::new(n)
                        .file_stem()
                        .unwrap_or_default()
                        .to_string_lossy()
                        .into_owned()
                })
            });
            let metadata = json!({"status":"parsed", "title":title,
                "artists":text(&entry.artist).into_iter().collect::<Vec<_>>(),
                "album":text(&entry.album), "albumArtists":[], "fileName":name,
                "durationMs":entry.duration_ms.filter(|n| *n > 0 && *n <= i64::MAX as u64)});
            library
                .store_metadata(&asset, generation, &metadata)
                .map_err(|e| e.to_string())?;
        }
        let progress = library.progress(source).map_err(|e| e.to_string())?;
        Ok(
            json!({"examined":entries.len(),"imported":entries.len(),"skipped":0,
            "complete":complete,"nextSequence":progress.next_sequence.to_string()}),
        )
    }
}

#[cfg(test)]
mod tests;
