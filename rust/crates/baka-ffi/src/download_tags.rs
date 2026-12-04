//! Transactional download tagging. Never truncate the downloaded original.
use baka_plugin_host::workspace_transport::WorkspaceRequestGuard;
use base64::Engine;
use lofty::{
    config::{ParseOptions, WriteOptions},
    file::TaggedFileExt,
    picture::{Picture, PictureType},
    prelude::TagExt,
    probe::Probe,
    tag::{ItemKey, Tag, TagType},
};
use serde::Deserialize;
use sha2::{Digest, Sha256};
use std::{
    ffi::c_char,
    fs::File,
    io::{Read, Seek, Write},
    path::Path,
    sync::Mutex,
};

mod flac;
type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;
const BUFFER: usize = 1024 * 1024;
// Also bounds aggregate peak memory when several download workers finish together.
pub(super) static WRITER: Mutex<()> = Mutex::new(());

#[derive(Deserialize, Default)]
pub(super) struct Request {
    pub(super) path: String,
    title: String,
    artist: String,
    album: Option<String>,
    album_artist: Option<String>,
    pub(super) lyrics: Option<String>,
    pub(super) cover_base64: Option<String>,
    #[serde(skip)]
    preserve_identity: bool,
}

pub(super) fn media_request(
    path: String,
    lyrics: Option<String>,
    cover_base64: Option<String>,
) -> Request {
    Request {
        path,
        lyrics,
        cover_base64,
        preserve_identity: true,
        ..Default::default()
    }
}

/// Edit the directly authorized provider descriptor without materializing music.
/// Providers do not offer the directory writer's atomic rename guarantee.
pub(super) fn write_bound_media(file: &mut File, request: &Request) -> Result<()> {
    let _guard = WRITER.lock().map_err(|_| "Tag writer lock poisoned")?;
    let before = file.metadata()?;
    let pic = picture(request)?;
    let expected_cover = pic.as_ref().map(|picture| picture.data().to_vec());
    file.rewind()?;
    let mut tagged = Probe::new(&mut *file)
        .guess_file_type()?
        .options(ParseOptions::new().read_properties(false))
        .read()?;
    let ty = tagged.primary_tag_type();
    if tagged.primary_tag().is_none() {
        tagged.insert_tag(Tag::new(ty));
    }
    let tag = tagged.primary_tag_mut().ok_or("Missing primary tag")?;
    let key = if ty == TagType::Id3v2 {
        ItemKey::UnsyncLyrics
    } else {
        ItemKey::Lyrics
    };
    if let Some(value) = &request.lyrics {
        tag.insert_text(key, value.clone());
    }
    if let Some(pic) = pic {
        tag.remove_picture_type(PictureType::CoverFront);
        tag.push_picture(pic);
    }
    let after = file.metadata()?;
    if after.len() != before.len() || after.modified()? != before.modified()? {
        return Err("Source changed while preparing tags".into());
    }
    file.rewind()?;
    tag.save_to(file, WriteOptions::default())?;
    file.sync_all()?;
    file.rewind()?;
    let readback = Probe::new(&mut *file)
        .guess_file_type()?
        .options(ParseOptions::new().read_properties(false))
        .read()?;
    let result = readback.primary_tag().ok_or("Tag readback missing")?;
    if request
        .lyrics
        .as_deref()
        .is_some_and(|value| result.get_string(key) != Some(value))
    {
        return Err("Lyrics readback mismatch".into());
    }
    if expected_cover.as_ref().is_some_and(|expected| {
        !result
            .pictures()
            .iter()
            .any(|picture| picture.data() == expected)
    }) {
        return Err("Cover readback mismatch".into());
    }
    Ok(())
}

