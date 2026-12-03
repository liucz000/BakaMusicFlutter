//! FLAC metadata-only rewrite. Audio frames are copied byte-for-byte, never decoded.
use super::{Request, Result, copy_hash};
use lofty::picture::{Picture, PictureInformation};
use std::{
    fs::File,
    io::{Cursor, Read, Seek, SeekFrom, Write},
};

const MAX_METADATA: usize = 32 * 1024 * 1024;
const MAX_BLOCK: usize = 0xff_ffff;
const PADDING: usize = 64 * 1024;
#[derive(Debug, PartialEq, Eq)]
struct Block {
    kind: u8,
    data: Vec<u8>,
}

fn read_blocks(file: &mut File) -> Result<(Vec<Block>, u64)> {
    file.rewind()?;
    let size = file.metadata()?.len();
    let mut magic = [0; 4];
    file.read_exact(&mut magic)?;
    if &magic != b"fLaC" {
        return Err("Invalid FLAC magic".into());
    }
    let mut blocks = Vec::new();
    let mut total = 4usize;
    loop {
        if blocks.len() >= 4096 {
            return Err("Too many FLAC blocks".into());
        }
        let mut header = [0; 4];
        file.read_exact(&mut header)?;
        let kind = header[0] & 127;
        let length = u32::from_be_bytes([0, header[1], header[2], header[3]]) as usize;
        total = total
            .checked_add(4 + length)
            .ok_or("Metadata length overflow")?;
        if total > MAX_METADATA || total as u64 > size {
            return Err("FLAC metadata exceeds bounds".into());
        }
        if kind == 127
            || (blocks.is_empty() && (kind != 0 || length != 34))
            || (!blocks.is_empty() && kind == 0)
        {
            return Err("Invalid FLAC metadata block chain".into());
        }
        let mut data = vec![0; length];
        file.read_exact(&mut data)?;
        blocks.push(Block { kind, data });
        if header[0] & 128 != 0 {
            break;
        }
    }
    let offset = file.stream_position()?;
    let mut sync = [0; 2];
    file.read_exact(&mut sync)?;
    if sync[0] != 255 || sync[1] & 254 != 248 {
        return Err("FLAC audio frame sync missing".into());
    }
    file.seek(SeekFrom::Start(offset))?;
    Ok((blocks, offset))
}

fn le_string(reader: &mut Cursor<&[u8]>) -> Result<Vec<u8>> {
    let mut length = [0; 4];
    reader.read_exact(&mut length)?;
    let length = u32::from_le_bytes(length) as usize;
    if length
        > reader
            .get_ref()
            .len()
            .saturating_sub(reader.position() as usize)
    {
        return Err("Invalid Vorbis string length".into());
    }
    let mut value = vec![0; length];
    reader.read_exact(&mut value)?;
    Ok(value)
}

fn put_string(output: &mut Vec<u8>, value: &[u8]) -> Result<()> {
    if output.len() + 4 + value.len() > MAX_BLOCK {
        return Err("Vorbis comment exceeds block limit".into());
    }
    output.extend_from_slice(&(value.len() as u32).to_le_bytes());
    output.extend_from_slice(value);
    Ok(())
}

