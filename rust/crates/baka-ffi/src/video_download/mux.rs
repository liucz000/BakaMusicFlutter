//! Lossless fragmented-MP4 muxing for separate DASH video/audio files.
//! Copies sample payloads unchanged, remaps track IDs and absolute fragment bases.
use super::*;
const INVALID: &str = "mv_download_requires_mux";
#[derive(Clone)]
struct BoxInfo {
    offset: u64,
    size: u64,
    kind: [u8; 4],
    header: u64,
}
fn boxes(file: &mut File) -> Result<Vec<BoxInfo>, String> {
    let len = file.metadata().map_err(|_| INVALID)?.len();
    let mut offset = 0;
    let mut out = Vec::new();
    while offset < len {
        file.seek(SeekFrom::Start(offset)).map_err(|_| INVALID)?;
        let mut head = [0u8; 8];
        file.read_exact(&mut head).map_err(|_| INVALID)?;
        let raw = u32::from_be_bytes(head[..4].try_into().unwrap());
        let (size, header) = match raw {
            // An EOF-sized box would consume the appended companion stream.
            // Reject it rather than publish a superficially valid silent file.
            0 => return Err(INVALID.into()),
            1 => {
                let mut n = [0u8; 8];
                file.read_exact(&mut n).map_err(|_| INVALID)?;
                (u64::from_be_bytes(n), 16)
            }
            _ => (raw as u64, 8),
        };
        if size < header || size > len - offset || out.len() > 100000 {
            return Err(INVALID.into());
        }
        out.push(BoxInfo {
            offset,
            size,
            kind: head[4..8].try_into().unwrap(),
            header,
        });
        offset += size;
    }
    Ok(out)
}
fn read_box(file: &mut File, info: &BoxInfo) -> Result<Vec<u8>, String> {
    if info.header != 8 || info.size > 16 * 1024 * 1024 {
        return Err(INVALID.into());
    }
    file.seek(SeekFrom::Start(info.offset))
        .map_err(|_| INVALID)?;
    let mut data = vec![0u8; info.size as usize];
    file.read_exact(&mut data).map_err(|_| INVALID)?;
    Ok(data)
}
fn children(data: &[u8]) -> Result<Vec<std::ops::Range<usize>>, String> {
    let mut offset = 8;
    let mut result = Vec::new();
    while offset < data.len() {
        if offset + 8 > data.len() {
            return Err(INVALID.into());
        }
        let size = u32::from_be_bytes(data[offset..offset + 4].try_into().unwrap()) as usize;
        if size < 8 || size > data.len() - offset {
            return Err(INVALID.into());
        }
        result.push(offset..offset + size);
        offset += size;
    }
    Ok(result)
}
fn kind(data: &[u8], kind: &[u8; 4]) -> bool {
    data.get(4..8) == Some(kind)
}
fn build(kind: &[u8; 4], payload: Vec<u8>) -> Vec<u8> {
    let mut out = ((payload.len() + 8) as u32).to_be_bytes().to_vec();
    out.extend(kind);
    out.extend(payload);
    out
}
fn track(moov: &[u8], id: u32, handler: &[u8; 4]) -> Result<Vec<u8>, String> {
    let tracks: Vec<_> = children(moov)?
        .into_iter()
        .filter(|r| kind(&moov[r.clone()], b"trak"))
        .collect();
    if tracks.len() != 1 {
        return Err(INVALID.into());
    }
    let mut track = moov[tracks[0].clone()].to_vec();
    let mut valid = false;
    let mut tkhd = false;
    for range in children(&track)? {
        let child = &mut track[range];
        if kind(child, b"tkhd") {
            let offset = if child.get(8) == Some(&1) { 28 } else { 20 };
            child
                .get_mut(offset..offset + 4)
                .ok_or(INVALID)?
                .copy_from_slice(&id.to_be_bytes());
            tkhd = true;
        }
        if kind(child, b"mdia") {
            for r in children(child)? {
                if kind(&child[r.clone()], b"hdlr") {
                    valid = child[r].get(16..20) == Some(handler);
                }
            }
        }
    }
    if !valid || !tkhd {
        return Err(INVALID.into());
    }
    Ok(track)
}
fn trex(moov: &[u8], id: u32) -> Result<Vec<u8>, String> {
    for r in children(moov)? {
        let child = &moov[r];
        if kind(child, b"mvex") {
            for r in children(child)? {
                if kind(&child[r.clone()], b"trex") {
                    let mut trex = child[r].to_vec();
                    trex.get_mut(12..16)
                        .ok_or(INVALID)?
                        .copy_from_slice(&id.to_be_bytes());
                    return Ok(trex);
                }
            }
        }
    }
    Err(INVALID.into())
}
fn patch_fragment(data: &mut [u8], id: u32, delta: i128) -> Result<(), String> {
    for r in children(data)? {
        let child = &mut data[r];
        if kind(child, b"traf") {
            for r in children(child)? {
                let box_data = &mut child[r];
                if kind(box_data, b"tfhd") {
                    let flags =
                        u32::from_be_bytes(box_data.get(8..12).ok_or(INVALID)?.try_into().unwrap())
                            & 0xffffff;
                    box_data
                        .get_mut(12..16)
                        .ok_or(INVALID)?
                        .copy_from_slice(&id.to_be_bytes());
                    if flags & 1 != 0 {
                        let bytes = box_data.get_mut(16..24).ok_or(INVALID)?;
                        let old = u64::from_be_bytes(bytes.try_into().unwrap());
                        let new = u64::try_from(old as i128 + delta).map_err(|_| INVALID)?;
                        bytes.copy_from_slice(&new.to_be_bytes());
                    } else if flags & 0x020000 == 0 {
                        return Err(INVALID.into());
                    }
                }
            }
        }
    }
    Ok(())
}
fn copy_fragments(
    file: &mut File,
    infos: &[BoxInfo],
    output: &mut File,
    id: u32,
    job: &Job,
) -> Result<(), String> {
    for info in infos {
        check(job)?;
        if &info.kind == b"moof" {
            let at = output.stream_position().map_err(|_| INVALID)?;
            let mut data = read_box(file, info)?;
            patch_fragment(&mut data, id, at as i128 - info.offset as i128)?;
            output.write_all(&data).map_err(|_| "MV mux write failed")?;
        } else if &info.kind == b"mdat" {
            file.seek(SeekFrom::Start(info.offset))
                .map_err(|_| INVALID)?;
            let mut remaining = info.size;
            let mut buffer = vec![0u8; 256 * 1024];
            while remaining > 0 {
                check(job)?;
                let take = remaining.min(buffer.len() as u64) as usize;
                file.read_exact(&mut buffer[..take]).map_err(|_| INVALID)?;
                output
                    .write_all(&buffer[..take])
                    .map_err(|_| "MV mux write failed")?;
                remaining -= take as u64;
            }
        }
    }
    Ok(())
}
pub(super) fn combine(
    video: &mut File,
    audio: &mut File,
    output: &mut File,
    job: &Job,
) -> Result<(), String> {
    let vb = boxes(video)?;
    let ab = boxes(audio)?;
    if !vb.iter().any(|b| &b.kind == b"moof") || !ab.iter().any(|b| &b.kind == b"moof") {
        return Err(INVALID.into());
    }
    let vm = read_box(
        video,
        vb.iter().find(|b| &b.kind == b"moov").ok_or(INVALID)?,
    )?;
    let am = read_box(
        audio,
        ab.iter().find(|b| &b.kind == b"moov").ok_or(INVALID)?,
    )?;
    let header = read_box(
        video,
        vb.iter().find(|b| &b.kind == b"ftyp").ok_or(INVALID)?,
    )?;
    let mut payload = Vec::new();
    let range = children(&vm)?
        .into_iter()
        .find(|r| kind(&vm[r.clone()], b"mvhd"))
        .ok_or(INVALID)?;
    let mut mvhd = vm[range].to_vec();
    let len = mvhd.len();
    if len < 12 {
        return Err(INVALID.into());
    }
    mvhd[len - 4..].copy_from_slice(&3u32.to_be_bytes());
    payload.extend(mvhd);
    payload.extend(track(&vm, 1, b"vide")?);
    payload.extend(track(&am, 2, b"soun")?);
    let mut defaults = trex(&vm, 1)?;
    defaults.extend(trex(&am, 2)?);
    payload.extend(build(b"mvex", defaults));
    output
        .write_all(&header)
        .map_err(|_| "MV mux write failed")?;
    output
        .write_all(&build(b"moov", payload))
        .map_err(|_| "MV mux write failed")?;
    copy_fragments(video, &vb, output, 1, job)?;
    copy_fragments(audio, &ab, output, 2, job)?;
    output.flush().map_err(|_| "MV mux flush failed")?;
    validate_mp4(output)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn rejects_eof_sized_boxes_before_appending_another_stream() {
        let mut file = tempfile::tempfile().unwrap();
        file.write_all(b"\0\0\0\0mdatpayload").unwrap();
        assert!(boxes(&mut file).is_err());
    }
    #[test]
    fn mux_real_avc_aac_fragments_with_distinct_tracks() {
        let mut video = tempfile::tempfile().unwrap();
        video
            .write_all(include_bytes!(
                "../../../../../test/fixtures/mv/video-fragmented.mp4"
            ))
            .unwrap();
        let mut audio = tempfile::tempfile().unwrap();
        audio
            .write_all(include_bytes!(
                "../../../../../test/fixtures/mv/audio-fragmented.mp4"
            ))
            .unwrap();
        let mut output = tempfile::tempfile().unwrap();
        combine(&mut video, &mut audio, &mut output, &Job::default()).unwrap();
        let infos = boxes(&mut output).unwrap();
        let moov = read_box(
            &mut output,
            infos.iter().find(|b| &b.kind == b"moov").unwrap(),
        )
        .unwrap();
        assert_eq!(
            children(&moov)
                .unwrap()
                .iter()
                .filter(|r| kind(&moov[(*r).clone()], b"trak"))
                .count(),
            2
        );
        if let Ok(path) = std::env::var("BAKA_MV_MUX_PROOF") {
            output.seek(SeekFrom::Start(0)).unwrap();
            std::io::copy(&mut output, &mut File::create(path).unwrap()).unwrap();
        }
    }
}
