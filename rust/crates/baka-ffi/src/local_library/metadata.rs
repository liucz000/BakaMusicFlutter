//! Read-only, best-effort metadata for an already validated local file.
//! Limits bound I/O and response text, not wall-clock latency or total allocator use.
use lofty::{
    config::ParseOptions,
    file::{AudioFile, FileType, TaggedFileExt},
    probe::Probe,
    tag::{Accessor, ItemKey},
};
use serde_json::{Value, json};
use std::{
    fs::File,
    io::{self, Read, Seek, SeekFrom},
    path::Path,
};

const BYTE_BUDGET: usize = 8 * 1024 * 1024;
const OP_BUDGET: usize = 16_384;
// Some real-world MP3 covers are larger than the old 4096px gate while still
// remaining within the shared artwork byte and decode budgets.
const MAX_ARTWORK_DIMENSION: u32 = 8192;
const MAX_ARTWORK_ALLOC: u64 = 64 * 1024 * 1024;
/// One bounded tag read supplies both lyrics and artist context for vocal rules.
pub(super) fn embedded_lyrics(path: &Path) -> (Vec<String>, Option<String>) {
    baka_original_io::with_read(path, |actual| Ok(embedded_lyrics_file(File::open(actual))))
        .unwrap_or_default()
}

pub(super) fn embedded_lyrics_file(file: io::Result<File>) -> (Vec<String>, Option<String>) {
    let read = || {
        let mut file = file.ok()?;
        file.seek(SeekFrom::Start(0)).ok()?;
        let mut reader = Budget {
            inner: file,
            bytes: BYTE_BUDGET,
            ops: OP_BUDGET,
            exhausted: false,
            io_failure: None,
        };
        let file = Probe::new(&mut reader)
            .guess_file_type()
            .ok()?
            .options(
                ParseOptions::new()
                    .read_properties(false)
                    .read_cover_art(false),
            )
            .read()
            .ok()?;
        if reader.exhausted {
            return None;
        }
        let artist = file
            .primary_tag()
            .or_else(|| file.first_tag())
            .map(|tag| {
                tag.get_strings(ItemKey::TrackArtist)
                    .take(32)
                    .filter_map(text)
                    .collect::<Vec<_>>()
                    .join(" / ")
            })
            .filter(|s| !s.is_empty());
        let raw = file
            .tags()
            .iter()
            .flat_map(|tag| {
                tag.get_strings(ItemKey::Lyrics)
                    .chain(tag.get_strings(ItemKey::UnsyncLyrics))
            })
            .take(32)
            .filter(|raw| raw.len() <= super::lyrics::BYTE_LIMIT)
            .map(str::to_owned)
            .collect();
        Some((raw, artist))
    };
    read().unwrap_or_default()
}

struct Budget<R> {
    inner: R,
    bytes: usize,
    ops: usize,
    exhausted: bool,
    io_failure: Option<io::ErrorKind>,
}
impl<R> Budget<R> {
    fn operation(&mut self) -> io::Result<()> {
        if self.ops == 0 {
            self.exhausted = true;
            return Err(io::Error::other("metadata budget"));
        }
        self.ops -= 1;
        Ok(())
    }
}
impl<R: Read> Read for Budget<R> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if buf.is_empty() {
            return Ok(0);
        }
        self.operation()?;
        if self.bytes == 0 {
            self.exhausted = true;
            return Err(io::Error::other("metadata budget"));
        }
        let length = buf.len().min(self.bytes);
        let read = self.inner.read(&mut buf[..length]).inspect_err(|error| {
            self.io_failure = Some(error.kind());
        })?;
        self.bytes -= read;
        Ok(read)
    }
}
impl<R: Seek> Seek for Budget<R> {
    fn seek(&mut self, position: SeekFrom) -> io::Result<u64> {
        self.operation()?;
        self.inner.seek(position).inspect_err(|error| {
            self.io_failure = Some(error.kind());
        })
    }
}
fn text(value: &str) -> Option<String> {
    let trimmed = value.trim();
    if trimmed.is_empty() {
        None
    } else {
        Some(trimmed.chars().take(4096).collect())
    }
}

/// Admission requires readable audio properties, not a suffix or a bare header.
pub(super) fn recognizes_audio(file: io::Result<File>) -> bool {
    file.and_then(recognizes_audio_reader).unwrap_or(false)
}
fn recognizes_audio_reader<R: Read + Seek>(mut file: R) -> io::Result<bool> {
    file.seek(SeekFrom::Start(0))?;
    let mut reader = Budget {
        inner: file,
        bytes: BYTE_BUDGET,
        ops: OP_BUDGET,
        exhausted: false,
        io_failure: None,
    };
    let recognized = Probe::new(&mut reader)
        .guess_file_type()
        .ok()
        .and_then(|probe| {
            probe
                .options(ParseOptions::new().read_tags(false).read_cover_art(false))
                .read()
                .ok()
        })
        .is_some_and(|audio| {
            let properties = audio.properties();
            !properties.duration().is_zero()
                && properties.sample_rate().is_some_and(|rate| rate > 0)
                && properties.channels().is_some_and(|channels| channels > 0)
                && if audio.file_type() == FileType::Flac {
                    flac_payload(&mut reader).unwrap_or(false)
                } else {
                    properties
                        .audio_bitrate()
                        .is_some_and(|bitrate| bitrate > 0)
                }
        });
    if let Some(kind) = reader.io_failure {
        return Err(io::Error::new(kind, "Original audio read failed"));
    }
    Ok(recognized && !reader.exhausted)
}