fn normalize_cover(bytes: Vec<u8>) -> Result<Vec<u8>> {
    if bytes.len() >= 12 && &bytes[..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        use image::{ImageFormat, ImageReader, Limits};
        let mut reader = ImageReader::with_format(std::io::Cursor::new(bytes), ImageFormat::WebP);
        let mut limits = Limits::default();
        limits.max_image_width = Some(8192);
        limits.max_image_height = Some(8192);
        limits.max_alloc = Some(128 * 1024 * 1024);
        reader.limits(limits);
        let image = reader
            .decode()
            .map_err(|_| "download_cover_transcode_failed")?;
        let mut jpeg = Vec::new();
        image::codecs::jpeg::JpegEncoder::new_with_quality(&mut jpeg, 90)
            .encode_image(&image)
            .map_err(|_| "download_cover_transcode_failed")?;
        return Ok(jpeg);
    }
    Ok(bytes)
}

fn picture(request: &Request) -> Result<Option<Picture>> {
    let Some(encoded) = &request.cover_base64 else {
        return Ok(None);
    };
    if encoded.len() > 14 * 1024 * 1024 {
        return Err("Cover exceeds limit".into());
    }
    let bytes = base64::engine::general_purpose::STANDARD.decode(encoded)?;
    if bytes.len() > 10 * 1024 * 1024 {
        return Err("Cover exceeds 10 MiB".into());
    }
    let bytes = normalize_cover(bytes)?;
    if bytes.len() > 10 * 1024 * 1024 {
        return Err("Cover exceeds 10 MiB after conversion".into());
    }
    let mut pic = Picture::from_reader(&mut std::io::Cursor::new(bytes))?;
    pic.set_pic_type(PictureType::CoverFront);
    Ok(Some(pic))
}

/// Explicit userspace copies avoid platform-specific copy_file_range/sendfile paths.
fn copy_hash<R: Read, W: Write>(input: &mut R, output: &mut W) -> Result<(u64, [u8; 32])> {
    let mut buffer = vec![0; BUFFER];
    let mut hash = Sha256::new();
    let mut count = 0;
    loop {
        let n = match input.read(&mut buffer) {
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            other => other?,
        };
        if n == 0 {
            break;
        }
        output.write_all(&buffer[..n])?;
        hash.update(&buffer[..n]);
        count += n as u64;
    }
    Ok((count, hash.finalize().into()))
}

/// Replace the directory entry while readers retain their original inode.
/// Windows MoveFileEx cannot replace an open destination even when it shares
/// delete access; Windows 10 POSIX rename semantics provide that guarantee.
fn persist_original(temporary: tempfile::NamedTempFile, destination: &Path) -> std::io::Result<()> {
    #[cfg(not(windows))]
    {
        temporary
            .persist(destination)
            .map(|_| ())
            .map_err(|error| error.error)
    }
    #[cfg(windows)]
    {
        // Prefer the regular atomic replacement when no existing reader pins
        // the destination; retain POSIX replacement for active original leases.
        let temporary = match temporary.persist(destination) {
            Ok(_) => return Ok(()),
            Err(error) => error.file,
        };
        use std::{
            ffi::c_void,
            os::windows::{ffi::OsStrExt, fs::OpenOptionsExt, io::AsRawHandle},
        };
        #[repr(C)]
        struct RenameInfo {
            flags: u32,
            root: *mut c_void,
            length: u32,
            name: [u16; 1],
        }
        #[link(name = "kernel32")]
        unsafe extern "system" {
            fn SetFileInformationByHandle(
                file: *mut c_void,
                class: u32,
                information: *const c_void,
                size: u32,
            ) -> i32;
        }
        let mut name: Vec<u16> = destination.as_os_str().encode_wide().collect();
        // FILE_RENAME_INFO consumes an NT object-manager name, whereas
        // canonicalize returns the Win32 verbatim-path spelling.
        if name.starts_with(&[92, 92, 63, 92]) {
            name[1] = 63; // \\?\ -> \??\, retaining long-path support.
        }
        let offset = std::mem::offset_of!(RenameInfo, name);
        let bytes = offset
            .checked_add(
                name.len()
                    .checked_mul(2)
                    .ok_or_else(|| std::io::Error::other("Tag destination too long"))?,
            )
            .ok_or_else(|| std::io::Error::other("Tag destination too long"))?;
        let mut aligned = vec![0usize; bytes.div_ceil(std::mem::size_of::<usize>())];
        let information = aligned.as_mut_ptr().cast::<RenameInfo>();
        // The aligned buffer contains the header plus the full counted UTF-16 name.
        unsafe {
            (*information).flags = 3; // REPLACE_IF_EXISTS | POSIX_SEMANTICS
            (*information).root = std::ptr::null_mut();
            (*information).length = u32::try_from(name.len() * 2)
                .map_err(|_| std::io::Error::other("Tag destination too long"))?;
            std::ptr::copy_nonoverlapping(
                name.as_ptr(),
                aligned.as_mut_ptr().cast::<u8>().add(offset).cast::<u16>(),
                name.len(),
            );
        }
        // DELETE access is required for rename. Its lifetime ends before callers
        // reopen the result, including readers that do not themselves share delete.
        let rename_error = {
            let handle = std::fs::OpenOptions::new()
                .access_mode(0x0001_0000 | 0x80)
                .share_mode(7)
                .open(temporary.path())?;
            let result = unsafe {
                SetFileInformationByHandle(
                    handle.as_raw_handle(),
                    22,
                    information.cast(),
                    u32::try_from(bytes)
                        .map_err(|_| std::io::Error::other("Tag destination too long"))?,
                )
            };
            // CloseHandle must not overwrite the rename diagnostic.
            (result == 0).then(std::io::Error::last_os_error)
        };
        if let Some(error) = rename_error {
            return Err(error);
        }
        // The temporary name no longer exists. Its destructor only cleans that
        // old name; the newly published destination remains owned by the user.
        drop(temporary);
        Ok(())
    }
}

