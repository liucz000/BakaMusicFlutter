//! Local lyric selection, decoding and rich parsing; never fetches online data.
use baka_plugin_host::lyric_native::{self, Line};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    ffi::OsString,
    fs::File,
    io::{Read, Seek, SeekFrom},
    path::{Path, PathBuf},
};

pub(super) const BYTE_LIMIT: usize = lyric_native::DOCUMENT_BYTE_LIMIT;
const FORMATS: &[&str] = &["ttml", "yrc", "qrc", "krc", "lys", "lqe", "lrc"];
const TRANSLATIONS: &[&str] = &["translation.lrc", "trans.lrc", "tlrc"];
const ROMANIZATIONS: &[&str] = &[
    "romanization.yrc",
    "romanization.lrc",
    "romaji.lrc",
    "roma.lrc",
    "romalrc",
];
const DIRECTORY_ENTRY_LIMIT: usize = 16_384;

/// Only the final format extension is case-insensitive. The track stem and
/// explicit companion marker remain exact, including whitespace and Unicode.
struct Sidecars {
    paths: HashMap<&'static str, PathBuf>,
}

impl Sidecars {
    fn discover(media: &Path, root: &Path) -> Self {
        let Some(parent) = media.parent() else {
            return Self {
                paths: HashMap::new(),
            };
        };
        if super::check_media_path(parent, true).is_err()
            || !parent
                .canonicalize()
                .is_ok_and(|path| path.starts_with(root))
        {
            return Self {
                paths: HashMap::new(),
            };
        }
        let paths = std::fs::read_dir(parent).ok().and_then(|entries| {
            Self::select(
                media,
                entries.map(|entry| entry.map(|entry| entry.file_name())),
            )
        });
        Self {
            paths: paths.unwrap_or_else(|| {
                // An incomplete enumeration cannot establish uniqueness. Preserve
                // exact-name lookup, but do not use partial case-insensitive results.
                all_suffixes()
                    .filter_map(|suffix| {
                        let requested = media.with_extension(suffix);
                        let actual = requested.canonicalize().ok()?;
                        (actual.file_name() == requested.file_name()).then_some((suffix, requested))
                    })
                    .collect()
            }),
        }
    }

    fn select(
        media: &Path,
        names: impl IntoIterator<Item = std::io::Result<OsString>>,
    ) -> Option<HashMap<&'static str, PathBuf>> {
        let expected: Vec<_> = all_suffixes()
            .map(|suffix| (suffix, media.with_extension(suffix)))
            .collect();
        let mut matches: HashMap<&str, (bool, Option<PathBuf>)> = HashMap::new();
        for (index, name) in names.into_iter().enumerate() {
            if index == DIRECTORY_ENTRY_LIMIT {
                return None;
            }
            let name = name.ok()?;
            let candidate = Path::new(&name);
            for (suffix, target) in &expected {
                if candidate.file_stem() != target.file_stem()
                    || !candidate
                        .extension()
                        .and_then(|ext| ext.to_str())
                        .is_some_and(|ext| {
                            target
                                .extension()
                                .and_then(|ext| ext.to_str())
                                .is_some_and(|wanted| ext.eq_ignore_ascii_case(wanted))
                        })
                {
                    continue;
                }
                let exact = candidate.file_name() == target.file_name();
                let path = target.with_file_name(&name);
                match matches.entry(suffix) {
                    std::collections::hash_map::Entry::Vacant(entry) => {
                        entry.insert((exact, Some(path)));
                    }
                    std::collections::hash_map::Entry::Occupied(mut entry) => {
                        if exact {
                            entry.insert((true, Some(path)));
                        } else if !entry.get().0 {
                            entry.insert((false, None));
                        }
                    }
                }
            }
        }
        Some(
            matches
                .into_iter()
                .filter_map(|(suffix, (_, path))| path.map(|path| (suffix, path)))
                .collect(),
        )
    }
}

fn all_suffixes() -> impl Iterator<Item = &'static str> {
    FORMATS
        .iter()
        .chain(TRANSLATIONS)
        .chain(ROMANIZATIONS)
        .copied()
}