fn flac_payload<R: Read + Seek>(reader: &mut Budget<R>) -> io::Result<bool> {
    reader.seek(SeekFrom::Start(4))?;
    for _ in 0..1024 {
        let mut block = [0; 4];
        reader.read_exact(&mut block)?;
        let size = u32::from_be_bytes([0, block[1], block[2], block[3]]);
        reader.seek(SeekFrom::Current(i64::from(size)))?;
        if block[0] & 0x80 != 0 {
            let mut frame = [0; 6];
            reader.read_exact(&mut frame)?;
            return Ok(frame[0] == 0xff && frame[1] & 0xfe == 0xf8);
        }
    }
    Ok(false)
}

pub(super) fn scan_audio(observation: &baka_core::local_library::Observation) -> bool {
    scan_audio_checked(observation, false).unwrap_or(false)
}
pub(super) fn scan_audio_materialized(
    observation: &baka_core::local_library::Observation,
) -> io::Result<bool> {
    baka_original_io::with_read(Path::new(&observation.locator), |_| {
        scan_audio_checked(observation, true)
    })
}
fn scan_audio_checked(
    observation: &baka_core::local_library::Observation,
    strict: bool,
) -> io::Result<bool> {
    let path = Path::new(&observation.locator);
    if strict {
        baka_local_library::directory::materialized_metadata(path)?;
    }
    let file = File::open(path)?;
    let matches_metadata = |metadata: std::fs::Metadata| {
        metadata.is_file()
            && metadata.len() == observation.size
            && metadata
                .modified()
                .ok()
                .and_then(|modified| modified.duration_since(std::time::UNIX_EPOCH).ok())
                .and_then(|modified| i64::try_from(modified.as_millis()).ok())
                == observation.modified_ms
    };
    let matches = || -> io::Result<bool> {
        let metadata = if strict {
            baka_local_library::directory::materialized_metadata(path)?
        } else {
            std::fs::symlink_metadata(path)?
        };
        Ok(matches_metadata(metadata) && matches_metadata(file.metadata()?))
    };
    let before = matches()?;
    let recognized = before && recognizes_audio_reader(file.try_clone()?)?;
    let after = matches()?;
    if strict && (!before || !after) {
        return Err(io::Error::other("Original audio changed during scan"));
    }
    Ok(recognized && after)
}

pub(super) fn song_name(name: &str) -> bool {
    let path = Path::new(name);
    !name.starts_with('.')
        && !super::lyrics::is_sidecar_name(name)
        && (path.extension().is_none() || baka_local_library::directory::audio_candidate(path))
}

pub(super) fn read(path: &Path) -> Value {
    baka_original_io::with_read(path, |actual| Ok(read_file(File::open(actual), actual)))
        .unwrap_or_else(|error| read_file(Err(error), path))
}

