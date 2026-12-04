//! Strict worker-isolate protocol. One lazily opened database per engine.
use baka_core::local_library::Observation;
use baka_local_library::{Commit, Library};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    path::Path,
    sync::atomic::{AtomicU64, Ordering},
};

mod document_lyrics;
mod document_tree;
mod documents;
mod embed;
mod lyrics;
mod media_store;
mod metadata;

fn directory_scope(
    grant: &str,
    path: &Path,
) -> std::io::Result<baka_original_io::scope::ScopeLease> {
    #[cfg(target_os = "ios")]
    if let Some(id) = grant.strip_prefix(baka_local_library::directory::IOS_DIRECTORY_GRANT_PREFIX)
    {
        return baka_original_io::scope::acquire_directory(id, path);
    }
    let _ = grant;
    baka_original_io::scope::acquire(path)
}

static NEXT_HANDLE: AtomicU64 = AtomicU64::new(1);

#[derive(Default)]
pub(super) struct Owner {
    opened: Option<(String, Library)>,
    artwork_cache: Option<std::path::PathBuf>,
    scan: Option<ScanSession>,
    roots: std::collections::HashMap<String, RootBinding>,
    documents: std::collections::HashMap<String, documents::Binding>,
}

struct RootBinding {
    directory: std::path::PathBuf,
    grant_ref: String,
    generation: u64,
}