/// Explicit lyric artifacts are never music candidates, even if a text BOM
/// happens to resemble a permissive audio container signature.
pub(super) fn is_sidecar_name(name: &str) -> bool {
    Path::new(name)
        .extension()
        .and_then(|e| e.to_str())
        .is_some_and(|extension| {
            all_suffixes().any(|suffix| {
                extension.eq_ignore_ascii_case(suffix.rsplit('.').next().unwrap_or(suffix))
            })
        })
}

struct Candidate {
    raw: String,
    lines: Vec<Line>,
}

impl Candidate {
    fn parse(raw: &str, artist: Option<&str>) -> Option<Self> {
        if raw.len() > BYTE_LIMIT {
            return None;
        }
        let raw = lyric_native::decode_text(raw.trim_start_matches('\u{feff}')).ok()?;
        if raw.len() > BYTE_LIMIT || raw.trim().is_empty() || raw.contains('\0') {
            return None;
        }
        let lines = lyric_native::parse(&raw, None, None, artist).ok()?;
        if lines.is_empty() {
            return None;
        }
        Some(Self { raw, lines })
    }

    fn rank(&self) -> (bool, usize, usize) {
        let words = self.lines.iter().filter(|l| l.has_word_timeline).count();
        let secondary = self
            .lines
            .iter()
            .map(|l| usize::from(l.translation.is_some()) + usize::from(l.romanization.is_some()))
            .sum();
        (words > 0, secondary, words)
    }
}

fn sidecar(path: &Path, root: &Path) -> Option<String> {
    baka_original_io::with_read(path, |actual| Ok(sidecar_uncoordinated(actual, root)))
        .ok()
        .flatten()
}
fn sidecar_uncoordinated(path: &Path, root: &Path) -> Option<String> {
    super::check_media_path(path, false).ok()?;
    let canonical = path.canonicalize().ok()?;
    if !canonical.starts_with(root) {
        return None;
    }
    let file = File::open(canonical).ok()?;
    if file.metadata().ok()?.len() > BYTE_LIMIT as u64 {
        return None;
    }
    let mut bytes = Vec::new();
    file.take((BYTE_LIMIT + 1) as u64)
        .read_to_end(&mut bytes)
        .ok()?;
    if bytes.len() > BYTE_LIMIT {
        return None;
    }
    decode_sidecar(&bytes)
}

/// Decode only explicit Unicode encodings; never guess a legacy code page or
/// replace malformed code units with plausible-looking lyric text.
fn decode_sidecar(bytes: &[u8]) -> Option<String> {
    if bytes.len() > BYTE_LIMIT
        || bytes.starts_with(&[0xff, 0xfe, 0, 0])
        || bytes.starts_with(&[0, 0, 0xfe, 0xff])
    {
        return None;
    }
    let text = if bytes.starts_with(&[0xff, 0xfe]) || bytes.starts_with(&[0xfe, 0xff]) {
        let little_endian = bytes[0] == 0xff;
        let payload = &bytes[2..];
        if !payload.len().is_multiple_of(2) {
            return None;
        }
        let units = payload.as_chunks::<2>().0.iter().map(|pair| {
            if little_endian {
                u16::from_le_bytes([pair[0], pair[1]])
            } else {
                u16::from_be_bytes([pair[0], pair[1]])
            }
        });
        let mut text = String::new();
        for character in char::decode_utf16(units) {
            let character = character.ok()?;
            if text.len() + character.len_utf8() > BYTE_LIMIT {
                return None;
            }
            text.push(character);
        }
        text
    } else {
        std::str::from_utf8(bytes.strip_prefix(&[0xef, 0xbb, 0xbf]).unwrap_or(bytes))
            .ok()?
            .to_owned()
    };
    if text.contains('\0') || text.trim().is_empty() {
        return None;
    }
    Some(text)
}

fn candidates(
    sidecars: &Sidecars,
    root: &Path,
    suffixes: &[&str],
    artist: Option<&str>,
) -> Vec<Candidate> {
    suffixes
        .iter()
        .filter_map(|suffix| {
            sidecar(sidecars.paths.get(suffix)?, root)
                .and_then(|raw| Candidate::parse(&raw, artist))
        })
        .collect()
}

fn best(candidates: &[Candidate]) -> Option<usize> {
    // Stable ties: prefer the explicit format order, not directory enumeration.
    let mut selected = None;
    for (index, candidate) in candidates.iter().enumerate() {
        if selected.is_none_or(|i: usize| candidate.rank() > candidates[i].rank()) {
            selected = Some(index);
        }
    }
    selected
}