/// Names supply display fallback, never filesystem authorization.
pub(super) fn read_file(file: io::Result<File>, name: &Path) -> Value {
    let path = name;
    let fallback = path.file_stem().and_then(|s| s.to_str()).and_then(text);
    let unavailable = |status| {
        json!({"status":status,"title":fallback,"artists":[],
        "releaseDate":null,"recordingDate":null,"originalReleaseDate":null,
        "fileName":path.file_name().and_then(|n| n.to_str()),"album":null,"albumArtists":[],"discNumber":null,"trackNumber":null,"durationMs":null,"sampleRate":null,"channels":null,"bitDepth":null})
    };
    let Ok(mut file) = file else {
        return unavailable("unavailable");
    };
    if file.seek(SeekFrom::Start(0)).is_err() {
        return unavailable("unavailable");
    }
    let mut reader = Budget {
        inner: file,
        bytes: BYTE_BUDGET,
        ops: OP_BUDGET,
        exhausted: false,
        io_failure: None,
    };
    let parsed = Probe::new(&mut reader)
        .guess_file_type()
        .ok()
        .and_then(|probe| {
            probe
                .options(ParseOptions::new().read_cover_art(false))
                .read()
                .ok()
        });
    if reader.exhausted {
        return unavailable("limited");
    }
    let Some(file) = parsed else {
        return unavailable("unavailable");
    };
    let tag = file.primary_tag().or_else(|| file.first_tag());
    let title = tag
        .and_then(|tag| tag.title())
        .as_deref()
        .and_then(text)
        .or(fallback);
    let album = tag.and_then(|tag| tag.album()).as_deref().and_then(text);
    let artists: Vec<String> = tag
        .map(|tag| {
            tag.get_strings(ItemKey::TrackArtist)
                .take(32)
                .filter_map(text)
                .collect()
        })
        .unwrap_or_default();
    // AlbumArtist must never fall back to TrackArtist: compilations would split.
    let album_artists: Vec<String> = tag
        .map(|tag| {
            tag.get_strings(ItemKey::AlbumArtist)
                .take(32)
                .filter_map(text)
                .collect()
        })
        .unwrap_or_default();
    let disc_number = tag.and_then(|tag| tag.disk()).filter(|n| *n > 0);
    let track_number = tag.and_then(|tag| tag.track()).filter(|n| *n > 0);
    // Distinct tag semantics: never infer a release date from recording/original dates.
    let date = |key| tag.and_then(|tag| tag.get_string(key)).and_then(text);
    let release_date = date(ItemKey::ReleaseDate);
    let recording_date = date(ItemKey::RecordingDate);
    let original_release_date = date(ItemKey::OriginalReleaseDate);
    let properties = file.properties();
    let duration = u64::try_from(properties.duration().as_millis())
        .ok()
        .filter(|v| *v > 0);
    let format = match file.file_type() {
        FileType::Flac => "FLAC",
        FileType::Ape => "APE",
        FileType::Wav => "WAV",
        FileType::Aiff => "AIFF",
        FileType::Mp4 => "M4A",
        FileType::Mpeg => "MPEG",
        FileType::Aac => "AAC",
        FileType::Opus => "Opus",
        FileType::Vorbis => "Vorbis",
        FileType::WavPack => "WavPack",
        FileType::Speex => "Speex",
        FileType::Mpc => "Musepack",
        _ => "Unknown",
    };
    let (codec, lossless, quality_format) = codec_details(file.file_type(), &mut reader);

    let bitrate = properties.audio_bitrate(); // kbps, never inferred from file size.
    let quality = quality_tier(
        lossless,
        quality_format,
        properties.sample_rate(),
        properties.bit_depth(),
        bitrate,
    );
    json!({"status":"parsed","title":title,"artists":artists,"album":album,
        "fileName":path.file_name().and_then(|n| n.to_str()),"format":format,"codec":codec,"bitrateKbps":bitrate.filter(|b| *b > 0),"quality":quality,
        "albumArtists":album_artists,"discNumber":disc_number,"trackNumber":track_number,
        "releaseDate":release_date,"recordingDate":recording_date,"originalReleaseDate":original_release_date,
        "durationMs":duration,"sampleRate":properties.sample_rate(),
        "channels":properties.channels(),"bitDepth":properties.bit_depth()})
}

/// Read embedded art only after the caller has validated the source/root.
/// Artwork is best effort: malformed tags or cache failures never block playback.
pub(super) fn artwork(path: &Path, cache: &Path) -> Option<String> {
    baka_original_io::with_read(path, |actual| {
        Ok(artwork_file_cached(
            File::open(actual),
            cache,
            &actual.to_string_lossy(),
        ))
    })
    .ok()
    .flatten()
}

pub(super) fn artwork_file_cached(
    file: io::Result<File>,
    cache: &Path,
    identity: &str,
) -> Option<String> {
    use sha2::{Digest, Sha256};
    use std::io::Write;
    let file = file.ok()?;
    let stamp = |file: &File| {
        let metadata = file.metadata().ok()?;
        let modified = metadata
            .modified()
            .ok()?
            .duration_since(std::time::UNIX_EPOCH)
            .ok()?;
        Some((metadata.len(), modified.as_nanos()))
    };
    let before = stamp(&file);
    let reference = before.and_then(|value| {
        let encoded = serde_json::to_vec(&(1, identity, value)).ok()?;
        let key: String = Sha256::digest(encoded)
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect();
        Some(cache.join("references").join(key))
    });
    if let Some(reference) = &reference {
        let read = || {
            let metadata = std::fs::symlink_metadata(reference).ok()?;
            if !metadata.is_file() || metadata.len() > 69 {
                return None;
            }
            let mut name = String::new();
            File::open(reference)
                .ok()?
                .take(70)
                .read_to_string(&mut name)
                .ok()?;
            let (hash, extension) = name.split_once('.')?;
            if hash.len() != 64
                || !hash.bytes().all(|byte| byte.is_ascii_hexdigit())
                || !["jpg", "png", "webp"].contains(&extension)
            {
                return None;
            }
            let path = cache.join(name);
            if !std::fs::symlink_metadata(&path).ok()?.is_file() {
                return None;
            }
            reqwest::Url::from_file_path(path)
                .ok()
                .map(|uri| uri.to_string())
        };
        if let Some(uri) = read() {
            return (stamp(&file) == before).then_some(uri);
        }
    }
    let artwork = artwork_file(file.try_clone(), cache)?;
    if stamp(&file) != before {
        return None;
    }
    if let Some(reference) = reference {
        let persist = || -> Option<()> {
            let path = reqwest::Url::parse(&artwork).ok()?.to_file_path().ok()?;
            let name = path.file_name()?.to_str()?;
            let parent = reference.parent()?;
            std::fs::create_dir_all(parent).ok()?;
            let mut temporary = tempfile::NamedTempFile::new_in(parent).ok()?;
            temporary.write_all(name.as_bytes()).ok()?;
            temporary.as_file().sync_all().ok()?;
            temporary.persist(reference).ok()?;
            Some(())
        };
        persist();
    }
    Some(artwork)
}