pub(super) fn write_tags(request: &Request) -> Result<serde_json::Value> {
    write_transaction(request, |_| Ok(()))
}

fn write_transaction(
    request: &Request,
    before_commit: impl FnOnce(&Path) -> Result<()>,
) -> Result<serde_json::Value> {
    write_transaction_inner(request, before_commit, None)
}

fn write_transaction_inner(
    request: &Request,
    before_commit: impl FnOnce(&Path) -> Result<()>,
    root: Option<&WorkspaceRequestGuard>,
) -> Result<serde_json::Value> {
    let _guard = WRITER.lock().map_err(|_| "Tag writer lock poisoned")?;
    if let Some(root) = root {
        root.publish(|| Ok(()))?;
    }
    let path = std::fs::canonicalize(&request.path)?;
    let parent = path
        .parent()
        .ok_or("Missing parent directory")?
        .to_path_buf();
    let mut source = File::open(&path)?;
    let before = source.metadata()?;
    if !before.is_file() {
        return Err("Expected a regular audio file".into());
    }
    let pic = picture(request)?;
    let mut magic = [0; 4];
    source.read_exact(&mut magic)?;
    source.rewind()?;
    let mut temporary = tempfile::Builder::new()
        .prefix(".baka-tag-")
        .suffix(".tmp")
        .tempfile_in(&parent)?;
    let is_flac = &magic == b"fLaC";
    let verification = if is_flac {
        flac::rewrite(&mut source, temporary.as_file_mut(), request, pic.as_ref())?
    } else {
        // Other formats retain Lofty's format-specific writers, only on a copy.
        let copied = copy_hash(&mut source, temporary.as_file_mut())?;
        if copied.0 != before.len() {
            return Err("Source length changed during copy".into());
        }
        temporary.as_file_mut().rewind()?;
        let check = copy_hash(temporary.as_file_mut(), &mut std::io::sink())?;
        if check != copied {
            return Err("Temporary copy verification failed".into());
        }
        write_lofty(temporary.path(), request, pic)?;
        "tag-readback"
    };
    temporary.as_file_mut().flush()?;
    temporary.as_file().sync_all()?;
    before_commit(temporary.path())?;
    let commit = move || -> Result<serde_json::Value> {
        let after = std::fs::metadata(&path)?;
        if after.len() != before.len() || after.modified()? != before.modified()? {
            return Err("Source changed while writing tags".into());
        }
        temporary.as_file().set_permissions(before.permissions())?;
        let size = temporary.as_file().metadata()?.len();
        drop(source);
        persist_original(temporary, &path)
            .map_err(|error| format!("Atomic tag replacement failed: {error}"))?;
        if std::fs::metadata(&path)?.len() != size {
            return Err("Published tag file verification failed".into());
        }
        Ok(serde_json::json!({"size":size,"source_size":before.len(),"verification":verification}))
    };
    // Preparation may be long. Only the final replacement holds the policy lock.
    let result = if let Some(root) = root {
        root.publish(|| commit().map_err(|e| e.to_string()))?
    } else {
        commit()?
    };
    #[cfg(unix)]
    let directory_synced = File::open(&parent).and_then(|f| f.sync_all()).is_ok();
    #[cfg(not(unix))]
    let directory_synced = false;
    let mut result = result;
    result["directory_synced"] = serde_json::json!(directory_synced);
    Ok(result)
}