/// A companion generated from this very document is a compatibility export.
/// Prefer the structured original in that case; a separately edited sidecar
/// remains authoritative, including when its words/timestamps were changed.
fn primary_candidates(
    sidecars: Vec<Candidate>,
    embedded: &[String],
    artist: Option<&str>,
) -> (Vec<Candidate>, &'static str) {
    let embedded: Vec<_> = embedded
        .iter()
        .filter_map(|raw| Candidate::parse(raw, artist))
        .collect();
    if sidecars.is_empty() {
        return (embedded, "embedded");
    }
    if let Some(index) = best(&sidecars) {
        let sidecar = &sidecars[index];
        if embedded.iter().any(|candidate| {
            candidate.lines.iter().any(|line| line.structured)
                && compatibility_body(&lyric_native::export::format(
                    &candidate.lines,
                    &candidate.raw,
                    &Default::default(),
                )) == compatibility_body(&sidecar.raw)
        }) {
            // Keep only matching rich originals; unrelated alternate tags must
            // not win by rank or donate fields to the selected document.
            let matching = embedded
                .into_iter()
                .filter(|candidate| {
                    candidate.lines.iter().any(|line| line.structured)
                        && compatibility_body(&lyric_native::export::format(
                            &candidate.lines,
                            &candidate.raw,
                            &Default::default(),
                        )) == compatibility_body(&sidecar.raw)
                })
                .collect();
            return (matching, "embedded");
        }
    }
    (sidecars, "sidecar")
}

fn compatibility_body(raw: &str) -> String {
    raw.lines()
        .filter(|line| {
            let line = line.trim();
            !line.is_empty()
                && !["ti", "ar", "al", "by"]
                    .iter()
                    .any(|key| line.starts_with(&format!("[{key}:")) && line.ends_with(']'))
        })
        .collect::<Vec<_>>()
        .join("\n")
}

/// Read only after the owner verifies the media, source generation and root.
pub(super) fn read(path: &Path, root: &Path) -> Value {
    let (embedded, artist) = super::metadata::embedded_lyrics(path);
    let artist = artist.as_deref();
    let sidecars = Sidecars::discover(path, root);
    let (options, source) = primary_candidates(
        candidates(&sidecars, root, FORMATS, artist),
        &embedded,
        artist,
    );
    let translations = candidates(&sidecars, root, TRANSLATIONS, artist);
    let romanizations = candidates(&sidecars, root, ROMANIZATIONS, artist);
    select(options, source, translations, romanizations, artist)
}

fn select(
    mut options: Vec<Candidate>,
    source: &str,
    translations: Vec<Candidate>,
    romanizations: Vec<Candidate>,
    artist: Option<&str>,
) -> Value {
    let Some(index) = best(&options) else {
        return json!({"rawLrc":"","parsedLines":[],"lyriconLines":[],"source":"none"});
    };
    let mut chosen = options.remove(index);
    // An alternate exact-name version may hold extra fields. Transfer only when
    // both the text and millisecond timestamp agree; never merge by title alone.
    let mut supplemental = std::collections::HashMap::new();
    for candidate in &options {
        for line in &candidate.lines {
            supplemental.entry(line_key(line)).or_insert(line);
        }
    }
    for line in &mut chosen.lines {
        if let Some(other) = supplemental.get(&line_key(line)) {
            if line.translation.is_none() {
                line.translation = other.translation.clone();
            }
            if line.romanization.is_none() {
                line.romanization = other.romanization.clone();
                line.romanization_words = other.romanization_words.clone();
                line.has_romanization_word_timeline = other.has_romanization_word_timeline;
            }
        }
    }
    // Explicit companion names only. Nearby/loosely similar filenames require
    // user confirmation and are deliberately not searched or guessed here.
    let translation = best(&translations).map(|i| translations[i].raw.as_str());
    let romanization = best(&romanizations).map(|i| romanizations[i].raw.as_str());
    if translation.is_some() || romanization.is_some() {
        let _ =
            lyric_native::attach_secondary(&mut chosen.lines, translation, romanization, artist);
    }
    let download = lyric_native::export::format(&chosen.lines, &chosen.raw, &Default::default());
    let system = lyric_native::export::system_lrc(&chosen.lines);
    let lyricon = lyric_native::lyricon::serialize(&chosen.lines);
    json!({"rawLrc":chosen.raw,"translation":translation,"romanization":romanization,
        "parsedLines":chosen.lines,"lyriconLines":lyricon,"downloadLrc":download,"systemLrc":system,"source":source})
}