fn update(blocks: Vec<Block>, request: &Request, picture: Option<&Picture>) -> Result<Vec<Block>> {
    let mut vendor = b"BakaMusic Rust".to_vec();
    let mut comments = Vec::<Vec<u8>>::new();
    let mut preserved = Vec::new();
    let mut had_comments = false;
    for block in blocks {
        if block.kind == 4 {
            let mut reader = Cursor::new(block.data.as_slice());
            let original_vendor = le_string(&mut reader)?;
            if !had_comments {
                vendor = original_vendor;
                had_comments = true;
            }
            let mut count = [0; 4];
            reader.read_exact(&mut count)?;
            let count = u32::from_le_bytes(count) as usize;
            if count > block.data.len() / 4 || count + comments.len() > 65536 {
                return Err("Invalid Vorbis comment count".into());
            }
            for _ in 0..count {
                let value = le_string(&mut reader)?;
                let key = value.split(|b| *b == b'=').next().unwrap_or_default();
                let replaced = (!request.preserve_identity
                    && [b"TITLE".as_slice(), b"ARTIST"]
                        .iter()
                        .any(|k| key.eq_ignore_ascii_case(k)))
                    || (request.album.is_some() && key.eq_ignore_ascii_case(b"ALBUM"))
                    || (request.album_artist.is_some() && key.eq_ignore_ascii_case(b"ALBUMARTIST"))
                    || (request.lyrics.is_some()
                        && (key.eq_ignore_ascii_case(b"LYRICS")
                            || key.eq_ignore_ascii_case(b"UNSYNCEDLYRICS")));
                if !replaced {
                    comments.push(value);
                }
            }
            if reader.position() != block.data.len() as u64 {
                return Err("Trailing Vorbis comment data".into());
            }
        } else if block.kind == 1 {
            // Replace existing padding with a bounded amount.
        } else if block.kind == 6
            && picture.is_some()
            && block.data.get(..4) == Some(&3u32.to_be_bytes())
        {
            // Only replace the front cover, retain other picture types.
        } else {
            preserved.push(block);
        }
    }
    for (key, value) in [
        (
            "TITLE",
            (!request.preserve_identity).then_some(&request.title),
        ),
        (
            "ARTIST",
            (!request.preserve_identity).then_some(&request.artist),
        ),
        ("ALBUM", request.album.as_ref()),
        ("ALBUMARTIST", request.album_artist.as_ref()),
        ("LYRICS", request.lyrics.as_ref()),
    ] {
        if let Some(value) = value {
            comments.push(format!("{key}={value}").into_bytes());
        }
    }
    let mut data = Vec::new();
    put_string(&mut data, &vendor)?;
    data.extend_from_slice(&(comments.len() as u32).to_le_bytes());
    for value in comments {
        put_string(&mut data, &value)?;
    }
    preserved.push(Block { kind: 4, data });
    if let Some(pic) = picture {
        let data = pic.as_flac_bytes(PictureInformation::from_picture(pic)?, false);
        if data.len() > MAX_BLOCK {
            return Err("FLAC picture exceeds block limit".into());
        }
        preserved.push(Block { kind: 6, data });
    }
    preserved.push(Block {
        kind: 1,
        data: vec![0; PADDING],
    });
    if preserved.iter().map(|b| b.data.len() + 4).sum::<usize>() + 4 > MAX_METADATA {
        return Err("Output metadata exceeds limit".into());
    }
    Ok(preserved)
}