pub(super) fn write_task_tags(
    request: Request,
    root: &WorkspaceRequestGuard,
) -> std::result::Result<serde_json::Value, String> {
    if !Path::new(&request.path).is_absolute() {
        return Err("download_tags_invalid_path".into());
    }
    write_transaction_inner(&request, |_| Ok(()), Some(root)).map_err(|e| e.to_string())
}

fn write_lofty(path: &Path, request: &Request, pic: Option<Picture>) -> Result<()> {
    let expected_cover = pic.as_ref().map(|picture| picture.data().to_vec());
    let mut file = Probe::open(path)?
        .guess_file_type()?
        .options(ParseOptions::new().read_properties(false))
        .read()?;
    let ty = file.primary_tag_type();
    // FLAC with a leading ID3 tag is deliberately rejected, not routed into
    // Lofty's whole-file FLAC writer. Downloaded native FLAC starts with fLaC.
    if file.file_type() == lofty::file::FileType::Flac {
        return Err("FLAC with leading tags is not supported by the streaming writer".into());
    }
    if file.primary_tag().is_none() {
        file.insert_tag(Tag::new(ty));
    }
    let tag = file.primary_tag_mut().ok_or("Missing primary tag")?;
    for (key, value) in [
        (ItemKey::TrackTitle, &request.title),
        (ItemKey::TrackArtist, &request.artist),
    ] {
        if !request.preserve_identity {
            tag.insert_text(key, value.clone());
        }
    }
    if let Some(value) = &request.album {
        tag.insert_text(ItemKey::AlbumTitle, value.clone());
    }
    if let Some(value) = &request.album_artist {
        tag.insert_text(ItemKey::AlbumArtist, value.clone());
    }
    let lyric_key = if ty == TagType::Id3v2 {
        ItemKey::UnsyncLyrics
    } else {
        ItemKey::Lyrics
    };
    if let Some(value) = &request.lyrics {
        tag.insert_text(lyric_key, value.clone());
    }
    if let Some(pic) = pic {
        tag.remove_picture_type(PictureType::CoverFront);
        tag.push_picture(pic);
    }
    tag.save_to_path(path, WriteOptions::default())?;
    let readback = Probe::open(path)?
        .guess_file_type()?
        .options(ParseOptions::new().read_properties(false))
        .read()?;
    let tag = readback.primary_tag().ok_or("Tag readback missing")?;
    for (key, expected) in [
        (
            ItemKey::TrackTitle,
            (!request.preserve_identity).then_some(&request.title),
        ),
        (
            ItemKey::TrackArtist,
            (!request.preserve_identity).then_some(&request.artist),
        ),
        (ItemKey::AlbumTitle, request.album.as_ref()),
        (ItemKey::AlbumArtist, request.album_artist.as_ref()),
    ] {
        if let Some(expected) = expected {
            // Empty strings may be omitted by format-specific writers.
            if tag.get_string(key).unwrap_or_default() != expected {
                return Err("Text tag readback mismatch".into());
            }
        }
    }
    if let Some(lyrics) = &request.lyrics
        && tag.get_string(lyric_key) != Some(lyrics.as_str())
    {
        return Err("Lyrics readback mismatch".into());
    }
    if expected_cover.as_ref().is_some_and(|expected| {
        !tag.pictures()
            .iter()
            .any(|picture| picture.data() == expected)
    }) {
        return Err("Cover readback mismatch".into());
    }
    Ok(())
}

