//! Local lyric selection, decoding and rich parsing; never fetches online data.
use baka_plugin_host::lyric_native::{self, Line};
use serde_json::{Value, json};
use std::{fs::File, io::Read, path::Path};

pub(super) const BYTE_LIMIT: usize = 256 * 1024;
const FORMATS: &[&str] = &["ttml", "yrc", "qrc", "krc", "lys", "lqe", "lrc"];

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
        if payload.len() % 2 != 0 {
            return None;
        }
        let units = payload.chunks_exact(2).map(|pair| {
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

fn candidates(path: &Path, root: &Path, suffixes: &[&str], artist: Option<&str>) -> Vec<Candidate> {
    suffixes
        .iter()
        .filter_map(|suffix| {
            sidecar(&path.with_extension(suffix), root)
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

/// Read only after the owner verifies the media, source generation and root.
pub(super) fn read(path: &Path, root: &Path) -> Value {
    let (embedded, artist) = super::metadata::embedded_lyrics(path);
    let artist = artist.as_deref();
    let mut options = candidates(path, root, FORMATS, artist);
    let source = if options.is_empty() {
        options = embedded
            .iter()
            .filter_map(|raw| Candidate::parse(raw, artist))
            .collect();
        "embedded"
    } else {
        "sidecar"
    };
    let Some(index) = best(&options) else {
        return json!({"rawLrc":"","parsedLines":[],"source":"none"});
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
    let translations = candidates(
        path,
        root,
        &["translation.lrc", "trans.lrc", "tlrc"],
        artist,
    );
    let romanizations = candidates(
        path,
        root,
        &[
            "romanization.yrc",
            "romanization.lrc",
            "romaji.lrc",
            "roma.lrc",
            "romalrc",
        ],
        artist,
    );
    let translation = best(&translations).map(|i| translations[i].raw.as_str());
    let romanization = best(&romanizations).map(|i| romanizations[i].raw.as_str());
    if translation.is_some() || romanization.is_some() {
        let _ =
            lyric_native::attach_secondary(&mut chosen.lines, translation, romanization, artist);
    }
    let download = lyric_native::export::format(&chosen.lines, &chosen.raw, &Default::default());
    json!({"rawLrc":chosen.raw,"translation":translation,"romanization":romanization,
        "parsedLines":chosen.lines,"downloadLrc":download,"source":source})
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
    const ORIGINAL: &str = "[1000,2000](1000,800,0)そ(1800,1200,0)ら";
    const ROMAN: &str = "[1000,2000](1000,800,0)so (1800,1200,0)ra";
    const TRANSLATION: &str = "[00:01.00]天空";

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
    }
}