/// A document grant covers this media only; never infer neighboring sidecars.
pub(super) fn read_document(file: std::io::Result<File>) -> Value {
    let (raw, artist) = super::metadata::embedded_lyrics_file(file);
    let artist = artist.as_deref();
    let options: Vec<_> = raw
        .iter()
        .filter_map(|raw| Candidate::parse(raw, artist))
        .collect();
    select(options, "embedded", vec![], vec![], artist)
}

/// Same filename policy as path sidecars, using provider names only.
pub(super) fn document_names(media: &str, names: &[String]) -> Vec<(String, String)> {
    Sidecars::select(
        Path::new(media),
        names.iter().map(|n| Ok(OsString::from(n))),
    )
    .unwrap_or_default()
    .into_iter()
    .filter_map(|(suffix, path)| Some((suffix.to_owned(), path.file_name()?.to_str()?.to_owned())))
    .collect()
}

pub(super) fn read_tree_document(
    media: std::io::Result<File>,
    sidecars: Vec<(String, File)>,
) -> Value {
    let (embedded, artist) = super::metadata::embedded_lyrics_file(media);
    let artist = artist.as_deref();
    let mut texts = HashMap::new();
    for (suffix, mut file) in sidecars {
        let text = (|| {
            let before = file.metadata().ok()?;
            if !before.is_file() || before.len() > BYTE_LIMIT as u64 {
                return None;
            }
            file.seek(SeekFrom::Start(0)).ok()?;
            let mut bytes = Vec::new();
            (&mut file)
                .take((BYTE_LIMIT + 1) as u64)
                .read_to_end(&mut bytes)
                .ok()?;
            let after = file.metadata().ok()?;
            if before.len() != after.len() || before.modified().ok() != after.modified().ok() {
                return None;
            }
            decode_sidecar(&bytes)
        })();
        if let Some(text) = text {
            texts.insert(suffix, text);
        }
    }
    let parse = |suffixes: &[&str]| -> Vec<Candidate> {
        suffixes
            .iter()
            .filter_map(|s| texts.get(*s).and_then(|raw| Candidate::parse(raw, artist)))
            .collect()
    };
    let (options, source) = primary_candidates(parse(FORMATS), &embedded, artist);
    select(
        options,
        source,
        parse(TRANSLATIONS),
        parse(ROMANIZATIONS),
        artist,
    )
}