pub(super) fn artwork_file(file: io::Result<File>, cache: &Path) -> Option<String> {
    use lofty::picture::PictureType;
    let mut file = file.ok()?;
    file.seek(SeekFrom::Start(0)).ok()?;
    let mut reader = Budget {
        inner: file,
        bytes: BYTE_BUDGET,
        ops: OP_BUDGET,
        exhausted: false,
        io_failure: None,
    };
    let file = Probe::new(&mut reader)
        .guess_file_type()
        .ok()?
        .options(
            ParseOptions::new()
                .read_properties(false)
                .read_cover_art(true),
        )
        .read()
        .ok()?;
    if reader.exhausted {
        return None;
    }
    let pictures: Vec<_> = file
        .tags()
        .iter()
        .flat_map(|tag| tag.pictures())
        .take(32)
        .collect();
    let picture = pictures
        .iter()
        .find(|p| p.pic_type() == PictureType::CoverFront)
        .or_else(|| pictures.first())?;
    cache_artwork(picture.data(), cache)
}

fn cache_artwork(bytes: &[u8], cache: &Path) -> Option<String> {
    use image::{ImageFormat, ImageReader, Limits};
    use sha2::{Digest, Sha256};
    use std::io::{Cursor, Write};
    if bytes.is_empty() || bytes.len() > 4 * 1024 * 1024 {
        return None;
    }
    let format = image::guess_format(bytes).ok()?;
    let extension = match format {
        ImageFormat::Jpeg => "jpg",
        ImageFormat::Png => "png",
        ImageFormat::WebP => "webp",
        _ => return None,
    };
    let mut reader = ImageReader::with_format(Cursor::new(bytes), format);
    let mut limits = Limits::default();
    limits.max_image_width = Some(MAX_ARTWORK_DIMENSION);
    limits.max_image_height = Some(MAX_ARTWORK_DIMENSION);
    limits.max_alloc = Some(MAX_ARTWORK_ALLOC);
    reader.limits(limits);
    reader.decode().ok()?;
    std::fs::create_dir_all(cache).ok()?;
    let hash: String = Sha256::digest(bytes)
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect();
    let name = format!("{hash}.{extension}");
    let target = cache.join(name);
    if !target.exists() {
        let mut temporary = tempfile::NamedTempFile::new_in(cache).ok()?;
        temporary.write_all(bytes).ok()?;
        temporary.as_file().sync_all().ok()?;
        if temporary.persist_noclobber(&target).is_err() && !target.is_file() {
            return None;
        }
    }
    reqwest::Url::from_file_path(target)
        .ok()
        .map(|u| u.to_string())
}

// Retain codec-specific evidence discarded by TaggedFile's generic properties.
// The second read shares the same byte/operation budget and never reads artwork.
fn codec_details(
    format: FileType,
    reader: &mut Budget<File>,
) -> (Option<&'static str>, bool, FileType) {
    use lofty::iff::{
        aiff::{AiffCompressionType, AiffFile},
        wav::{WavFile, WavFormat},
    };
    use lofty::mp4::{Mp4Codec, Mp4File};
    use lofty::wavpack::WavPackFile;
    let options = ParseOptions::new().read_cover_art(false);
    if matches!(format, FileType::Flac | FileType::Ape) {
        return (
            Some(if format == FileType::Flac {
                "FLAC"
            } else {
                "APE"
            }),
            true,
            format,
        );
    }
    if reader.seek(SeekFrom::Start(0)).is_err() {
        return (None, false, format);
    }
    match format {
        FileType::Wav => {
            WavFile::read_from(reader, options)
                .ok()
                .map(|f| match f.properties().format() {
                    WavFormat::PCM => (Some("PCM"), true, format),
                    WavFormat::IEEE_FLOAT => (Some("Float PCM"), true, format),
                    _ => (None, false, format),
                })
        }
        FileType::Mp4 => Mp4File::read_from(reader, options)
            .ok()
            .and_then(|f| f.properties().codec())
            .map(|codec| match codec {
                Mp4Codec::ALAC => (Some("ALAC"), true, format),
                Mp4Codec::FLAC => (Some("FLAC"), true, format),
                Mp4Codec::AAC => (Some("AAC"), false, FileType::Aac),
                Mp4Codec::MP3 => (Some("MP3"), false, FileType::Mpeg),
                _ => (None, false, format),
            }),
        FileType::WavPack => WavPackFile::read_from(reader, options)
            .ok()
            .map(|f| (Some("WavPack"), f.properties().is_lossless(), format)),
        FileType::Aiff => AiffFile::read_from(reader, options).ok().map(|f| {
            let lossless = matches!(
                f.properties().compression_type(),
                None | Some(
                    AiffCompressionType::None
                        | AiffCompressionType::sowt
                        | AiffCompressionType::fl32
                        | AiffCompressionType::fl64
                        | AiffCompressionType::FL32
                )
            );
            (if lossless { Some("PCM") } else { None }, lossless, format)
        }),
        _ => None,
    }
    .unwrap_or((None, false, format))
}

