//! Explicit tag edits against a bound original; never imports/copies music.
use super::{Owner, counter, directory_scope, documents, metadata};
use serde_json::{Value, json};
use std::{
    fs::File,
    path::{Component, Path},
};

impl Owner {
    pub(super) fn embed_media(
        &mut self,
        handle: &str,
        asset_id: &str,
        track_id: &str,
        lyrics: Option<String>,
        cover: Option<String>,
    ) -> Result<Value, String> {
        if lyrics.is_none() && cover.is_none()
            || lyrics
                .as_ref()
                .is_some_and(|v| v.is_empty() || v.len() > super::lyrics::BYTE_LIMIT)
        {
            return Err("local_library_embed_invalid_input".into());
        }
        let library = self.library(handle)?;
        let asset = library.asset(asset_id).map_err(|e| e.to_string())?;
        let source = library
            .source(&asset.source_id)
            .map_err(|e| e.to_string())?;
        if asset.track_id != track_id {
            return Err("local_library_embed_identity_mismatch".into());
        }
        if !asset.available || source.availability != "available" {
            return Err("local_library_source_unavailable".into());
        }
        let select_embedded = lyrics.is_some();
        let request =
            crate::download_tags::media_request(asset.observed.locator.clone(), lyrics, cover);
        let (observed, parsed, artwork, embedded) = if source.kind == "directory" {
            let root = self
                .roots
                .get(&source.id)
                .ok_or("local_library_directory_unbound")?;
            if source.generation != root.generation.to_string()
                || source.grant_ref.as_deref() != Some(root.grant_ref.as_str())
            {
                return Err("local_library_directory_binding_mismatch".into());
            }
            let _scope = directory_scope(&root.grant_ref, &root.directory)
                .map_err(|_| "local_library_source_unavailable")?;
            let path = Path::new(&asset.observed.locator);
            let relative = path
                .strip_prefix(&root.directory)
                .map_err(|_| "local_library_asset_outside_root")?;
            if relative.as_os_str().is_empty()
                || relative
                    .components()
                    .any(|c| !matches!(c, Component::Normal(_)))
            {
                return Err("local_library_asset_outside_root".into());
            }
            let mut checked = root.directory.clone();
            super::check_media_path(&checked, true)?;
            let count = relative.components().count();
            for (index, component) in relative.components().enumerate() {
                checked.push(component);
                super::check_media_path(&checked, index + 1 < count)?;
            }
            let before = documents::observation(
                &File::open(path).map_err(|_| "local_library_asset_io")?,
                &asset.observed.locator,
            )?;
            if before != asset.observed {
                return Err("local_library_document_changed".into());
            }
            crate::download_tags::write_tags(&request).map_err(|e| e.to_string())?;
            let observed = documents::observation(
                &File::open(path).map_err(|_| "local_library_asset_io")?,
                &asset.observed.locator,
            )?;
            let parsed = metadata::read(path);
            let artwork = self
                .artwork_cache
                .as_deref()
                .and_then(|cache| metadata::artwork(path, cache));
            let embedded = super::lyrics::read_document(File::open(path));
            (observed, parsed, artwork, embedded)
        } else {
            self.resolve_document(handle, asset_id, false, false, true)?;
            #[allow(unused_variables)]
            let binding = self
                .documents
                .get_mut(asset_id)
                .ok_or("local_library_document_unbound")?;
            #[cfg(any(target_os = "android", target_os = "linux"))]
            {
                use std::os::fd::AsRawFd;
                let flags = unsafe { libc::fcntl(binding.file.as_raw_fd(), libc::F_GETFL) };
                if flags < 0 || flags & libc::O_ACCMODE != libc::O_RDWR {
                    return Err("local_library_document_not_writable".into());
                }
            }
            #[cfg(not(any(target_os = "android", target_os = "linux")))]
            return Err("local_library_document_platform_unsupported".into());
            #[allow(unreachable_code)]
            {
                if let Err(error) =
                    crate::download_tags::write_bound_media(&mut binding.file, &request)
                {
                    // A provider can report a late sync/readback failure after
                    // mutation. Reconcile its actual original snapshot for future
                    // reads, preserving the primary write diagnostic.
                    let current = documents::observation(&binding.file, &binding.uri).ok();
                    if let Some(observed) = &current {
                        binding.observed = observed.clone();
                        binding.lyric_choices.clear();
                    }
                    if let Some(observed) = current {
                        if let Ok(library) = self.library(handle) {
                            if let Ok(generation) = counter(&source.generation) {
                                let _ = library
                                    .refresh_embedded_observation(&asset, generation, &observed);
                            }
                        }
                    }
                    return Err(error.to_string());
                }
                let observed = documents::observation(&binding.file, &binding.uri)?;
                binding.observed = observed.clone();
                binding.lyric_choices.clear();
                let parsed =
                    metadata::read_file(binding.file.try_clone(), Path::new(&binding.name));
                let artwork = self.artwork_cache.as_deref().and_then(|cache| {
                    metadata::artwork_file_cached(binding.file.try_clone(), cache, &binding.uri)
                });
                let embedded = super::lyrics::read_document(binding.file.try_clone());
                (observed, parsed, artwork, embedded)
            }
        };
        let library = self.library(handle)?;
        let generation = counter(&source.generation).map_err(|e| e.to_string())?;
        if !library
            .refresh_embedded_observation(&asset, generation, &observed)
            .map_err(|e| e.to_string())?
        {
            return Err("local_library_document_changed".into());
        }
        library
            .prefer_embedded_lyrics(asset_id, select_embedded)
            .map_err(|e| e.to_string())?;
        let refreshed = library.asset(asset_id).map_err(|e| e.to_string())?;
        let stored = parsed["status"] == "parsed"
            && library
                .store_metadata(&refreshed, generation, &parsed)
                .map_err(|e| e.to_string())?;
        Ok(
            json!({"assetId":asset.id,"trackId":asset.track_id,"metadata":parsed,"artwork":artwork,
            "lyrics":embedded,"metadataPersistence":if stored {"stored"} else {"skipped"}}),
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use base64::Engine;
    use lofty::{file::TaggedFileExt, probe::Probe, tag::ItemKey};

    #[test]
    fn original_embed_roundtrip_preserves_identity_other_tags_and_sidecars() {
        for (name, bytes) in [
            (
                "tone.flac",
                include_bytes!("../../tests/tag_fixtures/tone.flac").as_slice(),
            ),
            (
                "tone.mp3",
                include_bytes!("../../tests/tag_fixtures/tone.mp3").as_slice(),
            ),
            (
                "tone.m4a",
                include_bytes!("../../../baka-proxy/tests/fixtures/alac/tone-aac.m4a").as_slice(),
            ),
        ] {
            let db = tempfile::tempdir().unwrap();
            let media = tempfile::tempdir().unwrap();
            let root = media.path().canonicalize().unwrap();
            let path = root.join(name);
            std::fs::write(&path, bytes).unwrap();
            let initial: crate::download_tags::Request = serde_json::from_value(json!({
                "path":path,"title":"Original title","artist":"Original artist", "album":"Keep album",
                "album_artist":"Keep album artist"})).unwrap();
            crate::download_tags::write_tags(&initial).unwrap();
            let original_audio = std::fs::read(&path).unwrap();
            let sidecar = path.with_extension("lrc");
            std::fs::write(&sidecar, "[00:01.000]Old sidecar").unwrap();
            let mut owner = Owner::default();
            let handle = owner
                .command(json!({"version":1,"command":{"op":"open","directory":db.path()}}))
                .unwrap()["handle"]
                .as_str()
                .unwrap()
                .to_owned();
            let library = owner.library(&handle).unwrap();
            let source = library
                .register_source("Music", "directory", "grant")
                .unwrap();
            library
                .set_source_availability(&source.id, 0, "available")
                .unwrap();
            let generation = library.start_scan(&source.id).unwrap();
            let observed =
                documents::observation(&File::open(&path).unwrap(), path.to_str().unwrap())
                    .unwrap();
            library
                .commit_batch(&source.id, generation, 0, vec![observed], true)
                .unwrap();
            let asset = library.page(&source.id, None, 1).unwrap().remove(0);
            owner.roots.insert(
                source.id.clone(),
                super::super::RootBinding {
                    directory: root,
                    grant_ref: "grant".into(),
                    generation,
                },
            );
            let payload = "[00:01.000]Applied lyrics";
            let result = owner
                .embed_media(
                    &handle,
                    &asset.id,
                    &asset.track_id,
                    Some(payload.into()),
                    None,
                )
                .unwrap();
            assert_eq!(result["metadataPersistence"], "stored");
            assert_eq!(result["metadata"]["title"], "Original title");
            let resolved = owner.command(json!({"version":1,"command":{"op":"resolveLyrics","handle":handle,"assetId":asset.id}})).unwrap();
            assert_eq!(resolved["lyrics"]["source"], "embedded");
            assert!(
                resolved["lyrics"]["rawLrc"]
                    .as_str()
                    .unwrap()
                    .contains("Applied lyrics")
            );
            assert_eq!(
                std::fs::read_to_string(&sidecar).unwrap(),
                "[00:01.000]Old sidecar"
            );
            let cover = base64::engine::general_purpose::STANDARD
                .encode(include_bytes!("../../tests/tag_fixtures/cover.png"));
            owner
                .embed_media(&handle, &asset.id, &asset.track_id, None, Some(cover))
                .unwrap();
            let tagged = Probe::open(&path).unwrap().read().unwrap();
            let tag = tagged.primary_tag().unwrap();
            for (key, value) in [
                (ItemKey::TrackTitle, "Original title"),
                (ItemKey::TrackArtist, "Original artist"),
                (ItemKey::AlbumTitle, "Keep album"),
                (ItemKey::AlbumArtist, "Keep album artist"),
            ] {
                assert_eq!(tag.get_string(key), Some(value));
            }
            let key = if name.ends_with("mp3") {
                ItemKey::UnsyncLyrics
            } else {
                ItemKey::Lyrics
            };
            assert_eq!(tag.get_string(key), Some(payload));
            assert_eq!(
                tag.pictures()[0].data(),
                include_bytes!("../../tests/tag_fixtures/cover.png")
            );
            assert!(
                owner
                    .library(&handle)
                    .unwrap()
                    .prefer_embedded_lyrics(&asset.id, false)
                    .unwrap()
            );
            if name.ends_with("m4a") {
                let mdat = |bytes: &[u8]| -> Vec<u8> {
                    let mut offset = 0;
                    while offset + 8 <= bytes.len() {
                        let length =
                            u32::from_be_bytes(bytes[offset..offset + 4].try_into().unwrap())
                                as usize;
                        assert!(length >= 8);
                        if &bytes[offset + 4..offset + 8] == b"mdat" {
                            return bytes[offset + 8..offset + length].to_vec();
                        }
                        offset += length;
                    }
                    panic!("Missing mdat");
                };
                assert_eq!(mdat(&original_audio), mdat(&std::fs::read(&path).unwrap()));
            }
            let before = std::fs::read(&path).unwrap();
            assert!(
                owner
                    .embed_media(
                        &handle,
                        &asset.id,
                        "wrong-track",
                        Some(payload.into()),
                        None
                    )
                    .is_err()
            );
            assert!(
                owner
                    .embed_media(
                        &handle,
                        &asset.id,
                        &asset.track_id,
                        None,
                        Some("invalid base64".into())
                    )
                    .is_err()
            );
            assert_eq!(std::fs::read(&path).unwrap(), before);
            std::fs::write(&path, b"different original").unwrap();
            assert!(
                owner
                    .embed_media(
                        &handle,
                        &asset.id,
                        &asset.track_id,
                        Some(payload.into()),
                        None
                    )
                    .is_err()
            );
            assert_eq!(std::fs::read(&path).unwrap(), b"different original");
        }
    }
}