fn line_key(line: &Line) -> (i64, String, bool, bool) {
    (
        (line.time * 1000.).round() as i64,
        line.lrc.trim().to_owned(),
        line.is_bg,
        line.is_duet,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn generated_lrc_metadata_does_not_override_rich_embedded_vocals() {
        let raw = r#"<tt xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><body><div><p begin="1s" end="3s" ttm:agent="v1"><span begin="1s" end="2s">main</span><span ttm:role="x-roman">reading</span></p><p begin="1s" end="4s" ttm:agent="v2">parallel</p></div></body></tt>"#;
        let lines = lyric_native::parse(raw, None, None, None).unwrap();
        let generated =
            lyric_native::export::format(&lines, "[ti:Song]\n[ar:Artists]", &Default::default());
        let embedded = vec![raw.to_owned()];
        let (options, source) = primary_candidates(
            vec![Candidate::parse(&generated, None).unwrap()],
            &embedded,
            None,
        );
        assert_eq!(source, "embedded");
        assert_eq!(options[0].lines, lines);
        for changed in [
            generated.replace("parallel", "edited"),
            generated.replace("00:01.000", "00:01.250"),
        ] {
            let (_, source) = primary_candidates(
                vec![Candidate::parse(&changed, None).unwrap()],
                &embedded,
                None,
            );
            assert_eq!(source, "sidecar");
        }
    }

    #[test]
    fn inferred_lrc_background_cannot_override_matching_literal_ttml() {
        let raw = r#"<tt><body><div><p begin="1s" end="3s">(literal text)</p></div></body></tt>"#;
        let lines = lyric_native::parse(raw, None, None, None).unwrap();
        let generated = lyric_native::export::format(&lines, raw, &Default::default());
        let sidecar = Candidate::parse(&generated, None).unwrap();
        assert!(sidecar.lines[0].structured && sidecar.lines[0].is_bg);
        let (options, source) = primary_candidates(vec![sidecar], &[raw.to_owned()], None);
        assert_eq!(source, "embedded");
        assert_eq!(options[0].lines[0].lrc, "(literal text)");
        assert!(!options[0].lines[0].is_bg);
    }
    const ORIGINAL: &str = "[1000,2000](1000,800,0)そ(1800,1200,0)ら";
    const ROMAN: &str = "[1000,2000](1000,800,0)so (1800,1200,0)ra";
    const TRANSLATION: &str = "[00:01.00]天空";

    #[test]
    fn mixed_case_extensions_preserve_rich_lyrics_and_explicit_companions() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let media = root.join("曲 # 1.flac");
        let files = [
            ("lrc", "[00:01.00]そら"),
            ("YrC", ORIGINAL),
            ("translation.LRC", TRANSLATION),
            ("romanization.YRC", ROMAN),
        ];
        for (suffix, text) in files {
            std::fs::write(media.with_extension(suffix), text).unwrap();
        }
        let result = read(&media, &root);
        assert_eq!(result["source"], "sidecar");
        assert_eq!(result["rawLrc"], ORIGINAL);
        let line = &result["parsedLines"][0];
        assert_eq!(line["translation"], "天空");
        assert_eq!(line["romanization"], "so ra");
        assert_eq!(line["words"][0]["endTime"], 1.8);
        let system = result["systemLrc"].as_str().unwrap();
        assert!(!system.is_empty());
        assert!(!system.contains('<'));
        assert_eq!(line["romanizationWords"][1]["endTime"], 3.0);
        for (suffix, text) in files {
            assert_eq!(
                std::fs::read_to_string(media.with_extension(suffix)).unwrap(),
                text
            );
        }
        // Do not cache a directory snapshot across lyric requests.
        std::fs::write(media.with_extension("YrC"), "[1000,2000](1000,2000,0)new").unwrap();
        assert_eq!(read(&media, &root)["parsedLines"][0]["lrc"], "new");
    }

    #[test]
    fn case_collisions_are_order_independent_and_stems_remain_exact() {
        // Synthetic directory entries exercise case-sensitive filesystem rules
        // on Windows hosts as well; no dependence on the host's case folding.
        let media = Path::new("music/song.flac");
        let names = [
            "song.LRC",
            "song.LrC", // Ambiguous without an exact lowercase name.
            "song.YRC",
            "song.yrc", // Exact name always wins.
            "Song.ttml",
            "song .ttml",
            "song-other.ttml",
            "song.translation.LrC",
            "song.Translation.lrc",
            "song.ROMANIZATION.yrc",
            "song.lrc.bak",
        ];
        let select = |names: Vec<&str>| {
            Sidecars::select(
                media,
                names.into_iter().map(|name| Ok(OsString::from(name))),
            )
            .unwrap()
        };
        let forward = select(names.to_vec());
        let reverse = select(names.into_iter().rev().collect());
        assert_eq!(forward, reverse);
        assert_eq!(forward.len(), 2);
        assert_eq!(forward["yrc"], Path::new("music/song.yrc"));
        assert_eq!(
            forward["translation.lrc"],
            Path::new("music/song.translation.LrC")
        );
        let exact = select(vec!["song.LRC", "song.LrC", "song.lrc"]);
        assert_eq!(exact["lrc"], Path::new("music/song.lrc"));
        assert_eq!(exact, select(vec!["song.lrc", "song.LrC", "song.LRC"]));
    }

    #[test]
    fn incomplete_enumeration_never_publishes_partial_case_matches() {
        let media = Path::new("music/song.flac");
        let complete = std::iter::once(Ok(OsString::from("song.LRC")))
            .chain((1..DIRECTORY_ENTRY_LIMIT).map(|_| Ok(OsString::from("other.flac"))));
        assert!(
            Sidecars::select(media, complete)
                .unwrap()
                .contains_key("lrc")
        );
        let incomplete = std::iter::once(Ok(OsString::from("song.LRC")))
            .chain((0..DIRECTORY_ENTRY_LIMIT).map(|_| Ok(OsString::from("other.flac"))));
        assert!(Sidecars::select(media, incomplete).is_none());
        assert!(
            Sidecars::select(
                media,
                [
                    Ok(OsString::from("song.LRC")),
                    Err(std::io::Error::from(std::io::ErrorKind::PermissionDenied)),
                ]
            )
            .is_none()
        );
    }

    #[test]
    fn discovery_does_not_recurse_or_read_outside_root_or_directories() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let media = root.join("song.flac");
        std::fs::create_dir(root.join("nested")).unwrap();
        std::fs::write(root.join("nested/song.LRC"), TRANSLATION).unwrap();
        std::fs::create_dir(media.with_extension("YRC")).unwrap();
        assert_eq!(read(&media, &root)["source"], "none");
        let outside = tempfile::tempdir().unwrap();
        let outside_media = outside.path().canonicalize().unwrap().join("song.flac");
        std::fs::write(outside_media.with_extension("LRC"), TRANSLATION).unwrap();
        assert!(Sidecars::discover(&outside_media, &root).paths.is_empty());
    }

    fn utf16(text: &str, little: bool) -> Vec<u8> {
        let mut bytes = if little {
            vec![0xff, 0xfe]
        } else {
            vec![0xfe, 0xff]
        };
        for unit in text.encode_utf16() {
            bytes.extend(if little {
                unit.to_le_bytes()
            } else {
                unit.to_be_bytes()
            });
        }
        bytes
    }

    #[test]
    fn unicode_sidecars_preserve_text_times_and_companions() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let media = root.join("song.flac");
        let raw = "[00:01.00]天空🎵";
        for little in [true, false] {
            let bytes = utf16(raw, little);
            std::fs::write(media.with_extension("lrc"), &bytes).unwrap();
            std::fs::write(
                media.with_extension("translation.lrc"),
                utf16(TRANSLATION, !little),
            )
            .unwrap();
            let result = read(&media, &root);
            assert_eq!(result["source"], "sidecar");
            assert_eq!(result["rawLrc"], raw);
            assert_eq!(result["parsedLines"][0]["lrc"], "天空🎵");
            assert_eq!(result["parsedLines"][0]["time"], 1.0);
            assert_eq!(result["parsedLines"][0]["translation"], "天空");
            assert_eq!(std::fs::read(media.with_extension("lrc")).unwrap(), bytes);
        }
        assert_eq!(
            decode_sidecar(format!("\u{feff}{raw}").as_bytes()).as_deref(),
            Some(raw)
        );
        assert_eq!(decode_sidecar(raw.as_bytes()).as_deref(), Some(raw));
    }

    #[test]
    fn malformed_unicode_and_decode_expansion_are_rejected() {
        for bytes in [
            vec![0xff, 0xfe, 1],                 // Odd byte count.
            vec![0xff, 0xfe, 0, 0xd8],           // Unpaired high surrogate.
            vec![0xfe, 0xff, 0xdc, 0],           // Unpaired low surrogate.
            vec![0xff, 0xfe, 0, 0, 65, 0, 0, 0], // UTF-32 LE.
            vec![0, 0, 0xfe, 0xff, 0, 0, 0, 65], // UTF-32 BE.
            vec![0xc3, 0x28],                    // Invalid UTF-8.
            utf16("a\0b", true),
            utf16("  ", false),
            utf16(&"天".repeat(BYTE_LIMIT / 3 + 1), true),
            vec![b'a'; BYTE_LIMIT + 1],
        ] {
            assert!(decode_sidecar(&bytes).is_none());
        }
        let boundary = "a".repeat(BYTE_LIMIT);
        assert_eq!(
            decode_sidecar(boundary.as_bytes()).unwrap().len(),
            BYTE_LIMIT
        );
    }

    #[test]
    fn rich_sidecar_and_explicit_companions_keep_word_times() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let media = root.join("song.flac");
        std::fs::write(&media, b"broken media with usable sidecar").unwrap();
        std::fs::write(media.with_extension("lrc"), "[00:01.00]そら").unwrap();
        std::fs::write(media.with_extension("yrc"), ORIGINAL).unwrap();
        std::fs::write(media.with_extension("translation.lrc"), TRANSLATION).unwrap();
        std::fs::write(media.with_extension("romanization.yrc"), ROMAN).unwrap();
        let result = read(&media, &root);
        let l = &result["parsedLines"][0];
        assert_eq!(result["rawLrc"], ORIGINAL);
        assert_eq!(result["translation"], TRANSLATION);
        assert_eq!(result["romanization"], ROMAN);
        assert_eq!(l["lrc"], "そら");
        assert_eq!(l["translation"], "天空");
        assert_eq!(l["romanization"], "so ra");
        assert_eq!(l["hasWordTimeline"], true);
        assert_eq!(l["hasRomanizationWordTimeline"], true);
        assert_eq!(l["words"][0]["startTime"], 1.0);
        assert_eq!(l["words"][0]["endTime"], 1.8);
        assert_eq!(l["romanizationWords"][1]["endTime"], 3.0);
        assert!(result["downloadLrc"].as_str().unwrap().contains("天空"));
        // Malformed higher-priority format does not mask the working document.
        std::fs::write(media.with_extension("ttml"), "<tt><body>").unwrap();
        assert_eq!(read(&media, &root)["rawLrc"], ORIGINAL);
        // Unrelated filenames and invalid companions never create extra tracks.
        std::fs::write(media.with_extension("translation.lrc"), [255]).unwrap();
        assert!(read(&media, &root)["parsedLines"][0]["translation"].is_null());
        assert_eq!(
            std::fs::read(media).unwrap(),
            b"broken media with usable sidecar"
        );
    }

    #[test]
    #[ignore = "read-only local media proof; set BAKA_EMBEDDED_LYRIC_SAMPLE"]
    fn embedded_spl_local_sample_preserves_word_timing() {
        let path = PathBuf::from(std::env::var_os("BAKA_EMBEDDED_LYRIC_SAMPLE").unwrap())
            .canonicalize()
            .unwrap();
        let before = std::fs::read(&path).unwrap();
        let result = read(&path, path.parent().unwrap());
        assert_eq!(result["source"], "embedded");
        let lines = result["parsedLines"].as_array().unwrap();
        assert_eq!(lines.len(), 29);
        assert!(lines.iter().all(|line| {
            line["hasWordTimeline"] == true
                && line["words"]
                    .as_array()
                    .is_some_and(|words| words.len() > 1)
                && !line["lrc"].as_str().unwrap().contains(['<', '>'])
        }));
        assert_eq!(lines[0]["words"].as_array().unwrap().len(), 7);
        assert_eq!(lines[0]["words"][0]["startTime"], 23.088);
        assert_eq!(lines[0]["words"][0]["endTime"], 23.3);
        assert_eq!(lines[0]["words"][6]["endTime"], 25.751);
        assert_eq!(std::fs::read(path).unwrap(), before);
    }

    #[test]
    fn embedded_enhanced_lrc_preserves_primary_roman_and_translation() {
        use lofty::{
            config::WriteOptions,
            prelude::TagExt,
            tag::{ItemKey, Tag, TagType},
        };
        let raw = "[00:01.00]<00:01.00>so <00:01.80>ra<00:03.00>\n[00:01.00]<00:01.00>そ<00:01.80>ら<00:03.00>\n[00:01.00]天空";
        for (name, bytes, kind, key) in [
            (
                "song.mp3",
                include_bytes!("../../tests/tag_fixtures/tone.mp3").as_slice(),
                TagType::Id3v2,
                ItemKey::UnsyncLyrics,
            ),
            (
                "song.flac",
                include_bytes!("../../tests/tag_fixtures/tone.flac").as_slice(),
                TagType::VorbisComments,
                ItemKey::Lyrics,
            ),
        ] {
            let temp = tempfile::tempdir().unwrap();
            let root = temp.path().canonicalize().unwrap();
            let path = root.join(name);
            std::fs::write(&path, bytes).unwrap();
            let mut tag = Tag::new(kind);
            tag.insert_text(key, raw.into());
            tag.save_to_path(&path, WriteOptions::default()).unwrap();
            let original = std::fs::read(&path).unwrap();
            // A malformed Unicode sidecar must not hide valid embedded lyrics.
            let malformed = [0xff, 0xfe, 0, 0xd8];
            std::fs::write(path.with_extension("lrc"), malformed).unwrap();
            let result = read(&path, &root);
            assert_eq!(result["source"], "embedded");
            let l = &result["parsedLines"][0];
            assert_eq!(l["lrc"], "そら");
            assert_eq!(l["romanization"], "so ra");
            assert_eq!(l["translation"], "天空");
            assert_eq!(l["hasRomanizationWordTimeline"], true);
            assert_eq!(l["words"][1]["endTime"], 3.0);
            assert_eq!(
                std::fs::read(path.with_extension("lrc")).unwrap(),
                malformed
            );
            assert_eq!(std::fs::read(path).unwrap(), original);
        }
    }

    #[test]
    fn qrc_xml_and_encrypted_text_use_the_shared_decoder() {
        let xml = "<QrcInfos><LyricInfo><Lyric_1 LyricContent=\"[1000,2000]A(1000,800)B(1800,1200)\"/></LyricInfo></QrcInfos>";
        let parsed = Candidate::parse(xml, None).unwrap();
        assert_eq!(parsed.lines[0].lrc, "AB");
        assert_eq!(parsed.lines[0].words[1].end_time, 3.0);
        let vectors: Value = serde_json::from_str(include_str!(
            "../../../baka-plugin-host/tests/qrc_vectors.json"
        ))
        .unwrap();
        for vector in vectors.as_array().unwrap() {
            let parsed = Candidate::parse(vector["encrypted"].as_str().unwrap(), None).unwrap();
            assert!(!parsed.lines.is_empty());
            assert!(!parsed.raw.contains("LyricContent="));
        }
        assert!(Candidate::parse(&"0".repeat(32), None).is_none());
    }

    #[test]
    fn embedded_artist_context_controls_vocal_layout() {
        use lofty::{
            config::WriteOptions,
            prelude::TagExt,
            tag::{ItemKey, Tag, TagType},
        };
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let path = root.join("song.flac");
        std::fs::write(&path, include_bytes!("../../tests/tag_fixtures/tone.flac")).unwrap();
        let mut tag = Tag::new(TagType::VorbisComments);
        tag.insert_text(ItemKey::Lyrics, "[00:01.00](Reply)\n[00:04.00]Next".into());
        tag.insert_text(ItemKey::TrackArtist, "Solo".into());
        tag.save_to_path(&path, WriteOptions::default()).unwrap();
        let solo = read(&path, &root);
        assert_eq!(solo["parsedLines"][0]["lrc"], "Reply");
        assert_eq!(solo["parsedLines"][0]["isBG"], true);
        tag.insert_text(ItemKey::TrackArtist, "Solo / Guest".into());
        tag.save_to_path(&path, WriteOptions::default()).unwrap();
        let duet = read(&path, &root);
        assert_eq!(duet["parsedLines"][0]["isBG"], false);
        assert_eq!(duet["parsedLines"][0]["isDuet"], true);
    }

    #[test]
    fn ttml_roles_and_ruby_survive_companion_attachment() {
        let raw = r#"<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" xmlns:tts="http://www.w3.org/ns/ttml#styling"><body><div><p begin="1s" end="4s" ttm:agent="v1"><span tts:ruby="container"><span tts:ruby="base">空</span><span tts:ruby="textContainer"><span tts:ruby="text" begin="1s" end="2s">そら</span></span></span><span ttm:role="x-roman">sora</span><span ttm:role="x-bg" begin="2s" end="3s">(oh)</span></p><p begin="4s" end="5s" ttm:agent="v2">reply</p></div></body></tt>"#;
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let path = root.join("song.flac");
        std::fs::write(path.with_extension("ttml"), raw).unwrap();
        std::fs::write(path.with_extension("translation.lrc"), TRANSLATION).unwrap();
        let result = read(&path, &root);
        let lines = &result["parsedLines"];
        assert_eq!(lines[0]["words"][0]["ruby"][0]["text"], "そら");
        assert_eq!(lines[0]["translation"], "天空");
        assert_eq!(lines[0]["romanization"], "sora");
        assert_eq!(lines[1]["isBG"], true);
        assert_eq!(lines[2]["isDuet"], true);
        let lyricon = &result["lyriconLines"];
        assert_eq!(lyricon[0]["text"], lines[0]["lrc"]);
        assert_eq!(lyricon[0]["translation"], lines[0]["translation"]);
        assert_eq!(lyricon[0]["roma"], "sora");
        assert!(
            lyricon
                .as_array()
                .unwrap()
                .iter()
                .any(|line| { line["text"] == "reply" && line["isAlignedRight"] == true })
        );
    }
}