/// File quality only, independent of decoder/output/device settings.
fn quality_tier(
    lossless: bool,
    format: FileType,
    rate: Option<u32>,
    bits: Option<u8>,
    bitrate: Option<u32>,
) -> Option<&'static str> {
    if lossless {
        return Some(
            if rate.is_some_and(|r| r > 48_000) && bits.is_some_and(|b| b > 16) {
                "HR"
            } else {
                "SQ"
            },
        );
    }
    if matches!(
        format,
        FileType::Mpeg | FileType::Aac | FileType::Opus | FileType::Vorbis | FileType::Mpc
    ) {
        return baka_local_library::lossy_quality_tier(bitrate);
    }
    None
}

#[cfg(test)]
mod tests {
    #[test]
    fn ios_admission_preserves_io_errors_and_changed_files_instead_of_skipping_them() {
        use super::*;
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("song.flac");
        std::fs::write(&path, include_bytes!("../../tests/tag_fixtures/tone.flac")).unwrap();
        let metadata = std::fs::metadata(&path).unwrap();
        let observation = baka_core::local_library::Observation {
            locator: path.to_str().unwrap().to_owned(),
            size: metadata.len(),
            modified_ms: metadata
                .modified()
                .ok()
                .and_then(|value| value.duration_since(std::time::UNIX_EPOCH).ok())
                .map(|value| value.as_millis() as i64),
        };
        assert!(scan_audio_materialized(&observation).unwrap());
        let mut changed = observation.clone();
        changed.size += 1;
        assert!(scan_audio_materialized(&changed).is_err());
        assert!(!scan_audio(&changed));
        let placeholder = dir.path().join(".song.flac.icloud");
        std::fs::rename(&path, &placeholder).unwrap();
        assert_eq!(
            scan_audio_materialized(&observation).unwrap_err().kind(),
            io::ErrorKind::NotFound
        );
        let placeholder_observation = baka_core::local_library::Observation {
            locator: placeholder.to_str().unwrap().to_owned(),
            ..observation
        };
        assert_eq!(
            scan_audio_materialized(&placeholder_observation)
                .unwrap_err()
                .kind(),
            io::ErrorKind::WouldBlock
        );
        assert!(!recognizes_audio_reader(std::io::Cursor::new(b"not audio")).unwrap());
    }

    #[test]
    fn admission_reader_reports_provider_read_and_seek_failures() {
        use super::*;
        struct FailedProvider {
            fail_read: bool,
        }
        impl Read for FailedProvider {
            fn read(&mut self, _: &mut [u8]) -> io::Result<usize> {
                Err(io::Error::new(
                    io::ErrorKind::PermissionDenied,
                    "private-provider-path",
                ))
            }
        }
        impl Seek for FailedProvider {
            fn seek(&mut self, _: SeekFrom) -> io::Result<u64> {
                if self.fail_read {
                    Ok(0)
                } else {
                    Err(io::Error::new(
                        io::ErrorKind::PermissionDenied,
                        "provider unavailable",
                    ))
                }
            }
        }
        for fail_read in [true, false] {
            let error = recognizes_audio_reader(FailedProvider { fail_read }).unwrap_err();
            assert_eq!(error.kind(), io::ErrorKind::PermissionDenied);
        }
    }
    #[test]
    fn quality_requires_actual_codec_and_properties() {
        use super::*;
        assert_eq!(
            quality_tier(true, FileType::Flac, Some(96_000), Some(24), None),
            Some("HR")
        );
        assert_eq!(
            quality_tier(true, FileType::Flac, Some(44_100), Some(16), None),
            Some("SQ")
        );
        assert_eq!(
            quality_tier(true, FileType::Flac, Some(96_000), Some(16), None),
            Some("SQ")
        );
        assert_eq!(
            quality_tier(false, FileType::Mpeg, Some(96_000), None, Some(320)),
            Some("HQ")
        );
        assert_eq!(
            quality_tier(false, FileType::Mpeg, Some(44_100), None, Some(128)),
            Some("LQ")
        );
        assert_eq!(
            quality_tier(false, FileType::Mp4, Some(96_000), Some(24), Some(1500)),
            None
        );
        assert_eq!(
            quality_tier(false, FileType::WavPack, Some(96_000), Some(24), Some(1500)),
            None
        );
        assert_eq!(quality_tier(false, FileType::Wav, None, None, None), None);
    }

    #[test]
    fn lossy_quality_thresholds_require_an_admitted_codec() {
        for format in [
            FileType::Mpeg,
            FileType::Aac,
            FileType::Opus,
            FileType::Vorbis,
            FileType::Mpc,
        ] {
            for (bitrate, expected) in [
                (None, None),
                (Some(0), None),
                (Some(1), Some("LQ")),
                (Some(128), Some("LQ")),
                (Some(191), Some("LQ")),
                (Some(192), Some("MQ")),
                (Some(256), Some("MQ")),
                (Some(319), Some("MQ")),
                (Some(320), Some("HQ")),
                (Some(u32::MAX), Some("HQ")),
            ] {
                assert_eq!(
                    quality_tier(false, format, Some(96_000), Some(24), bitrate),
                    expected,
                    "{format:?} {bitrate:?}",
                );
            }
        }
        // Containers and hybrid codecs without confirmed lossy codec evidence
        // must not gain a badge just because the bitrate is high.
        for format in [
            FileType::Mp4,
            FileType::WavPack,
            FileType::Wav,
            FileType::Aiff,
        ] {
            assert_eq!(
                quality_tier(false, format, Some(96_000), Some(24), Some(320)),
                None
            );
        }
        for (rate, bits, expected) in [
            (Some(48_000), Some(24), "SQ"),
            (Some(48_001), Some(16), "SQ"),
            (Some(48_001), Some(17), "HR"),
            (None, Some(24), "SQ"),
            (Some(96_000), None, "SQ"),
        ] {
            assert_eq!(
                quality_tier(true, FileType::Flac, rate, bits, Some(128)),
                Some(expected)
            );
        }
    }