/// # Safety
/// `json` points to a NUL-terminated UTF-8 request. Result uses baka_string_free.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_write_download_tags(json: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| -> std::result::Result<_, String> {
        let json = unsafe { super::read_str(json, "tag request") }?;
        let request: Request = serde_json::from_str(&json).map_err(|e| e.to_string())?;
        let result = write_tags(&request).map_err(|e| e.to_string())?;
        super::to_c_string(result.to_string())
    });
    match result {
        Ok(Ok(value)) => value,
        other => {
            super::set_last_error(match other {
                Ok(Err(e)) => e,
                _ => "Download tag writer panicked".into(),
            });
            std::ptr::null_mut()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CString;

    fn audio_bytes(bytes: &[u8], flac: bool) -> &[u8] {
        if flac {
            let mut offset = 4;
            loop {
                let last = bytes[offset] & 128 != 0;
                let size = u32::from_be_bytes([
                    0,
                    bytes[offset + 1],
                    bytes[offset + 2],
                    bytes[offset + 3],
                ]) as usize;
                offset += 4 + size;
                if last {
                    return &bytes[offset..];
                }
            }
        }
        if bytes.get(4..8) == Some(b"ftyp") {
            let mut offset = 0;
            while offset + 8 <= bytes.len() {
                let length =
                    u32::from_be_bytes(bytes[offset..offset + 4].try_into().unwrap()) as usize;
                assert!(length >= 8);
                if &bytes[offset + 4..offset + 8] == b"mdat" {
                    return &bytes[offset + 8..offset + length];
                }
                offset += length;
            }
            panic!("Missing mdat");
        }
        let offset = if bytes.starts_with(b"ID3") {
            10 + bytes[6..10]
                .iter()
                .fold(0usize, |v, b| (v << 7) | *b as usize)
        } else {
            0
        };
        let end = if bytes.len() >= 128 && &bytes[bytes.len() - 128..bytes.len() - 125] == b"TAG" {
            bytes.len() - 128
        } else {
            bytes.len()
        };
        &bytes[offset..end]
    }

    #[test]
    fn authorized_descriptor_preserves_audio_and_unrelated_tags() {
        for (name, bytes) in [
            (
                "tone.flac",
                include_bytes!("../tests/tag_fixtures/tone.flac").as_slice(),
            ),
            (
                "tone.mp3",
                include_bytes!("../tests/tag_fixtures/tone.mp3").as_slice(),
            ),
            (
                "tone.m4a",
                include_bytes!("../../baka-proxy/tests/fixtures/alac/tone-aac.m4a").as_slice(),
            ),
        ] {
            let dir = tempfile::tempdir().unwrap();
            let path = dir.path().join(name);
            std::fs::write(&path, bytes).unwrap();
            let request: Request = serde_json::from_value(serde_json::json!({"path":path,"title":"Keep title","artist":"Keep artist","album":"Keep album"})).unwrap();
            write_tags(&request).unwrap();
            let before = std::fs::read(&path).unwrap();
            let mut file = std::fs::OpenOptions::new()
                .read(true)
                .write(true)
                .open(&path)
                .unwrap();
            let request = media_request(
                String::new(),
                Some("[00:01.000]New lyrics".into()),
                Some(
                    base64::engine::general_purpose::STANDARD
                        .encode(include_bytes!("../tests/tag_fixtures/cover.png")),
                ),
            );
            write_bound_media(&mut file, &request).unwrap();
            let after = std::fs::read(&path).unwrap();
            assert_eq!(
                audio_bytes(&before, name.ends_with("flac")),
                audio_bytes(&after, name.ends_with("flac"))
            );
            let tagged = Probe::open(&path).unwrap().read().unwrap();
            let tag = tagged.primary_tag().unwrap();
            assert_eq!(tag.get_string(ItemKey::TrackTitle), Some("Keep title"));
            assert_eq!(tag.get_string(ItemKey::TrackArtist), Some("Keep artist"));
            assert_eq!(tag.get_string(ItemKey::AlbumTitle), Some("Keep album"));
            assert_eq!(
                tag.pictures()[0].data(),
                include_bytes!("../tests/tag_fixtures/cover.png")
            );
        }
    }

    #[cfg(windows)]
    #[test]
    fn reader_denying_delete_keeps_original_and_cleans_prepared_tags() {
        use std::os::windows::fs::OpenOptionsExt;
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("tone.mp3");
        let bytes = include_bytes!("../tests/tag_fixtures/tone.mp3");
        std::fs::write(&path, bytes).unwrap();
        let _held = std::fs::OpenOptions::new()
            .read(true)
            .share_mode(3)
            .open(&path)
            .unwrap();
        let error = write_tags(&media_request(
            path.to_str().unwrap().into(),
            Some("[00:01.000]New".into()),
            None,
        ))
        .unwrap_err();
        assert!(error.to_string().contains("Atomic tag replacement failed"));
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
        assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1);
    }

    #[test]
    fn held_original_reader_retains_bytes_across_atomic_tag_replacement() {
        for (name, bytes) in [
            (
                "tone.flac",
                include_bytes!("../tests/tag_fixtures/tone.flac").as_slice(),
            ),
            (
                "tone.mp3",
                include_bytes!("../tests/tag_fixtures/tone.mp3").as_slice(),
            ),
        ] {
            let dir = tempfile::tempdir().unwrap();
            let path = dir.path().join(name);
            std::fs::write(&path, bytes).unwrap();
            let mut held = File::open(&path).unwrap();
            let lyrics = "[00:01.000]New lyrics";
            write_tags(&media_request(
                path.to_str().unwrap().into(),
                Some(lyrics.into()),
                None,
            ))
            .unwrap();
            let mut original = Vec::new();
            held.rewind().unwrap();
            held.read_to_end(&mut original).unwrap();
            assert_eq!(original, bytes);
            let cover = base64::engine::general_purpose::STANDARD
                .encode(include_bytes!("../tests/tag_fixtures/cover.png"));
            write_tags(&media_request(
                path.to_str().unwrap().into(),
                None,
                Some(cover),
            ))
            .unwrap();
            original.clear();
            held.rewind().unwrap();
            held.read_to_end(&mut original).unwrap();
            assert_eq!(original, bytes);
            let tagged = Probe::open(&path).unwrap().read().unwrap();
            let tag = tagged.primary_tag().unwrap();
            let key = if name.ends_with("mp3") {
                ItemKey::UnsyncLyrics
            } else {
                ItemKey::Lyrics
            };
            assert_eq!(tag.get_string(key), Some(lyrics));
            assert_eq!(
                tag.pictures()[0].data(),
                include_bytes!("../tests/tag_fixtures/cover.png")
            );
            assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1);
        }
    }

    #[test]
    fn real_flac_and_mp3_roundtrip_with_cover_and_lyrics() {
        let dir = tempfile::tempdir().unwrap();
        for (name, input) in [
            (
                "tone.flac",
                include_bytes!("../tests/tag_fixtures/tone.flac").as_slice(),
            ),
            (
                "tone.mp3",
                include_bytes!("../tests/tag_fixtures/tone.mp3").as_slice(),
            ),
        ] {
            let path = dir.path().join(name);
            std::fs::write(&path, input).unwrap();
            let request = Request {
                path: path.to_str().unwrap().into(),
                preserve_identity: false,
                title: "中文标题".into(),
                artist: "A / B".into(),
                album: Some("Album".into()),
                album_artist: Some("A".into()),
                lyrics: Some("[00:01.000]歌词\n[00:02.000]第二行".into()),
                cover_base64: Some(
                    base64::engine::general_purpose::STANDARD
                        .encode(include_bytes!("../tests/tag_fixtures/cover.png")),
                ),
            };
            for _ in 0..2 {
                write_tags(&request).unwrap();
                let readback = Probe::open(&path).unwrap().read().unwrap();
                let tag = readback.primary_tag().unwrap();
                assert_eq!(
                    tag.get_string(ItemKey::TrackTitle),
                    Some(request.title.as_str())
                );
                let key = if name.ends_with("mp3") {
                    ItemKey::UnsyncLyrics
                } else {
                    ItemKey::Lyrics
                };
                assert_eq!(tag.get_string(key), request.lyrics.as_deref());
                assert_eq!(
                    tag.pictures()
                        .iter()
                        .filter(|p| p.pic_type() == PictureType::CoverFront)
                        .count(),
                    1
                );
                assert_eq!(
                    tag.pictures()[0].data(),
                    include_bytes!("../tests/tag_fixtures/cover.png")
                );
            }
        }
    }

    #[test]
    fn task_revocation_after_tag_preparation_keeps_audio_and_removes_temporary() {
        use baka_plugin_host::workspace_transport::WorkspaceTransport;
        use serde_json::json;
        let gate = WorkspaceTransport::default();
        let command = |command| {
            gate.command(json!({"version":1,"command":command}))
                .unwrap()
        };
        command(json!({"op":"restore","preferences":null}));
        for transition in [
            json!({"type":"unlock","confirmed":true}),
            json!({"type":"switch","mode":"online"}),
        ] {
            let revision = command(json!({"op":"snapshot"}))["revision"].clone();
            command(json!({"op":"commit","revision":revision,"transition":transition}));
        }
        let permit = command(json!({"op":"permit","capability":"download"}));
        let mut owner = crate::workspace_download_tasks::Owner::default();
        let dir = tempfile::tempdir().unwrap();
        for (generation, name) in ["tone.mp3", "tone.flac"].into_iter().enumerate() {
            let lease = owner.command(&gate, json!({"version":1,"command":{"op":"start","taskId":"tags","generation":generation.to_string(),"permit":permit}})).unwrap()["lease"].as_str().unwrap().to_owned();
            let root = owner.guard(&lease).unwrap();
            let input = if name.ends_with("mp3") {
                include_bytes!("../tests/tag_fixtures/tone.mp3").as_slice()
            } else {
                include_bytes!("../tests/tag_fixtures/tone.flac").as_slice()
            };
            let path = dir.path().join(name);
            std::fs::write(&path, input).unwrap();
            let result = write_transaction_inner(
                &Request {
                    path: path.to_str().unwrap().into(),
                    title: "stale".into(),
                    ..Default::default()
                },
                |_| {
                    owner.command(
                        &gate,
                        json!({"version":1,"command":{"op":"release","lease":lease}}),
                    )?;
                    Ok(())
                },
                Some(&root),
            );
            assert!(result.is_err());
            assert_eq!(std::fs::read(&path).unwrap(), input);
        }
        assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 2);
    }

    #[test]
    fn webp_cover_is_converted_to_jpeg_and_invalid_webp_rejected() {
        let mut bytes = Vec::new();
        image::codecs::webp::WebPEncoder::new_lossless(&mut bytes)
            .encode(&[10, 20, 30], 1, 1, image::ExtendedColorType::Rgb8)
            .unwrap();
        let jpeg = normalize_cover(bytes).unwrap();
        assert_eq!(
            image::guess_format(&jpeg).unwrap(),
            image::ImageFormat::Jpeg
        );
        assert_eq!(image::load_from_memory(&jpeg).unwrap().width(), 1);
        assert!(normalize_cover(b"RIFF0000WEBPbad".to_vec()).is_err());
    }

    #[test]
    fn failure_before_commit_preserves_original_and_cleans_temp() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("tone.flac");
        let input = include_bytes!("../tests/tag_fixtures/tone.flac");
        std::fs::write(&path, input).unwrap();
        let result = write_transaction(
            &Request {
                path: path.to_str().unwrap().into(),
                preserve_identity: false,
                title: "new".into(),
                ..Default::default()
            },
            |tmp| {
                assert!(tmp.exists());
                Err("injected interruption before atomic replace".into())
            },
        );
        assert!(result.is_err());
        assert_eq!(std::fs::read(&path).unwrap(), input);
        assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1);
    }

    #[test]
    fn ffi_rejects_null_and_malformed_requests() {
        assert!(unsafe { baka_write_download_tags(std::ptr::null()) }.is_null());
        let bad = CString::new("{}").unwrap();
        assert!(unsafe { baka_write_download_tags(bad.as_ptr()) }.is_null());
        assert!(!crate::take_last_error().is_empty());
    }
}