struct ScanSession {
    token: String,
    source: String,
    scan: baka_local_library::directory_import::DirectoryImport,
    next: u64,
    enriching: bool,
    metadata_cursor: Option<String>,
    last: Option<(u64, usize, Value)>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Request {
    version: u32,
    command: Command,
}

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "camelCase", deny_unknown_fields)]
enum Command {
    DeleteAsset {
        handle: String,
        #[serde(rename = "assetId")]
        asset_id: String,
        #[serde(rename = "trackId")]
        track_id: String,
    },
    Open {
        directory: String,
    },
    Close {
        handle: String,
    },
    Execute {
        handle: String,
        action: Action,
    },
    EmbedMedia {
        handle: String,
        #[serde(rename = "assetId")]
        asset_id: String,
        #[serde(rename = "trackId")]
        track_id: String,
        lyrics: Option<String>,
        #[serde(rename = "coverBase64")]
        cover_base64: Option<String>,
    },
    ResolveAsset {
        handle: String,
        #[serde(rename = "assetId")]
        asset_id: String,
    },
    ResolveMetadata {
        handle: String,
        #[serde(rename = "assetId")]
        asset_id: String,
    },
    ResolveArtwork {
        handle: String,
        #[serde(rename = "assetId")]
        asset_id: String,
    },
    ResolveLyrics {
        handle: String,
        #[serde(rename = "assetId")]
        asset_id: String,
    },
    ImportDocument {
        handle: String,
        uri: String,
        name: String,
        fd: i32,
    },
    BindDocument {
        handle: String,
        #[serde(rename = "assetId")]
        asset_id: String,
        fd: i32,
        name: Option<String>,
    },
    DocumentTreeStart {
        handle: String,
        uri: String,
        label: String,
    },
    MediaStoreStart {
        handle: String,
    },
    MediaStoreOriginals {
        handle: String,
        source: String,
        generation: String,
        entries: Vec<media_store::Original>,
    },
    MediaStoreBatch {
        handle: String,
        source: String,
        generation: String,
        sequence: String,
        entries: Vec<media_store::Input>,
        complete: bool,
    },
    DocumentTreeBatch {
        handle: String,
        source: String,
        generation: String,
        sequence: String,
        entries: Vec<document_tree::Input>,
        complete: bool,
    },
    DocumentLyricsContext {
        handle: String,
        #[serde(rename = "assetId")]
        asset_id: String,
    },
    SelectDocumentLyrics {
        handle: String,
        #[serde(rename = "assetId")]
        asset_id: String,
        #[serde(rename = "parentUri")]
        parent_uri: String,
        entries: Vec<document_lyrics::Name>,
    },
    ResolveDocumentLyrics {
        handle: String,
        #[serde(rename = "assetId")]
        asset_id: String,
        entries: Vec<document_lyrics::Input>,
    },
    ReleaseDocument {
        handle: String,
        #[serde(rename = "assetId")]
        asset_id: String,
    },
    DirectoryBind {
        handle: String,
        source: String,
        directory: String,
        #[serde(rename = "previousDirectory")]
        previous_directory: Option<String>,
        generation: String,
        #[serde(rename = "grantRef")]
        grant_ref: String,
    },
    DirectoryStart {
        handle: String,
        source: String,
        directory: String,
    },
    DirectoryStep {
        handle: String,
        session: String,
        budget: usize,
        sequence: String,
    },
    DirectoryRelease {
        handle: String,
        session: String,
    },
}
#[derive(Deserialize)]
#[serde(
    tag = "op",
    rename_all = "camelCase",
    rename_all_fields = "camelCase",
    deny_unknown_fields
)]
enum Action {
    RemoveAsset {
        asset_id: String,
        track_id: String,
    },
    CompleteExternalDeletion {
        asset_id: String,
        track_id: String,
    },
    BrowsePlayback {
        source: Option<String>,
        query: Option<String>,
        scope: Option<Value>,
    },
    CollectionIndex {
        kind: String,
        source: Option<String>,
        limit: Option<u32>,
    },
    BrowseIndex {
        scope: Value,
    },
    BrowseTrackIds {
        scope: Value,
    },
    MetadataByIds {
        asset_ids: Vec<String>,
    },
    Asset {
        asset_id: String,
    },
    TrackDetails {
        asset_id: String,
    },
    CreateSource {},
    RegisterSource {
        label: String,
        kind: String,
        grant_ref: String,
    },
    Source {
        source: String,
    },
    SourcePage {
        after_id: Option<String>,
        limit: u32,
    },
    MissingCount {
        source: String,
    },
    WasSourceRemoved {
        kind: String,
        grant_ref: String,
    },
    RemoveMissing {
        source: String,
    },
    RemoveSource {
        source: String,
    },
    SetSourceAvailability {
        source: String,
        generation: String,
        availability: String,
    },
    Sources {
        after_id: Option<String>,
        limit: u32,
    },
    StartScan {
        source: String,
    },
    Progress {
        source: String,
    },
    Pause {
        source: String,
        generation: String,
    },
    Resume {
        source: String,
        generation: String,
    },
    Cancel {
        source: String,
        generation: String,
    },
    Fail {
        source: String,
        generation: String,
    },
    CommitBatch {
        source: String,
        generation: String,
        sequence: String,
        observations: Vec<Input>,
        complete: bool,
    },
    FoldersPage {
        source: String,
        after_id: Option<String>,
        limit: u32,
    },
    FolderTracks {
        source: String,
        directory_id: String,
        after_id: Option<String>,
        limit: u32,
    },
    AlbumGroupsPage {
        source: String,
        after_key: Option<String>,
        limit: u32,
    },
    AlbumGroupTracks {
        source: String,
        key: String,
        after_id: Option<String>,
        limit: u32,
    },
    AlbumCandidatesPage {
        source: String,
        after_id: Option<String>,
        limit: u32,
    },
    ArtistsPage {
        source: String,
        after_name: Option<String>,
        limit: u32,
    },
    ArtistTracks {
        source: String,
        artist: String,
        after_id: Option<String>,
        limit: u32,
    },
    MetadataPage {
        source: String,
        after_id: Option<String>,
        limit: u32,
    },
    IsFavorite {
        track_id: String,
    },
    CreatePlaylist {
        title: String,
    },
    CreatePlaylistWithTrack {
        title: String,
        track_id: String,
        asset_id: String,
    },
    Playlist {
        id: String,
    },
    Playlists {
        after_id: Option<String>,
        limit: u32,
    },
    RenamePlaylist {
        id: String,
        title: String,
    },
    DeletePlaylist {
        id: String,
    },
    SavePlaylistOrder {
        ids: Vec<String>,
    },
    DeletePlaylists {
        ids: Vec<String>,
    },
    RemovePlaylistTracks {
        id: String,
        tracks: Vec<PlaylistTrackIdentity>,
    },
    SetPlaylistTrack {
        id: String,
        track_id: String,
        asset_id: String,
        present: bool,
    },
    AddPlaylistTracks {
        id: String,
        tracks: Vec<PlaylistTrackIdentity>,
    },
    MovePlaylistTrack {
        id: String,
        track_id: String,
        asset_id: String,
        expected_position: String,
        direction: String,
    },
    PlaylistPlayback {
        id: String,
    },
    PlaylistPage {
        id: String,
        after_position: String,
        limit: u32,
    },
    SetFavorite {
        track_id: String,
        asset_id: String,
        favorite: bool,
    },
    FolderPlayback {
        source: String,
        directory_id: String,
    },
    AlbumPlayback {
        source: String,
        key: String,
    },
    ArtistPlayback {
        source: String,
        artist: String,
    },
    FavoriteCount {},
    FavoritesPlayback {
        query: Option<String>,
    },
    AllMetadataPage {
        query: Option<String>,
        after_id: Option<String>,
        limit: u32,
    },
    AllFavoritesPage {
        query: Option<String>,
        after_id: Option<String>,
        limit: u32,
    },
    FavoritePage {
        source: String,
        query: Option<String>,
        after_id: Option<String>,
        limit: u32,
    },
    Search {
        source: String,
        query: String,
        after_id: Option<String>,
        limit: u32,
    },
    Page {
        source: String,
        after_id: Option<String>,
        limit: u32,
    },
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct PlaylistTrackIdentity {
    track_id: String,
    asset_id: String,
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Input {
    locator: String,
    size: u64,
    modified_ms: Option<i64>,
}

impl Owner {
    /// Called under the owner lock immediately after ResolveAsset validation.
    /// Keep the authorized original alive after the platform binding is released.
    pub fn playback_original(&self, resolved: &Value) -> Result<std::fs::File, String> {
        let uri = resolved["uri"]
            .as_str()
            .ok_or("local_library_asset_invalid_uri")?;
        let asset_id = resolved["assetId"]
            .as_str()
            .ok_or("local_library_asset_invalid_identity")?;
        let url = reqwest::Url::parse(uri).map_err(|_| "local_library_asset_invalid_uri")?;
        match url.scheme() {
            "content" => {
                let binding = self
                    .documents
                    .get(asset_id)
                    .ok_or("local_library_document_unbound")?;
                if binding.uri != uri {
                    return Err("local_library_document_binding_expired".into());
                }
                binding
                    .file
                    .try_clone()
                    .map_err(|_| "local_library_document_unavailable".into())
            }
            "file" => {
                let source_id = resolved["sourceId"]
                    .as_str()
                    .ok_or("local_library_source_unavailable")?;
                let root = self
                    .roots
                    .get(source_id)
                    .ok_or("local_library_directory_unbound")?;
                let _scope = directory_scope(&root.grant_ref, &root.directory)
                    .map_err(|_| "local_library_source_unavailable")?;
                let path = url
                    .to_file_path()
                    .map_err(|_| "local_library_asset_invalid_uri")?;
                baka_original_io::with_read(&path, |actual| std::fs::File::open(actual))
                    .map_err(|_| "local_library_asset_io".into())
            }
            _ => Err("local_library_asset_invalid_uri".into()),
        }
    }

    pub fn command(&mut self, value: Value) -> Result<Value, String> {
        let request: Request =
            serde_json::from_value(value).map_err(|_| "local_library_invalid_protocol")?;
        if request.version != 1 {
            return Err("local_library_unsupported_version".into());
        }
        let artwork_only = matches!(&request.command, Command::ResolveArtwork { .. });
        let metadata_only = matches!(&request.command, Command::ResolveMetadata { .. });
        let lyrics_only = matches!(&request.command, Command::ResolveLyrics { .. });
        match request.command {
            Command::DeleteAsset {
                handle,
                asset_id,
                track_id,
            } => {
                let _writer = crate::download_tags::WRITER
                    .lock()
                    .map_err(|_| "local_library_original_writer_poisoned")?;
                let asset = self
                    .library(&handle)?
                    .asset(&asset_id)
                    .map_err(|e| e.to_string())?;
                let source = self
                    .library(&handle)?
                    .source(&asset.source_id)
                    .map_err(|e| e.to_string())?;
                let binding = self
                    .roots
                    .get(&asset.source_id)
                    .ok_or("local_library_directory_unbound")?;
                if source.kind != "directory"
                    || source.availability != "available"
                    || source.generation != binding.generation.to_string()
                    || source.grant_ref.as_deref() != Some(binding.grant_ref.as_str())
                {
                    return Err("local_library_directory_binding_mismatch".into());
                }
                let root = binding.directory.clone();
                let _scope = directory_scope(&binding.grant_ref, &root)
                    .map_err(|_| "local_library_source_unavailable")?;
                let removed = self
                    .library(&handle)?
                    .delete_directory_asset(&asset_id, &track_id, &root)
                    .map_err(|e| e.to_string())?;
                self.documents.remove(&asset_id);
                Ok(json!(removed))
            }
            Command::Open { directory } => {
                if self.opened.is_some() {
                    return Err("local_library_already_open".into());
                }
                let directory = Path::new(&directory);
                if !directory.is_absolute() || !directory.is_dir() {
                    return Err("local_library_invalid_directory".into());
                }
                let directory = directory
                    .canonicalize()
                    .map_err(|_| "local_library_invalid_directory")?;
                let library =
                    Library::open(directory.join("local_library.db")).map_err(|e| e.to_string())?;
                let handle = NEXT_HANDLE
                    .try_update(Ordering::Relaxed, Ordering::Relaxed, |value| {
                        value.checked_add(1)
                    })
                    .map_err(|_| "local_library_handle_exhausted")?
                    .to_string();
                self.artwork_cache = Some(directory.join("artwork"));
                self.opened = Some((handle.clone(), library));
                Ok(json!({"handle":handle}))
            }
            Command::Close { handle } => {
                self.library(&handle)?;
                self.scan = None;
                self.roots.clear();
                self.documents.clear();
                self.opened = None;
                self.artwork_cache = None;
                Ok(Value::Null)
            }
            Command::ImportDocument {
                handle,
                uri,
                name,
                fd,
            } => {
                self.library(&handle)?;
                self.import_document(&handle, &uri, &name, documents::open_fd(fd)?)
            }
            Command::BindDocument {
                handle,
                asset_id,
                fd,
                name,
            } => {
                self.library(&handle)?;
                match name {
                    Some(name) => self.bind_document_named(
                        &handle,
                        &asset_id,
                        documents::open_fd(fd)?,
                        Some(&name),
                    ),
                    None => self.bind_document(&handle, &asset_id, documents::open_fd(fd)?),
                }
            }
            Command::MediaStoreStart { handle } => self.start_media_store(&handle),
            Command::MediaStoreOriginals {
                handle,
                source,
                generation,
                entries,
            } => self.record_media_store_originals(&handle, &source, &generation, entries),
            Command::MediaStoreBatch {
                handle,
                source,
                generation,
                sequence,
                entries,
                complete,
            } => self.import_media_store_batch(
                &handle,
                &source,
                &generation,
                &sequence,
                entries,
                complete,
            ),
            Command::DocumentTreeStart { handle, uri, label } => {
                self.start_document_tree(&handle, &uri, &label)
            }
            Command::DocumentTreeBatch {
                handle,
                source,
                generation,
                sequence,
                entries,
                complete,
            } => {
                self.check_document_tree_batch(&handle, &source, &generation, &sequence, &entries)?;
                let owned = entries
                    .into_iter()
                    .map(|entry| {
                        let file = documents::open_fd(entry.fd)?;
                        Ok(document_tree::Entry {
                            uri: entry.uri,
                            name: entry.name,
                            parent_uri: entry.parent_uri,
                            relative_directory: entry.relative_directory,
                            file,
                        })
                    })
                    .collect::<Result<Vec<_>, String>>()?;
                self.import_document_tree_batch(
                    &handle,
                    &source,
                    &generation,
                    &sequence,
                    owned,
                    complete,
                )
            }
            Command::DocumentLyricsContext { handle, asset_id } => {
                self.document_lyrics_context(&handle, &asset_id)
            }
            Command::SelectDocumentLyrics {
                handle,
                asset_id,
                parent_uri,
                entries,
            } => self.select_document_lyrics(&handle, &asset_id, &parent_uri, entries),
            Command::ResolveDocumentLyrics {
                handle,
                asset_id,
                entries,
            } => self.resolve_document_lyrics(&handle, &asset_id, entries),
            Command::ReleaseDocument { handle, asset_id } => {
                self.library(&handle)?;
                self.documents.remove(&asset_id);
                Ok(Value::Null)
            }
            Command::EmbedMedia {
                handle,
                asset_id,
                track_id,
                lyrics,
                cover_base64,
            } => self.embed_media(&handle, &asset_id, &track_id, lyrics, cover_base64),
            Command::ResolveAsset { handle, asset_id }
            | Command::ResolveMetadata { handle, asset_id }
            | Command::ResolveLyrics { handle, asset_id }
            | Command::ResolveArtwork { handle, asset_id } => {
                let library = self.library(&handle)?;
                let asset = library.asset(&asset_id).map_err(|e| e.to_string())?;
                let source = library
                    .source(&asset.source_id)
                    .map_err(|e| e.to_string())?;
                if source.availability != "available" {
                    return Err("local_library_source_unavailable".into());
                }
                if !asset.available {
                    return Err("local_library_asset_unavailable".into());
                }
                if media_store::is_source(&source)
                    || (source.kind == "documentTree"
                        && source.grant_ref.as_deref().is_some_and(|grant| {
                            grant.starts_with(documents::GRANT_PREFIX)
                                || grant.starts_with(document_tree::GRANT_PREFIX)
                        }))
                {
                    return self.resolve_document(
                        &handle,
                        &asset_id,
                        metadata_only,
                        artwork_only,
                        lyrics_only,
                    );
                }
                let root = self
                    .roots
                    .get(&asset.source_id)
                    .ok_or("local_library_directory_unbound")?;
                if source.kind != "directory"
                    || source.generation != root.generation.to_string()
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
                        .any(|c| !matches!(c, std::path::Component::Normal(_)))
                {
                    return Err("local_library_asset_outside_root".into());
                }
                // Recheck root and descendants without following links. This is
                // a point-in-time check, not an open-handle/TOCTOU guarantee.
                let mut checked = root.directory.clone();
                let materialized = source.grant_ref.as_deref().is_some_and(|grant| {
                    grant.starts_with(baka_local_library::directory::IOS_DIRECTORY_GRANT_PREFIX)
                });
                check_media_path_policy(&checked, true, materialized)?;
                let count = relative.components().count();
                for (index, component) in relative.components().enumerate() {
                    checked.push(component);
                    check_media_path_policy(&checked, index + 1 < count, materialized)?;
                }
                let canonical = path.canonicalize().map_err(|_| "local_library_asset_io")?;
                if !canonical.starts_with(&root.directory) {
                    return Err("local_library_asset_outside_root".into());
                }
                if lyrics_only {
                    let root_directory = root.directory.clone();
                    let preferred = self
                        .library(&handle)?
                        .prefer_embedded_lyrics(&asset.id, false)
                        .map_err(|e| e.to_string())?;
                    let embedded =
                        preferred.then(|| lyrics::read_document(std::fs::File::open(&canonical)));
                    let value = embedded
                        .filter(|value| value["source"] != "none")
                        .unwrap_or_else(|| lyrics::read(&canonical, &root_directory));
                    return Ok(json!({"assetId":asset.id,"trackId":asset.track_id,"lyrics":value}));
                }
                if artwork_only {
                    let artwork = self
                        .artwork_cache
                        .as_deref()
                        .and_then(|cache| metadata::artwork(&canonical, cache));
                    return Ok(
                        json!({"assetId":asset.id,"trackId":asset.track_id,"artwork":artwork}),
                    );
                }
                let before = file_stamp(&canonical);
                let metadata = metadata::read(&canonical);
                let after = file_stamp(&canonical);
                let unchanged = before.is_some()
                    && before == after
                    && before.is_some_and(|(size, modified)| {
                        let millis = modified
                            .duration_since(std::time::UNIX_EPOCH)
                            .ok()
                            .and_then(|d| i64::try_from(d.as_millis()).ok());
                        size == asset.observed.size
                            && millis.is_some()
                            && millis == asset.observed.modified_ms
                    });
                let persistence = if metadata["status"] != "parsed" {
                    "skipped"
                } else if !unchanged {
                    "stale"
                } else {
                    match self.library(&handle)?.store_metadata(
                        &asset,
                        counter(&source.generation).map_err(|e| e.to_string())?,
                        &metadata,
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
                    return Ok(json!({"metadata":metadata,"metadataPersistence":persistence}));
                }
                let artwork = self
                    .artwork_cache
                    .as_deref()
                    .and_then(|cache| metadata::artwork(&canonical, cache));
                let uri = reqwest::Url::from_file_path(canonical)
                    .map_err(|_| "local_library_asset_invalid_uri")?;
                Ok(json!({"assetId":asset.id,"trackId":asset.track_id,
                    "sourceId":asset.source_id,"uri":uri.as_str(),"artwork":artwork,"metadata":metadata,"metadataPersistence":persistence}))
            }
            Command::DirectoryBind {
                handle,
                source,
                directory,
                previous_directory,
                generation,
                grant_ref,
            } => {
                let descriptor = self
                    .library(&handle)?
                    .source(&source)
                    .map_err(|e| e.to_string())?;
                let generation = counter(&generation).map_err(|e| e.to_string())?;
                if descriptor.kind != "directory"
                    || descriptor.availability != "available"
                    || descriptor.grant_ref.as_deref() != Some(grant_ref.as_str())
                    || descriptor.generation != generation.to_string()
                {
                    return Err("local_library_directory_binding_mismatch".into());
                }
                // Reject textual UNC/device roots before any filesystem access.
                // Mapped drives/mounts still require the platform adapter's check.
                if directory.starts_with("\\") || directory.starts_with("//") {
                    return Err("local_library_directory_network_path".into());
                }
                let path = Path::new(&directory);
                if !path.is_absolute() {
                    return Err("local_library_invalid_directory".into());
                }
                let _scope = directory_scope(&grant_ref, path)
                    .map_err(|_| "local_library_invalid_directory")?;
                let metadata = std::fs::symlink_metadata(path)
                    .map_err(|_| "local_library_invalid_directory")?;
                if !metadata.is_dir() || metadata.file_type().is_symlink() {
                    return Err("local_library_invalid_directory".into());
                }
                let directory = path
                    .canonicalize()
                    .map_err(|_| "local_library_invalid_directory")?;
                let ios = grant_ref
                    .starts_with(baka_local_library::directory::IOS_DIRECTORY_GRANT_PREFIX)
                    || grant_ref == baka_local_library::directory::IOS_COPIED_MUSIC_GRANT;
                if !ios && previous_directory.is_some() {
                    return Err("local_library_directory_binding_mismatch".into());
                }
                if self.scan.as_ref().is_some_and(|scan| scan.source == source)
                    && (!ios
                        || self
                            .roots
                            .get(&source)
                            .is_none_or(|root| root.directory == directory))
                {
                    return Err("local_library_scan_already_open".into());
                }
                let rebound = if ios {
                    self.library(&handle)?
                        .bind_ios_directory(
                            &source,
                            generation,
                            &grant_ref,
                            &directory,
                            previous_directory.as_deref().map(Path::new),
                        )
                        .map_err(|e| e.to_string())?
                } else {
                    descriptor
                };
                let rebound_generation = counter(&rebound.generation).map_err(|e| e.to_string())?;
                let relocated = rebound_generation != generation;
                let generation = rebound_generation;
                if self.scan.as_ref().is_some_and(|scan| {
                    scan.source == source && scan.scan.generation() != generation
                }) {
                    self.scan.take();
                }
                let result = json!({"directory":directory,"source":rebound,"relocated":relocated});
                self.roots.insert(
                    source,
                    RootBinding {
                        directory,
                        grant_ref,
                        generation,
                    },
                );
                Ok(result)
            }
            Command::DirectoryStart {
                handle,
                source,
                directory,
            } => {
                self.library(&handle)?;
                if self.scan.is_some() {
                    return Err("local_library_scan_already_open".into());
                }
                let descriptor = self
                    .library(&handle)?
                    .source(&source)
                    .map_err(|e| e.to_string())?;
                let binding = self
                    .roots
                    .get(&source)
                    .ok_or("local_library_directory_not_bound")?;
                if binding.generation.to_string() != descriptor.generation
                    || descriptor.grant_ref.as_deref() != Some(binding.grant_ref.as_str())
                {
                    return Err("local_library_directory_binding_expired".into());
                }
                // Compare lexical input to the already canonical root before I/O.
                // No second caller-provided root is traversed here.
                if Path::new(&directory) != binding.directory {
                    return Err("local_library_directory_root_mismatch".into());
                }
                let token = NEXT_HANDLE
                    .try_update(Ordering::Relaxed, Ordering::Relaxed, |value| {
                        value.checked_add(1)
                    })
                    .map_err(|_| "local_library_handle_exhausted")?
                    .to_string();
                let _scope = directory_scope(&binding.grant_ref, &binding.directory)
                    .map_err(|_| "local_library_source_unavailable")?;
                let scan = baka_local_library::directory_import::DirectoryImport::start(
                    self.library(&handle)?,
                    &source,
                    Path::new(&directory),
                )
                .map_err(|e| e.to_string())?;
                let generation = scan.generation().to_string();
                self.roots.get_mut(&source).unwrap().generation = scan.generation();
                self.scan = Some(ScanSession {
                    token: token.clone(),
                    source,
                    scan,
                    next: 0,
                    enriching: false,
                    metadata_cursor: None,
                    last: None,
                });
                Ok(json!({"session":token,"generation":generation}))
            }
            Command::DirectoryStep {
                handle,
                session,
                budget,
                sequence,
            } => {
                self.library(&handle)?;
                let sequence = counter(&sequence).map_err(|e| e.to_string())?;
                let active = self.scan.as_mut().ok_or("local_library_scan_not_open")?;
                if active.token != session {
                    return Err("local_library_stale_scan".into());
                }
                let library = &mut self.opened.as_mut().unwrap().1;
                let progress = library
                    .progress(&active.source)
                    .map_err(|e| e.to_string())?;
                if progress.generation != active.scan.generation() {
                    return Err("local_import_stale_generation".into());
                }
                if !matches!(progress.state.as_str(), "running" | "paused" | "complete") {
                    return Err("local_import_not_running".into());
                }
                if let Some((previous, previous_budget, response)) = &active.last
                    && sequence == *previous
                {
                    if budget != *previous_budget {
                        return Err("local_library_step_replay_mismatch".into());
                    }
                    return Ok(response.clone());
                }
                if sequence != active.next {
                    return Err("local_library_step_sequence_mismatch".into());
                }
                let next = active
                    .next
                    .checked_add(1)
                    .ok_or("local_library_step_exhausted")?;
                // Audio admission precedes commits; tag enrichment remains a
                // separate bounded stage so optional tags never decide admission.
                // The caller's sequence remains replayable across both stages.
                if !(1..=256).contains(&budget) {
                    return Err("local_library_invalid_protocol".into());
                }
                let response = if active.enriching {
                    let source = active.source.clone();
                    let cursor = active.metadata_cursor.clone();
                    let descriptor = library.source(&source).map_err(|e| e.to_string())?;
                    if descriptor.availability != "available" {
                        return Err("local_library_source_unavailable".into());
                    }
                    let root = self
                        .roots
                        .get(&source)
                        .ok_or("local_library_directory_unbound")?;
                    if descriptor.generation != root.generation.to_string()
                        || descriptor.grant_ref.as_deref() != Some(root.grant_ref.as_str())
                    {
                        return Err("local_library_directory_binding_mismatch".into());
                    }
                    let entry = library
                        .metadata_page(&source, cursor.as_deref(), 1)
                        .map_err(|e| e.to_string())?
                        .into_iter()
                        .next();
                    let complete = entry.is_none();
                    if let Some(entry) = entry {
                        if entry.asset.available && (entry.metadata.is_none() || entry.stale) {
                            let result = self.command(json!({"version":1,"command":{
                                "op":"resolveMetadata","handle":handle,"assetId":entry.asset.id}}));
                            // An unreadable/disappearing file must not prevent tags for
                            // the rest of the folder. Never erase prior metadata here.
                            if let Err(error) = result
                                && !matches!(
                                    error.as_str(),
                                    "local_library_asset_io"
                                        | "local_library_asset_file_missing"
                                        | "local_library_asset_not_file"
                                        | "local_library_asset_link"
                                        | "local_library_asset_permission_denied"
                                )
                            {
                                return Err(error);
                            }
                        }
                        self.scan.as_mut().unwrap().metadata_cursor = Some(entry.asset.id);
                    }
                    json!({"examined":0,"skipped":0,"imported":0,"complete":complete,
                        "enriching":!complete,"nextSequence":next.to_string()})
                } else {
                    let materialized = active.scan.requires_materialization();
                    let step = active
                        .scan
                        .step_checked(library, budget.min(8), |observation| {
                            if materialized {
                                metadata::scan_audio_materialized(observation)
                            } else {
                                Ok(metadata::scan_audio(observation))
                            }
                        })
                        .map_err(|e| e.to_string())?;
                    active.enriching = step.complete;
                    json!({"examined":step.examined,"skipped":step.skipped,
                        "imported":step.imported,"complete":false,"enriching":step.complete,
                        "nextSequence":next.to_string()})
                };
                let active = self.scan.as_mut().unwrap();
                active.last = Some((sequence, budget, response.clone()));
                active.next = next;
                Ok(response)
            }

            Command::DirectoryRelease { handle, session } => {
                self.library(&handle)?;
                if self.scan.as_ref().map(|s| s.token.as_str()) != Some(session.as_str()) {
                    return Err("local_library_stale_scan".into());
                }
                // Resource release is not durable cancellation. Call cancel
                // first when abandoning an active import; close/restart also
                // leaves partial progress, never marks unseen files missing.
                self.scan = None;
                Ok(Value::Null)
            }
            Command::Execute { handle, action } => {
                let removed_asset = match &action {
                    Action::RemoveAsset { asset_id, .. }
                    | Action::CompleteExternalDeletion { asset_id, .. } => Some(asset_id.clone()),
                    _ => None,
                };
                let removed_source = match &action {
                    Action::RemoveSource { source } => Some(source.clone()),
                    _ => None,
                };
                let revoked_source = match &action {
                    Action::SetSourceAvailability {
                        source,
                        availability,
                        ..
                    } if availability != "available" => Some(source.clone()),
                    _ => None,
                };
                let library = self.library(&handle)?;
                let result = execute(library, action).map_err(|e| e.to_string())?;
                if let Some(asset) = removed_asset {
                    self.documents.remove(&asset);
                }
                if let Some(source) = removed_source {
                    self.roots.remove(&source);
                    self.documents
                        .retain(|_, binding| binding.source_id != source);
                    if self.scan.as_ref().is_some_and(|scan| scan.source == source) {
                        self.scan = None;
                    }
                }
                if let Some(source) = revoked_source {
                    self.documents
                        .retain(|_, binding| binding.source_id != source);
                }
                Ok(result)
            }
        }
    }
    fn library(&mut self, handle: &str) -> Result<&mut Library, String> {
        let (current, library) = self.opened.as_mut().ok_or("local_library_not_open")?;
        if current != handle {
            return Err("local_library_stale_handle".into());
        }
        Ok(library)
    }
}
fn counter(value: &str) -> baka_local_library::Result<u64> {
    let result = value
        .parse::<u64>()
        .map_err(|_| baka_local_library::Error::InvalidInput)?;
    if result.to_string() != value {
        return Err(baka_local_library::Error::InvalidInput);
    }
    Ok(result)
}
fn execute(library: &mut Library, action: Action) -> baka_local_library::Result<Value> {
    Ok(match action {
        Action::RemoveAsset { asset_id, track_id } => {
            json!(library.remove_asset(&asset_id, &track_id)?)
        }
        Action::CompleteExternalDeletion { asset_id, track_id } => {
            json!(library.complete_external_deletion(&asset_id, &track_id)?)
        }
        Action::BrowsePlayback {
            source,
            query,
            scope,
        } => {
            if let Some(scope) = scope {
                library.browse_scope_playback(&scope)?
            } else {
                library.browse_playback(source.as_deref(), query.as_deref())?
            }
        }
        Action::CollectionIndex {
            kind,
            source,
            limit,
        } => json!(library.collection_index(&kind, source.as_deref(), limit.unwrap_or(50000))?),
        Action::RegisterSource {
            label,
            kind,
            grant_ref,
        } => json!(library.register_source(&label, &kind, &grant_ref)?),
        Action::Source { source } => json!(library.source(&source)?),
        Action::MissingCount { source } => json!(library.missing_count(&source)?),
        Action::WasSourceRemoved { kind, grant_ref } => {
            json!(library.was_source_removed(&kind, &grant_ref)?)
        }
        Action::RemoveMissing { source } => json!(library.remove_missing(&source)?),
        Action::RemoveSource { source } => json!(library.remove_source(&source)?),
        Action::SourcePage { after_id, limit } => {
            json!(library.source_page(after_id.as_deref(), limit)?)
        }
        Action::SetSourceAvailability {
            source,
            generation,
            availability,
        } => {
            json!(library.set_source_availability(&source, counter(&generation)?, &availability)?)
        }
        Action::BrowseIndex { scope } => library.browse_index(&scope)?,
        Action::BrowseTrackIds { scope } => library.browse_track_ids(&scope)?,
        Action::MetadataByIds { asset_ids } => {
            serde_json::to_value(library.metadata_by_ids(&asset_ids)?)?
        }
        Action::Asset { asset_id } => json!(library.asset(&asset_id)?),
        Action::TrackDetails { asset_id } => library.track_details(&asset_id)?,
        Action::CreateSource {} => json!({"sourceId":library.create_source()?}),
        Action::Sources { after_id, limit } => json!(library.sources(after_id.as_deref(), limit)?),
        Action::StartScan { source } => {
            json!({"generation":library.start_scan(&source)?.to_string()})
        }
        Action::Progress { source } => {
            let progress = library.progress(&source)?;
            json!({"generation":progress.generation.to_string(),
                "nextSequence":progress.next_sequence.to_string(),
                "committedObservations":progress.committed_observations.to_string(),"state":progress.state})
        }
        Action::Pause { source, generation } => {
            library.pause(&source, counter(&generation)?)?;
            Value::Null
        }
        Action::Resume { source, generation } => {
            library.resume(&source, counter(&generation)?)?;
            Value::Null
        }
        Action::Cancel { source, generation } => {
            library.cancel(&source, counter(&generation)?)?;
            Value::Null
        }
        Action::Fail { source, generation } => {
            library.fail(&source, counter(&generation)?)?;
            Value::Null
        }
        Action::FoldersPage {
            source,
            after_id,
            limit,
        } => json!(library.folders_page(&source, after_id.as_deref(), limit)?),
        Action::FolderTracks {
            source,
            directory_id,
            after_id,
            limit,
        } => json!(library.folder_tracks(&source, &directory_id, after_id.as_deref(), limit)?),
        Action::AlbumGroupsPage {
            source,
            after_key,
            limit,
        } => json!(library.album_groups_page(&source, after_key.as_deref(), limit)?),
        Action::AlbumGroupTracks {
            source,
            key,
            after_id,
            limit,
        } => json!(library.album_group_tracks(&source, &key, after_id.as_deref(), limit)?),
        Action::AlbumCandidatesPage {
            source,
            after_id,
            limit,
        } => json!(library.album_candidates_page(&source, after_id.as_deref(), limit)?),
        Action::ArtistsPage {
            source,
            after_name,
            limit,
        } => json!(library.artists_page(&source, after_name.as_deref(), limit)?),
        Action::ArtistTracks {
            source,
            artist,
            after_id,
            limit,
        } => json!(library.artist_tracks(&source, &artist, after_id.as_deref(), limit)?),
        Action::MetadataPage {
            source,
            after_id,
            limit,
        } => json!(library.metadata_page(&source, after_id.as_deref(), limit)?),
        Action::FavoriteCount {} => json!(library.favorite_count()?),
        Action::IsFavorite { track_id } => json!(library.is_favorite(&track_id)?),
        Action::CreatePlaylist { title } => json!(library.create_playlist(&title)?),
        Action::CreatePlaylistWithTrack {
            title,
            track_id,
            asset_id,
        } => json!(library.create_playlist_with_track(&title, &track_id, &asset_id)?),
        Action::Playlist { id } => json!(library.playlist(&id)?),
        Action::Playlists { after_id, limit } => {
            json!(library.playlists(after_id.as_deref(), limit)?)
        }
        Action::RenamePlaylist { id, title } => {
            library.rename_playlist(&id, &title)?;
            Value::Null
        }
        Action::DeletePlaylist { id } => {
            library.delete_playlist(&id)?;
            Value::Null
        }
        Action::SavePlaylistOrder { ids } => {
            library.save_playlist_order(&ids)?;
            Value::Null
        }
        Action::DeletePlaylists { ids } => json!(library.delete_playlists(&ids)?),
        Action::RemovePlaylistTracks { id, tracks } => {
            let tracks: Vec<_> = tracks
                .iter()
                .map(|track| (track.track_id.as_str(), track.asset_id.as_str()))
                .collect();
            json!(library.remove_playlist_tracks(&id, &tracks)?)
        }
        Action::SetPlaylistTrack {
            id,
            track_id,
            asset_id,
            present,
        } => {
            library.set_playlist_track(&id, &track_id, &asset_id, present)?;
            Value::Null
        }
        Action::AddPlaylistTracks { id, tracks } => {
            let tracks: Vec<_> = tracks
                .iter()
                .map(|track| (track.track_id.as_str(), track.asset_id.as_str()))
                .collect();
            json!(library.add_playlist_tracks(&id, &tracks)?)
        }
        Action::MovePlaylistTrack {
            id,
            track_id,
            asset_id,
            expected_position,
            direction,
        } => json!(library.move_playlist_track(
            &id,
            &track_id,
            &asset_id,
            counter(&expected_position)?,
            &direction
        )?),
        Action::PlaylistPlayback { id } => library.playlist_playback(&id)?,
        Action::PlaylistPage {
            id,
            after_position,
            limit,
        } => json!(library.playlist_page(&id, counter(&after_position)?, limit)?),
        Action::SetFavorite {
            track_id,
            asset_id,
            favorite,
        } => {
            library.set_favorite(&track_id, &asset_id, favorite)?;
            Value::Null
        }
        Action::FolderPlayback {
            source,
            directory_id,
        } => library.folder_playback(&source, &directory_id)?,
        Action::AlbumPlayback { source, key } => library.album_playback(&source, &key)?,
        Action::ArtistPlayback { source, artist } => library.artist_playback(&source, &artist)?,
        Action::FavoritesPlayback { query } => library.favorites_playback(query.as_deref())?,
        Action::AllMetadataPage {
            query,
            after_id,
            limit,
        } => json!(library.all_metadata_page(query.as_deref(), after_id.as_deref(), limit)?),
        Action::AllFavoritesPage {
            query,
            after_id,
            limit,
        } => json!(library.all_favorites_page(query.as_deref(), after_id.as_deref(), limit)?),
        Action::FavoritePage {
            source,
            query,
            after_id,
            limit,
        } => json!(library.favorite_page(&source, query.as_deref(), after_id.as_deref(), limit)?),
        Action::Search {
            source,
            query,
            after_id,
            limit,
        } => json!(library.search(&source, &query, after_id.as_deref(), limit)?),
        Action::Page {
            source,
            after_id,
            limit,
        } => json!(library.page(&source, after_id.as_deref(), limit)?),
        Action::CommitBatch {
            source,
            generation,
            sequence,
            observations,
            complete,
        } => {
            let observations = observations
                .into_iter()
                .map(|i| Observation {
                    locator: i.locator,
                    size: i.size,
                    modified_ms: i.modified_ms,
                })
                .collect();
            let result = library.commit_batch(
                &source,
                counter(&generation)?,
                counter(&sequence)?,
                observations,
                complete,
            )?;
            json!({"replayed":result==Commit::Replayed})
        }
    })
}

#[cfg(test)]
mod tests;

// No decoder probing or online fallback; the playback layer must handle errors.
fn check_media_path(path: &Path, directory: bool) -> Result<(), String> {
    check_media_path_policy(path, directory, cfg!(target_os = "ios"))
}
fn check_media_path_policy(path: &Path, directory: bool, materialized: bool) -> Result<(), String> {
    let metadata = if materialized {
        baka_local_library::directory::materialized_metadata(path)
    } else {
        std::fs::symlink_metadata(path)
    }
    .map_err(|error| match error.kind() {
        std::io::ErrorKind::NotFound => "local_library_asset_file_missing",
        std::io::ErrorKind::PermissionDenied => "local_library_asset_permission_denied",
        std::io::ErrorKind::WouldBlock => "local_library_asset_not_downloaded",
        _ => "local_library_asset_io",
    })?;
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        if metadata.file_attributes() & 0x400 != 0 {
            return Err("local_library_asset_link".into());
        }
    }
    if metadata.file_type().is_symlink() {
        return Err("local_library_asset_link".into());
    }
    if (directory && !metadata.is_dir()) || (!directory && !metadata.is_file()) {
        return Err("local_library_asset_not_file".into());
    }
    Ok(())
}

fn file_stamp(path: &Path) -> Option<(u64, std::time::SystemTime)> {
    let metadata = std::fs::symlink_metadata(path).ok()?;
    if !metadata.is_file() || metadata.file_type().is_symlink() {
        return None;
    }
    Some((metadata.len(), metadata.modified().ok()?))
}