    use super::super::lyrics::{BYTE_LIMIT as LYRIC_BUDGET, read as lyrics};
    use super::*;
    use std::io::Cursor;

    #[test]
    fn album_context_reads_real_id3_and_vorbis_without_artist_fallback() {
        use lofty::{
            config::WriteOptions,
            prelude::TagExt,
            tag::{Tag, TagType},
        };
        for (name, bytes, kind) in [
            (
                "album.mp3",
                include_bytes!("../../tests/tag_fixtures/tone.mp3").as_slice(),
                TagType::Id3v2,
            ),
            (
                "album.flac",
                include_bytes!("../../tests/tag_fixtures/tone.flac").as_slice(),
                TagType::VorbisComments,
            ),
        ] {
            let temp = tempfile::tempdir().unwrap();
            let path = temp.path().join(name);
            std::fs::write(&path, bytes).unwrap();
            let mut tag = Tag::new(kind);
            tag.set_artist("Guest singer".into());
            tag.set_album("Compilation".into());
            tag.insert_text(ItemKey::RecordingDate, "1999-03-04".into());
            tag.insert_text(ItemKey::OriginalReleaseDate, "2000-01-02".into());
            tag.save_to_path(&path, WriteOptions::default()).unwrap();
            let missing = read(&path);
            assert_eq!(missing["albumArtists"], json!([]));
            assert!(missing["releaseDate"].is_null());
            assert_eq!(missing["recordingDate"], "1999-03-04");
            assert_eq!(missing["originalReleaseDate"], "2000-01-02");
            assert!(missing["discNumber"].is_null());
            assert!(missing["trackNumber"].is_null());
            tag.insert_text(ItemKey::AlbumArtist, " Various Artists ".into());
            tag.insert_text(ItemKey::ReleaseDate, "2026-09-28".into());
            tag.set_disk(2);
            tag.set_track(7);
            tag.save_to_path(&path, WriteOptions::default()).unwrap();
            let original = std::fs::read(&path).unwrap();
            let parsed = read(&path);
            assert_eq!(parsed["albumArtists"], json!(["Various Artists"]));
            assert_eq!(parsed["artists"], json!(["Guest singer"]));
            assert_eq!(parsed["releaseDate"], "2026-09-28");
            assert_eq!(parsed["recordingDate"], "1999-03-04");
            assert_eq!(parsed["originalReleaseDate"], "2000-01-02");
            assert_eq!(parsed["discNumber"], 2);
            assert_eq!(parsed["trackNumber"], 7);
            assert_eq!(std::fs::read(&path).unwrap(), original);
        }
    }

    #[test]
    fn lyrics_prefer_sidecar_then_embedded_without_writing_media() {
        use lofty::{
            config::WriteOptions,
            prelude::TagExt,
            tag::{Tag, TagType},
        };
        for (name, bytes, kind) in [
            (
                "song.mp3",
                include_bytes!("../../tests/tag_fixtures/tone.mp3").as_slice(),
                TagType::Id3v2,
            ),
            (
                "song.flac",
                include_bytes!("../../tests/tag_fixtures/tone.flac").as_slice(),
                TagType::VorbisComments,
            ),
        ] {
            let temp = tempfile::tempdir().unwrap();
            let root = temp.path().canonicalize().unwrap();
            let path = root.join(name);
            std::fs::write(&path, bytes).unwrap();
            assert_eq!(lyrics(&path, &root)["parsedLines"], json!([]));
            let mut tag = Tag::new(kind);
            tag.insert_text(
                if kind == TagType::Id3v2 {
                    ItemKey::UnsyncLyrics
                } else {
                    ItemKey::Lyrics
                },
                "[00:01.00]Embedded".into(),
            );
            tag.save_to_path(&path, WriteOptions::default()).unwrap();
            let original = std::fs::read(&path).unwrap();
            assert_eq!(lyrics(&path, &root)["source"], "embedded");
            let sidecar = path.with_extension("lrc");
            std::fs::write(&sidecar, "\u{feff}[00:02.00]侧车\n[00:04.00]第二行").unwrap();
            let result = lyrics(&path, &root);
            assert_eq!(result["source"], "sidecar");
            assert_eq!(result["parsedLines"][0]["time"], 2.0);
            assert_eq!(result["parsedLines"][0]["lrc"], "侧车");
            for invalid in [vec![255], vec![b'a'; LYRIC_BUDGET + 1], b"  \n".to_vec()] {
                std::fs::write(&sidecar, invalid).unwrap();
                assert_eq!(lyrics(&path, &root)["source"], "embedded");
            }
            std::fs::remove_file(&sidecar).unwrap();
            std::fs::create_dir(&sidecar).unwrap();
            assert_eq!(lyrics(&path, &root)["source"], "embedded");
            assert_eq!(std::fs::read(&path).unwrap(), original);
            // An unrelated root must never authorize the sidecar.
            std::fs::remove_dir(&sidecar).unwrap();
            std::fs::write(&sidecar, "[00:02.00]Outside").unwrap();
            assert_eq!(lyrics(&path, &root.join("other"))["source"], "embedded");
        }
    }

