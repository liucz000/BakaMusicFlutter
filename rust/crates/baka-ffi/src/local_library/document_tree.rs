//! OS-authorized SAF tree batches. The platform owns enumeration/grants and
//! original descriptors; Rust owns recognition, identity, metadata and commits.
use super::{Owner, documents, metadata};
use baka_local_library::{Commit, directory::DirectoryLocation};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{fs::File, path::Path};

pub(super) const GRANT_PREFIX: &str = "android-document-tree-v1:";
const MAX_BATCH: usize = 8;
fn counter(value: &str) -> Result<u64, String> {
    super::counter(value).map_err(|e| e.to_string())
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct Input {
    pub uri: String,
    pub name: String,
    pub parent_uri: String,
    pub relative_directory: String,
    pub fd: i32,
}

pub(super) struct Entry {
    pub uri: String,
    pub name: String,
    pub parent_uri: String,
    pub relative_directory: String,
    pub file: File,
}

fn valid_tree(uri: &str) -> bool {
    if !documents::valid_uri(uri) {
        return false;
    }
    reqwest::Url::parse(uri).is_ok_and(|url| {
        url.query().is_none()
            && url.path_segments().is_some_and(|segments| {
                let parts: Vec<_> = segments.collect();
                parts.len() == 2 && parts[0] == "tree" && !parts[1].is_empty()
            })
    })
}

// This checks the exact tree scope embedded by DocumentsContract, not the
// hierarchy of opaque document IDs. The OS adapter must query the actual parent
// and open a file under that grant; strings cannot prove FD/URI correspondence.
pub(super) fn contains_document(root: &str, uri: &str) -> bool {
    valid_tree(root)
        && documents::valid_uri(uri)
        && uri
            .strip_prefix(root)
            .and_then(|rest| rest.strip_prefix("/document/"))
            .is_some_and(|id| !id.is_empty() && !id.contains(['/', '?', '#']))
}

pub(super) fn valid_name(name: &str) -> bool {
    !name.trim().is_empty() && name.len() <= 1024 && !name.contains(['\0', '/', '\\'])
}

fn valid_entry(root: &str, uri: &str, name: &str, parent: &str, relative: &str) -> bool {
    contains_document(root, uri)
        && valid_name(name)
        && contains_document(root, parent)
        && relative.len() <= 4096
        && !relative.contains(['\0', '\\'])
        && !relative.starts_with('/')
        && (relative.is_empty()
            || relative
                .split('/')
                .all(|p| !p.is_empty() && p != "." && p != ".."))
}

// Retry only observation changes, before any database mutation. Retain the same
// descriptors and cursor batch; never skip a changing entry or finish a partial scan.
const READ_ATTEMPTS: usize = 3;
struct ParsedBatch {
    metadata: Vec<(String, Value)>,
    observations: Vec<baka_core::local_library::Observation>,
    locations: Vec<DirectoryLocation>,
}

fn read_stable_batch(
    entries: &[Entry],
    mut observe: impl FnMut(&File, &str) -> Result<baka_core::local_library::Observation, String>,
) -> Result<ParsedBatch, String> {
    for attempt in 1..=READ_ATTEMPTS {
        let mut batch = ParsedBatch {
            metadata: Vec::new(),
            observations: Vec::new(),
            locations: Vec::new(),
        };
        let mut retained = Vec::new();
        let mut changed = false;
        for (index, entry) in entries.iter().enumerate() {
            if !metadata::song_name(&entry.name) {
                continue;
            }
            let before = observe(&entry.file, &entry.uri)?;
            let recognized = metadata::recognizes_audio(entry.file.try_clone());
            let after = observe(&entry.file, &entry.uri)?;
            if observation_changed(&before, &after, attempt, index, "read") {
                changed = true;
                break;
            }
            if recognized {
                let parsed = metadata::read_file(entry.file.try_clone(), Path::new(&entry.name));
                batch.locations.push(DirectoryLocation {
                    locator: entry.uri.clone(),
                    directory_id: entry.parent_uri.clone(),
                    relative_directory: entry.relative_directory.clone(),
                });
                batch.observations.push(before);
                batch.metadata.push((entry.uri.clone(), parsed));
                retained.push((index, entry));
            }
        }
        if !changed {
            // A previous file can change while a later one is being parsed.
            for ((index, entry), before) in retained.iter().zip(&batch.observations) {
                let after = observe(&entry.file, &entry.uri)?;
                if observation_changed(before, &after, attempt, *index, "batch") {
                    changed = true;
                    break;
                }
            }
        }
        if !changed {
            return Ok(batch);
        }
    }
    Err("local_library_document_changed".into())
}

fn observation_changed(
    before: &baka_core::local_library::Observation,
    after: &baka_core::local_library::Observation,
    attempt: usize,
    index: usize,
    stage: &str,
) -> bool {
    if before == after {
        return false;
    }
    // Do not log filenames, paths or provider URIs.
    baka_logging::record(
        "WARN",
        "local",
        "DocumentTree",
        "document_observation_changed",
        &format!(
            "attempt={attempt}/{READ_ATTEMPTS} entry={index} stage={stage} size_before={} size_after={} modified_before={:?} modified_after={:?}",
            before.size, after.size, before.modified_ms, after.modified_ms
        ),
    );
    true
}

impl Owner {
    pub(super) fn start_document_tree(
        &mut self,
        handle: &str,
        uri: &str,
        label: &str,
    ) -> Result<Value, String> {
        self.library(handle)?;
        if !valid_tree(uri) || !valid_name(label) {
            return Err("local_library_document_tree_invalid_input".into());
        }
        let library = self.library(handle)?;
        let source = library
            .register_source(label, "documentTree", &format!("{GRANT_PREFIX}{uri}"))
            .map_err(|e| e.to_string())?;
        library
            .set_source_availability(&source.id, counter(&source.generation)?, "available")
            .map_err(|e| e.to_string())?;
        let generation = library.start_scan(&source.id).map_err(|e| e.to_string())?;
        Ok(
            json!({"source":library.source(&source.id).map_err(|e| e.to_string())?,
            "generation":generation.to_string(), "nextSequence":"0"}),
        )
    }

    fn document_tree_root(
        &mut self,
        handle: &str,
        source: &str,
        generation: &str,
        sequence: &str,
    ) -> Result<String, String> {
        let library = self.library(handle)?;
        let descriptor = library.source(source).map_err(|e| e.to_string())?;
        let root = descriptor
            .grant_ref
            .as_deref()
            .and_then(|g| g.strip_prefix(GRANT_PREFIX))
            .filter(|root| valid_tree(root))
            .ok_or("local_library_document_tree_scope_mismatch")?;
        if descriptor.kind != "documentTree" {
            return Err("local_library_document_tree_scope_mismatch".into());
        }
        let progress = library.progress(source).map_err(|e| e.to_string())?;
        if counter(generation)? != progress.generation {
            return Err("local_library_document_tree_stale".into());
        }
        if descriptor.availability != "available" {
            return Err("local_library_source_unavailable".into());
        }
        if !matches!(progress.state.as_str(), "running" | "complete") {
            return Err("local_library_document_tree_not_running".into());
        }
        let sequence = counter(sequence)?;
        if sequence > progress.next_sequence {
            return Err("local_library_document_tree_sequence_gap".into());
        }
        Ok(root.into())
    }

    pub(super) fn check_document_tree_batch(
        &mut self,
        handle: &str,
        source: &str,
        generation: &str,
        sequence: &str,
        entries: &[Input],
    ) -> Result<(), String> {
        let root = self.document_tree_root(handle, source, generation, sequence)?;
        if entries.len() > MAX_BATCH
            || entries
                .iter()
                .any(|e| !valid_entry(&root, &e.uri, &e.name, &e.parent_uri, &e.relative_directory))
        {
            return Err("local_library_document_tree_invalid_batch".into());
        }
        Ok(())
    }

    pub(super) fn import_document_tree_batch(
        &mut self,
        handle: &str,
        source: &str,
        generation: &str,
        sequence: &str,
        entries: Vec<Entry>,
        complete: bool,
    ) -> Result<Value, String> {
        self.import_document_tree_batch_observed(
            handle,
            source,
            generation,
            sequence,
            entries,
            complete,
            documents::observation,
        )
    }

    #[allow(clippy::too_many_arguments)]
    fn import_document_tree_batch_observed(
        &mut self,
        handle: &str,
        source: &str,
        generation: &str,
        sequence: &str,
        entries: Vec<Entry>,
        complete: bool,
        observe: impl FnMut(&File, &str) -> Result<baka_core::local_library::Observation, String>,
    ) -> Result<Value, String> {
        let root = self.document_tree_root(handle, source, generation, sequence)?;
        if entries.len() > MAX_BATCH
            || entries
                .iter()
                .any(|e| !valid_entry(&root, &e.uri, &e.name, &e.parent_uri, &e.relative_directory))
        {
            return Err("local_library_document_tree_invalid_batch".into());
        }
        let examined = entries.len();
        let ParsedBatch {
            metadata: parsed,
            observations,
            locations,
        } = read_stable_batch(&entries, observe)?;
        let library = self.library(handle)?;
        let committed = library
            .commit_directory_batch(
                source,
                counter(generation)?,
                counter(sequence)?,
                observations,
                complete,
                &locations,
            )
            .map_err(|e| e.to_string())?;
        // Look up exact locators without fetching/sorting the entire library.
        // Metadata publication uses the existing generation and observation CAS.
        let mut stored = 0;
        for (uri, metadata) in &parsed {
            if library
                .is_asset_excluded(source, uri)
                .map_err(|e| e.to_string())?
            {
                continue;
            }
            if metadata["status"] != "parsed" {
                continue;
            }
            let asset = library
                .asset_by_locator(source, uri)
                .map_err(|e| e.to_string())?;
            if library
                .store_metadata(&asset, counter(generation)?, metadata)
                .map_err(|e| e.to_string())?
            {
                stored += 1;
            }
        }
        let progress = library.progress(source).map_err(|e| e.to_string())?;
        Ok(
            json!({"examined":examined,"imported":parsed.len(),"skipped":examined-parsed.len(),
            "metadataStored":stored,"complete":complete,"replayed":committed == Commit::Replayed,
            "nextSequence":progress.next_sequence.to_string(),"source":library.source(source).map_err(|e| e.to_string())?}),
        )
    }
}

#[cfg(test)]
mod tests;