pub(super) fn rewrite(
    source: &mut File,
    destination: &mut File,
    request: &Request,
    picture: Option<&Picture>,
) -> Result<&'static str> {
    let (blocks, offset) = read_blocks(source)?;
    let expected_audio_size = source
        .metadata()?
        .len()
        .checked_sub(offset)
        .ok_or("Bad FLAC offset")?;
    let blocks = update(blocks, request, picture)?;
    destination.write_all(b"fLaC")?;
    for (index, block) in blocks.iter().enumerate() {
        let mut header = (block.data.len() as u32).to_be_bytes();
        header[0] = block.kind | if index == blocks.len() - 1 { 128 } else { 0 };
        destination.write_all(&header)?;
        destination.write_all(&block.data)?;
    }
    let original = copy_hash(source, destination)?;
    if original.0 != expected_audio_size {
        return Err("FLAC audio length changed while copying".into());
    }
    destination.flush()?;
    destination.sync_all()?;
    let (readback, _) = read_blocks(destination)?;
    if readback != blocks {
        return Err("FLAC metadata readback differs".into());
    }
    let actual = copy_hash(destination, &mut std::io::sink())?;
    if original != actual {
        return Err("FLAC audio SHA-256 verification failed".into());
    }
    Ok("flac-metadata-and-audio-sha256")
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::download_tags::write_tags;

    fn fixture(path: &std::path::Path, size: usize) {
        let mut f = File::create(path).unwrap();
        f.write_all(b"fLaC\x00\x00\x00\x22").unwrap();
        f.write_all(&[0; 34]).unwrap();
        f.write_all(&[0x82, 0, 0, 4, 1, 2, 3, 4]).unwrap(); // application block
        f.write_all(&[255, 248]).unwrap();
        let chunk = vec![0x55; 1024 * 1024];
        for _ in 0..size {
            f.write_all(&chunk).unwrap();
        }
    }
    #[test]
    fn large_audio_is_identical_and_tags_roundtrip() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("hires.flac");
        fixture(&path, 40);
        let mut file = File::open(&path).unwrap();
        read_blocks(&mut file).unwrap();
        let hash = copy_hash(&mut file, &mut std::io::sink()).unwrap();
        drop(file);
        let request = Request {
            path: path.to_str().unwrap().into(),
            title: "中文标题".into(),
            artist: "A / B".into(),
            lyrics: Some("[00:01.00]歌词".into()),
            ..Default::default()
        };
        for _ in 0..2 {
            assert_eq!(
                write_tags(&request).unwrap()["verification"],
                "flac-metadata-and-audio-sha256"
            );
            let mut f = File::open(&path).unwrap();
            let (blocks, _) = read_blocks(&mut f).unwrap();
            assert_eq!(blocks.iter().filter(|b| b.kind == 4).count(), 1);
            assert!(blocks.iter().any(|b| b.kind == 2 && b.data == [1, 2, 3, 4]));
            assert!(blocks.iter().any(|b| {
                b.kind == 4
                    && b.data
                        .windows("TITLE=中文标题".len())
                        .any(|w| w == "TITLE=中文标题".as_bytes())
            }));
            assert_eq!(copy_hash(&mut f, &mut std::io::sink()).unwrap(), hash);
        }
        assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1);
    }
    #[test]
    fn corrupt_input_is_preserved_without_temp_leak() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("broken.flac");
        // Reproduces the supplied sample's valid prefix then a zero block chain.
        let mut bytes = b"fLaC\x00\x00\x00\x22".to_vec();
        bytes.extend_from_slice(&[0; 128]);
        std::fs::write(&path, &bytes).unwrap();
        assert!(
            write_tags(&Request {
                path: path.to_str().unwrap().into(),
                ..Default::default()
            })
            .is_err()
        );
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
        assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1);
    }
    #[test]
    fn comments_preserve_unknown_fields_and_optional_values() {
        let mut comment = Vec::new();
        put_string(&mut comment, b"original vendor").unwrap();
        comment.extend_from_slice(&3u32.to_le_bytes());
        for value in [
            b"REPLAYGAIN_TRACK_GAIN=-3 dB".as_slice(),
            b"LYRICS=old",
            b"title=old",
        ] {
            put_string(&mut comment, value).unwrap();
        }
        let blocks = vec![
            Block {
                kind: 0,
                data: vec![0; 34],
            },
            Block {
                kind: 4,
                data: comment,
            },
        ];
        let updated = update(
            blocks,
            &Request {
                title: "new".into(),
                ..Default::default()
            },
            None,
        )
        .unwrap();
        let data = &updated.iter().find(|b| b.kind == 4).unwrap().data;
        for value in [
            b"REPLAYGAIN_TRACK_GAIN=-3 dB".as_slice(),
            b"LYRICS=old",
            b"TITLE=new",
            b"original vendor",
        ] {
            assert!(data.windows(value.len()).any(|w| w == value));
        }
        assert!(!data.windows(9).any(|w| w == b"title=old"));
    }
    #[test]
    fn copying_failure_does_not_touch_source() {
        struct FailAfter(usize);
        impl Write for FailAfter {
            fn write(&mut self, b: &[u8]) -> std::io::Result<usize> {
                if self.0 == 0 {
                    return Err(std::io::Error::other("injected disk full"));
                }
                let n = b.len().min(self.0);
                self.0 -= n;
                Ok(n)
            }
            fn flush(&mut self) -> std::io::Result<()> {
                Ok(())
            }
        }
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("source.flac");
        fixture(&path, 2);
        let before = std::fs::read(&path).unwrap();
        for offset in [0, 42, 1024, 1024 * 1024, 2 * 1024 * 1024] {
            assert!(copy_hash(&mut File::open(&path).unwrap(), &mut FailAfter(offset)).is_err());
            assert_eq!(std::fs::read(&path).unwrap(), before);
        }
    }
}