    #[test]
    fn embedded_front_cover_is_cached_without_mutating_audio() {
        use lofty::{
            config::WriteOptions,
            picture::{Picture, PictureType},
            prelude::TagExt,
            tag::{Tag, TagType},
        };
        for (name, input, kind) in [
            (
                "tone.mp3",
                include_bytes!("../../tests/tag_fixtures/tone.mp3").as_slice(),
                TagType::Id3v2,
            ),
            (
                "tone.flac",
                include_bytes!("../../tests/tag_fixtures/tone.flac").as_slice(),
                TagType::VorbisComments,
            ),
        ] {
            let temp = tempfile::tempdir().unwrap();
            let path = temp.path().join(name);
            std::fs::write(&path, input).unwrap();
            assert!(artwork(&path, &temp.path().join("cache")).is_none());
            let png = include_bytes!("../../tests/tag_fixtures/cover.png");
            let mut picture = Picture::from_reader(&mut Cursor::new(png)).unwrap();
            picture.set_pic_type(PictureType::CoverFront);
            let mut tag = Tag::new(kind);
            tag.push_picture(picture);
            tag.save_to_path(&path, WriteOptions::default()).unwrap();
            let original = std::fs::read(&path).unwrap();
            let cache = temp.path().join("cache");
            let uri = artwork(&path, &cache).unwrap();
            let cached = reqwest::Url::parse(&uri).unwrap().to_file_path().unwrap();
            assert_eq!(std::fs::read(&cached).unwrap(), png);
            assert_eq!(artwork(&path, &cache).unwrap(), uri);
            assert_eq!(std::fs::read_dir(&cache).unwrap().count(), 2);
            let references = cache.join("references");
            assert_eq!(std::fs::read_dir(&references).unwrap().count(), 1);
            let reference = std::fs::read_dir(&references)
                .unwrap()
                .next()
                .unwrap()
                .unwrap()
                .path();
            std::fs::write(&reference, "../../outside.png").unwrap();
            assert_eq!(artwork(&path, &cache).unwrap(), uri);
            std::fs::remove_file(&cached).unwrap();
            assert_eq!(artwork(&path, &cache).unwrap(), uri);
            assert!(cached.is_file());
            assert_eq!(std::fs::read(&path).unwrap(), original);
            Tag::new(kind)
                .save_to_path(&path, WriteOptions::default())
                .unwrap();
            assert!(artwork(&path, &cache).is_none());
            assert!(cached.is_file());
        }
    }
    #[test]
    fn local_cover_files_are_retained_above_the_old_disk_limit() {
        let temp = tempfile::tempdir().unwrap();
        let existing = temp.path().join("old.jpg");
        File::create(&existing)
            .unwrap()
            .set_len(64 * 1024 * 1024)
            .unwrap();
        assert!(
            cache_artwork(
                include_bytes!("../../tests/tag_fixtures/cover.png"),
                temp.path()
            )
            .is_some()
        );
        assert!(existing.is_file());
    }
    #[test]
    fn large_valid_cover_dimensions_are_accepted() {
        use image::{ExtendedColorType, codecs::jpeg::JpegEncoder};

        let width = 4481;
        let height = 3496;
        let pixels = vec![128_u8; width as usize * height as usize * 3];
        let mut encoded = Vec::new();
        JpegEncoder::new_with_quality(&mut encoded, 85)
            .encode(&pixels, width, height, ExtendedColorType::Rgb8)
            .unwrap();

        let temp = tempfile::tempdir().unwrap();
        assert!(cache_artwork(&encoded, temp.path()).is_some());
    }

    #[test]
    fn artwork_rejects_invalid_and_oversized_images() {
        let temp = tempfile::tempdir().unwrap();
        assert!(cache_artwork(b"not an image", temp.path()).is_none());
        assert!(cache_artwork(&vec![0; 4 * 1024 * 1024 + 1], temp.path()).is_none());
        assert_eq!(std::fs::read_dir(temp.path()).unwrap().count(), 0);
    }

