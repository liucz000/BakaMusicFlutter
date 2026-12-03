//! Original Android document handles. No URI-to-path inference or music copy.
use super::{Owner, lyrics, metadata};
use baka_core::local_library::Observation;
use serde_json::{Value, json};
use std::{fs::File, path::Path};

pub(super) const GRANT_PREFIX: &str = "android-original-document-v1:";
const MAX_BINDINGS: usize = 32;

pub(super) struct Binding {
    pub source_id: String,
    pub(super) generation: String,
    pub(super) uri: String,
    pub(super) name: String,
    pub(super) file: File,
    pub(super) observed: Observation,
    pub(super) lyric_choices: Vec<(String, String)>,
}

/// Duplicate an already OS-authorized descriptor while its platform owner is
/// still holding it. Rust owns this duplicate; the caller retains its descriptor.
pub(super) fn open_fd(fd: i32) -> Result<File, String> {
    if fd < 3 {
        return Err("local_library_document_invalid_fd".into());
    }
    #[cfg(any(target_os = "android", target_os = "linux"))]
    {
        use std::os::fd::FromRawFd;
        // SAFETY: fcntl accepts any integer descriptor, returning EBADF for a
        // closed/invalid one. A successful duplication returns a new owned FD.
        let duplicated = unsafe { libc::fcntl(fd, libc::F_DUPFD_CLOEXEC, 3) };
        if duplicated < 0 {
            return Err("local_library_document_unavailable".into());
        }
        // SAFETY: this FD was newly allocated above and has no other owner.
        // File closes only the duplicate; it never closes the platform's FD.
        let file = unsafe { File::from_raw_fd(duplicated) };
        if !file.metadata().is_ok_and(|m| m.is_file()) {
            return Err("local_library_document_unseekable".into());
        }
        Ok(file)
    }
    #[cfg(not(any(target_os = "android", target_os = "linux")))]
    Err("local_library_document_platform_unsupported".into())
}

pub(super) fn valid_uri(uri: &str) -> bool {
    uri.len() <= 4000
        && !uri.contains('\0')
        && uri.starts_with("content://")
        && reqwest::Url::parse(uri).is_ok_and(|u| {
            u.scheme() == "content"
                && u.host_str().is_some()
                && u.username().is_empty()
                && u.password().is_none()
                && u.fragment().is_none()
        })
}

pub(super) fn observation(file: &File, uri: &str) -> Result<Observation, String> {
    let meta = file
        .metadata()
        .map_err(|_| "local_library_document_unavailable")?;
    if !meta.is_file() {
        return Err("local_library_document_unseekable".into());
    }
    Ok(Observation {
        locator: uri.into(),
        size: meta.len(),
        modified_ms: meta
            .modified()
            .ok()
            .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
            .and_then(|d| i64::try_from(d.as_millis()).ok()),
    })
}

impl Owner {
    pub(super) fn import_document(
        &mut self,
        handle: &str,
        uri: &str,
        name: &str,
        file: File,
    ) -> Result<Value, String> {
        self.library(handle)?;
        if !valid_uri(uri)
            || name.trim().is_empty()
            || name.len() > 1024
            || name.contains(['\0', '/', '\\'])
        {
            return Err("local_library_document_invalid_input".into());
        }
        if !metadata::song_name(name) {
            return Err("local_library_document_unsupported_audio".into());
        }
        let before = observation(&file, uri)?;
        if !metadata::recognizes_audio(file.try_clone()) {
            return Err("local_library_document_unsupported_audio".into());
        }
        let parsed = metadata::read_file(file.try_clone(), Path::new(name));
        if before != observation(&file, uri)? {
            return Err("local_library_document_changed".into());
        }
        let grant = format!("{GRANT_PREFIX}{uri}");
        let library = self.library(handle)?;
        let source = library
            .register_source(name, "documentTree", &grant)
            .map_err(|e| e.to_string())?;
        library
            .set_source_availability(
                &source.id,
                super::counter(&source.generation).map_err(|e| e.to_string())?,
                "available",
            )
            .map_err(|e| e.to_string())?;
        let generation = library.start_scan(&source.id).map_err(|e| e.to_string())?;
        library
            .commit_batch(&source.id, generation, 0, vec![before], true)
            .map_err(|e| e.to_string())?;
        let asset = library
            .page(&source.id, None, 1)
            .map_err(|e| e.to_string())?
            .into_iter()
            .next()
            .ok_or("local_library_document_asset_missing")?;
        if asset.observed.locator != uri {
            return Err("local_library_document_identity_mismatch".into());
        }
        // Metadata shares the index generation; replay keeps stable collection IDs.
        let persistence = if parsed["status"] == "parsed" {
            if !library
                .store_metadata(&asset, generation, &parsed)
                .map_err(|e| e.to_string())?
            {
                return Err("local_library_document_changed".into());
            }
            "stored"
        } else {
            // Metadata failure never prevents indexing a recognized audio file.
            "skipped"
        };
        let asset = library.asset(&asset.id).map_err(|e| e.to_string())?;
        let source = library.source(&source.id).map_err(|e| e.to_string())?;
        // Import never retains a handle, mutates playback or creates a music file.
        Ok(
            json!({"source":source,"asset":asset,"metadata":parsed,"metadataPersistence":persistence}),
        )
    }

    pub(super) fn bind_document(
        &mut self,
        handle: &str,
        asset_id: &str,
        file: File,
    ) -> Result<Value, String> {
        self.bind_document_named(handle, asset_id, file, None)
    }

    pub(super) fn bind_document_named(
        &mut self,
        handle: &str,
        asset_id: &str,
        file: File,
        name: Option<&str>,
    ) -> Result<Value, String> {
        let library = self.library(handle)?;
        let asset = library.asset(asset_id).map_err(|e| e.to_string())?;
        let source = library
            .source(&asset.source_id)
            .map_err(|e| e.to_string())?;
        let single = source.grant_ref.as_deref()
            == Some(format!("{GRANT_PREFIX}{}", asset.observed.locator).as_str());
        let tree = source
            .grant_ref
            .as_deref()
            .and_then(|grant| grant.strip_prefix(super::document_tree::GRANT_PREFIX))
            .is_some_and(|root| {
                super::document_tree::contains_document(root, &asset.observed.locator)
            });
        let media = super::media_store::is_source(&source)
            && super::media_store::valid_uri(&asset.observed.locator);
        if !media
            && (source.kind != "documentTree"
                || (!single && !tree)
                || !valid_uri(&asset.observed.locator))
        {
            return Err("local_library_document_identity_mismatch".into());
        }
        let display_name = if tree || media {
            name.filter(|n| super::document_tree::valid_name(n))
                .ok_or("local_library_document_name_required")?
        } else {
            &source.label
        };
        if source.availability != "available" || !asset.available {
            return Err("local_library_source_unavailable".into());
        }
        if !self.documents.contains_key(asset_id) && self.documents.len() >= MAX_BINDINGS {
            return Err("local_library_document_handle_limit".into());
        }
        let library = self.library(handle)?;
        let observed = observation(&file, &asset.observed.locator)?;
        // MediaStore DATE_MODIFIED has second precision, unlike fstat. Keep a
        // full fstat snapshot for all subsequent reads under this binding.
        let matches = if media {
            observed.size == asset.observed.size
                && asset.observed.modified_ms.is_none_or(|mtime| {
                    observed
                        .modified_ms
                        .is_some_and(|actual| actual / 1000 == mtime / 1000)
                })
        } else {
            observed == asset.observed
        };
        if !matches && media {
            // MediaStore size/DATE_MODIFIED can lag behind the original. Its
            // authorized URI still locates this same asset: probe the open file
            // and commit a new observation rather than trusting stale cursor data
            // or asking the user to rename the song. Never relink by filename.
            if !metadata::recognizes_audio(file.try_clone())
                || observation(&file, &asset.observed.locator)? != observed
                || !library
                    .refresh_media_observation(
                        &asset,
                        super::counter(&source.generation).map_err(|e| e.to_string())?,
                        &observed,
                    )
                    .map_err(|e| e.to_string())?
            {
                return Err("local_library_document_changed".into());
            }
        } else if !matches {
            return Err("local_library_document_changed".into());
        }
        self.documents.insert(
            asset_id.into(),
            Binding {
                source_id: source.id,
                generation: source.generation,
                uri: asset.observed.locator,
                name: display_name.into(),
                file,
                observed,
                lyric_choices: Vec::new(),
            },
        );
        Ok(Value::Null)
    }

    pub(super) fn resolve_document(
        &mut self,
        handle: &str,
        asset_id: &str,
        metadata_only: bool,
        artwork_only: bool,
        lyrics_only: bool,
    ) -> Result<Value, String> {
        let library = self.library(handle)?;
        let asset = library.asset(asset_id).map_err(|e| e.to_string())?;
        let source = library
            .source(&asset.source_id)
            .map_err(|e| e.to_string())?;
        if source.availability != "available" || !asset.available {
            return Err("local_library_source_unavailable".into());
        }
        let binding = self
            .documents
            .get(asset_id)
            .ok_or("local_library_document_unbound")?;
        if binding.source_id != source.id
            || binding.generation != source.generation
            || binding.uri != asset.observed.locator
        {
            return Err("local_library_document_binding_expired".into());
        }
        if observation(&binding.file, &binding.uri)? != binding.observed {
            return Err("local_library_document_changed".into());
        }
        if lyrics_only {
            return Ok(json!({"assetId":asset.id,"trackId":asset.track_id,
                "lyrics":lyrics::read_document(binding.file.try_clone())}));
        }
        let artwork = (!metadata_only)
            .then_some(self.artwork_cache.as_deref())
            .flatten()
            .and_then(|cache| {
                metadata::artwork_file_cached(binding.file.try_clone(), cache, &binding.uri)
            });
        if artwork_only {
            return Ok(json!({"assetId":asset.id,"trackId":asset.track_id,"artwork":artwork}));
        }
        let parsed = metadata::read_file(binding.file.try_clone(), Path::new(&binding.name));
        let unchanged = observation(&binding.file, &binding.uri)? == binding.observed;
        let uri = binding.uri.clone();
        let persistence = if parsed["status"] != "parsed" {
            "skipped"
        } else if !unchanged {
            "stale"
        } else {
            match self.library(handle)?.store_metadata(
                &asset,
                super::counter(&source.generation).map_err(|e| e.to_string())?,
                &parsed,
            ) {
                Ok(true) => "stored",
                Ok(false) => "stale",
                Err(_) => "failed",
            }
        };
        if metadata_only {
            if persistence == "failed" {
                return Err("local_library_metadata_write_failed".into());
            }
            return Ok(json!({"metadata":parsed,"metadataPersistence":persistence}));
        }
        if !unchanged {
            return Err("local_library_document_changed".into());
        }
        Ok(
            json!({"assetId":asset.id,"trackId":asset.track_id,"sourceId":source.id,"uri":uri,
            "metadata":parsed,"artwork":artwork,"metadataPersistence":persistence}),
        )
    }
}

#[cfg(test)]
mod tests;