    fn chunk(id: &[u8; 4], data: &[u8]) -> Vec<u8> {
        let mut bytes = id.to_vec();
        bytes.extend((data.len() as u32).to_le_bytes());
        bytes.extend(data);
        if !data.len().is_multiple_of(2) {
            bytes.push(0);
        }
        bytes
    }
    #[test]
    fn audio_admission_rejects_empty_disguised_and_header_only_files() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("candidate.mp3");
        let flac = include_bytes!("../../tests/tag_fixtures/tone.flac");
        let mut stream_info = flac[..42].to_vec();
        stream_info[4] |= 0x80;
        let mut fake_frame = stream_info.clone();
        fake_frame.extend_from_slice(b"not a FLAC frame");
        for bytes in [
            b"".as_slice(),
            b"not audio",
            b"ID3",
            b"RIFF\x00\x00\x00\x00WAVE",
            b"fLaC",
            stream_info.as_slice(),
            fake_frame.as_slice(),
        ] {
            std::fs::write(&path, bytes).unwrap();
            assert!(!recognizes_audio(File::open(&path)), "accepted {bytes:?}");
        }
        for bytes in [
            flac.as_slice(),
            include_bytes!("../../tests/tag_fixtures/tone.mp3").as_slice(),
        ] {
            std::fs::write(&path, bytes).unwrap();
            assert!(recognizes_audio(File::open(&path)));
            let metadata = std::fs::metadata(&path).unwrap();
            let observation = baka_core::local_library::Observation {
                locator: path.to_str().unwrap().to_owned(),
                size: metadata.len(),
                modified_ms: metadata
                    .modified()
                    .ok()
                    .and_then(|value| value.duration_since(std::time::UNIX_EPOCH).ok())
                    .map(|value| value.as_millis() as i64),
            };
            assert!(scan_audio(&observation));
            std::fs::remove_file(&path).unwrap();
            assert!(!scan_audio(&observation));
        }
        for name in ["cover.jpg", "video.mp4", "lyrics.lrc", ".hidden.mp3"] {
            assert!(!song_name(name));
        }
        for name in ["music.MP3", "短曲.FLAC", "untitled"] {
            assert!(song_name(name));
        }
    }
    #[test]
    fn valid_pcm_wave_reads_tags_properties_and_filename_fallback_without_writing() {
        let temp = tempfile::tempdir().unwrap();
        // One second of mono, 8 kHz, signed 16-bit PCM.
        let mut fmt = Vec::new();
        for n in [1u16, 1] {
            fmt.extend(n.to_le_bytes());
        }
        for n in [8000u32, 16000] {
            fmt.extend(n.to_le_bytes());
        }
        for n in [2u16, 16] {
            fmt.extend(n.to_le_bytes());
        }
        let mut body = b"WAVE".to_vec();
        body.extend(chunk(b"fmt ", &fmt));
        body.extend(chunk(b"data", &vec![0; 16000]));
        let wrap = |body: &[u8]| chunk(b"RIFF", body);
        let path = temp.path().join("无标签.wav");
        std::fs::write(&path, wrap(&body)).unwrap();
        assert!(recognizes_audio(File::open(&path)));
        std::fs::write(&path, &wrap(&body)[..44]).unwrap();
        assert!(!recognizes_audio(File::open(&path)));
        std::fs::write(&path, wrap(&body)).unwrap();
        let plain = read(&path);
        assert_eq!(plain["status"], "parsed");
        assert_eq!(plain["title"], "无标签");
        assert_eq!(plain["durationMs"], 1000);
        assert_eq!(plain["sampleRate"], 8000);
        assert_eq!(plain["channels"], 1);
        assert_eq!(plain["bitDepth"], 16);
        assert_eq!(plain["fileName"], "无标签.wav");
        assert_eq!(plain["format"], "WAV");
        assert_eq!(plain["codec"], "PCM");
        assert_eq!(plain["quality"], "SQ");
        let mut info = b"INFO".to_vec();
        for (key, value) in [
            (b"INAM", b"Tagged title\0".as_slice()),
            (b"IART", b"Artist / Duo\0".as_slice()),
            (b"IPRD", b"Album\0".as_slice()),
        ] {
            info.extend(chunk(key, value));
        }
        body.extend(chunk(b"LIST", &info));
        let original = wrap(&body);
        std::fs::write(&path, &original).unwrap();
        let tagged = read(&path);
        assert_eq!(tagged["title"], "Tagged title");
        assert_eq!(tagged["artists"], json!(["Artist / Duo"]));
        assert_eq!(tagged["album"], "Album");
        assert_eq!(std::fs::read(path).unwrap(), original);
    }
    #[test]
    fn malformed_missing_and_limits_do_not_invent_audio_properties() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("broken.flac");
        std::fs::write(&path, b"not audio").unwrap();
        assert_eq!(read(&path)["status"], "unavailable");
        assert!(read(&path)["durationMs"].is_null());
        assert_eq!(
            read(&temp.path().join("missing.wav"))["status"],
            "unavailable"
        );
        let mut budget = Budget {
            inner: Cursor::new([0; 32]),
            bytes: 4,
            ops: 4,
            exhausted: false,
            io_failure: None,
        };
        assert_eq!(budget.read(&mut [0; 8]).unwrap(), 4);
        assert!(budget.read(&mut [0]).is_err());
        assert!(budget.exhausted);
        let mut budget = Budget {
            inner: Cursor::new([0; 32]),
            bytes: 4,
            ops: 1,
            exhausted: false,
            io_failure: None,
        };
        budget.seek(SeekFrom::Start(0)).unwrap();
        assert!(budget.seek(SeekFrom::Start(0)).is_err());
        assert!(budget.exhausted);
        assert_eq!(text(&"字".repeat(5000)).unwrap().chars().count(), 4096);
        assert!(text("  \n").is_none());
    }
}
