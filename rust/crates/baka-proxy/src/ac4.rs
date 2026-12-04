//! Apple AC-4 fallback: bounded original-file reads and a virtual float PCM WAV.
//! Compatibility discovery is lazy; forced primary playback validates its PCM layout.
use super::ac4_packet::{MAX_PCM, PcmDecoder};
use super::*;
use baka_ac4_core::Ac4Decoder;
use baka_ac4_core::ajoc::render::{RenderOptions, SpeakerLayout};
use std::io::{self, Read, Seek, SeekFrom};
use tokio::sync::{OnceCell, mpsc};

const MAX_PACKETS: usize = 1_000_000;
const MAX_PACKET: u64 = super::ac4_packet::MAX_PACKET as u64;

/// Shared playback policy: channel-coded streams retain their layout; dynamic
/// A-JOC objects are rendered to explicit 7.1.4 speaker feeds, never raw signals.
pub fn new_playback_decoder() -> baka_ac4_core::Result<Ac4Decoder> {
    let mut decoder = Ac4Decoder::new()?;
    decoder.set_ajoc_render(Some(RenderOptions::new(SpeakerLayout::Surround714)))?;
    Ok(decoder)
}

type Chunk = io::Result<Bytes>;
#[derive(Clone)]
pub(super) struct Pending {
    ticket: baka_original_io::scope::Ticket,
    total: u64,
    packets: Arc<Vec<(u64, u32)>>,
    timing: Option<Timing>,
    layout: Arc<OnceCell<Layout>>,
}
#[derive(Clone)]
struct Layout {
    rate: u32,
    mask: u64,
    channels: usize,
    samples: usize,
    timeline: Timeline,
    header: Vec<u8>,
    total: u64,
}

#[derive(Clone, Copy)]
struct Timing {
    ticks: u64,
    scale: u32,
    edit: Option<Edit>,
}
#[derive(Clone, Copy)]
struct Edit {
    movie_scale: u32,
    gap: u64,
    duration: u64,
    media_start: u64,
}
#[derive(Clone, Copy, Debug, PartialEq)]
struct Timeline {
    gap: u64,
    start: u64,
    length: u64,
}

fn sample_time(ticks: u64, scale: u32, rate: u32) -> Result<u64> {
    if scale == 0 {
        return Err(invalid());
    }
    // Round boundaries once, using integers even for version-1 edit durations.
    let value = (u128::from(ticks) * u128::from(rate) + u128::from(scale) / 2) / u128::from(scale);
    u64::try_from(value).map_err(|_| invalid())
}

fn timeline(timing: Option<Timing>, samples: u64, rate: u32) -> Result<Timeline> {
    let mut result = Timeline {
        gap: 0,
        start: 0,
        length: samples,
    };
    let Some(timing) = timing else {
        return Ok(result);
    };
    let expected = u128::from(samples) * u128::from(timing.scale);
    let actual = u128::from(timing.ticks) * u128::from(rate);
    if expected.abs_diff(actual) > u128::from(rate) {
        return Err("Variable AC-4 frame timing unsupported".into());
    }
    if let Some(edit) = timing.edit {
        result.gap = sample_time(edit.gap, edit.movie_scale, rate)?;
        result.start = sample_time(edit.media_start, timing.scale, rate)?;
        let end = edit.gap.checked_add(edit.duration).ok_or_else(invalid)?;
        result.length = sample_time(end, edit.movie_scale, rate)? - result.gap;
        let available = samples.checked_sub(result.start).ok_or_else(invalid)?;
        // A movie-timescale duration may round past the final decoded sample.
        // Bound that tolerance to one movie tick; never invent trailing audio.
        let tolerance = u64::from(rate).div_ceil(u64::from(edit.movie_scale));
        if result.length > available.saturating_add(tolerance) {
            return Err("AC-4 edit exceeds media duration".into());
        }
        result.length = result.length.min(available);
        if result.length == 0 {
            return Err("Empty AC-4 media edit".into());
        }
    }
    Ok(result)
}

impl MediaProxy {
    /// Promote only this proxy's AC-4 decoder, validating its layout before the
    /// caller installs playback. Never retain encoded audio as a system retry.
    pub(super) async fn prepare_ac4_primary(
        &self,
        source: Value,
        initial: Option<(Vec<u8>, u64)>,
        required: bool,
    ) -> Result<Value> {
        let owned = source["url"]
            .as_str()
            .and_then(|raw| Url::parse(raw).ok())
            .and_then(|url| self.alac_parent(&url))
            .is_some_and(|session| matches!(&session.decoder, Decoder::Ac4(_)));
        let prepared = if owned {
            source
        } else {
            self.prepare_ac4_discovery(source, initial, !required, true)
                .await?
        };
        let fallback = if owned {
            &prepared
        } else {
            &prepared["compatibilitySource"]
        };
        let session = fallback["url"]
            .as_str()
            .and_then(|raw| Url::parse(raw).ok())
            .and_then(|url| self.alac_parent(&url))
            .filter(|session| matches!(&session.decoder, Decoder::Ac4(_)));
        let Some(session) = session else {
            return if required {
                Err("AC-4 source was not recognized by the native decoder".into())
            } else {
                Ok(prepared)
            };
        };
        let session = materialize(self.shared.clone(), session).await?;
        let Decoder::Ac4(pending) = &session.decoder else {
            unreachable!("validated AC-4 session");
        };
        let layout = pending.layout.get().ok_or("Missing AC-4 PCM layout")?;
        let mut primary = fallback.clone();
        primary
            .as_object_mut()
            .ok_or("Invalid media source")?
            .remove("compatibilitySource");
        primary["playbackDecoder"] = serde_json::json!("baka-ac4-rust");
        primary["audioInfo"] = serde_json::json!({
            "codec":"ac4", "decoder":"baka-ac4-rust", "processing":"decode",
            "pcmBits":32, "sampleRate":layout.rate, "sourceChannels":layout.channels,
            "pcmChannels":layout.channels, "channelMask":layout.mask,
            "outputVerified":false, "layoutEvidence":"decoder-channel-mask",
            "spatialOutput":"unverified"
        });
        Ok(primary)
    }

    pub(super) async fn prepare_ac4(
        &self,
        source: Value,
        initial: Option<(Vec<u8>, u64)>,
    ) -> Result<Value> {
        self.prepare_ac4_discovery(source, initial, false, false)
            .await
    }

    async fn prepare_ac4_discovery(
        &self,
        source: Value,
        initial: Option<(Vec<u8>, u64)>,
        optional: bool,
        native_primary: bool,
    ) -> Result<Value> {
        if source["compatibilitySource"].is_object() {
            return Ok(source);
        }
        let src = Url::parse(source["url"].as_str().ok_or("Missing media URL")?)
            .map_err(|_| "Invalid media URL")?;
        if !matches!(src.scheme(), "http" | "https" | "file") {
            return Ok(source);
        }
        let path = src.path().to_ascii_lowercase();
        if [".m3u8", ".mpd"].iter().any(|ext| path.ends_with(ext))
            || (!native_primary
                && [".flac", ".ogg", ".mp3", ".wav", ".aac"]
                    .iter()
                    .any(|ext| path.ends_with(ext)))
        {
            return Ok(source);
        }
        let headers = source_headers(&source)?;
        let (head, total) = match initial {
            Some(value) => value,
            None => {
                let probe = tokio::time::timeout(
                    Duration::from_secs(5),
                    read_source(&self.shared.client, &src, &headers, 0, 16),
                )
                .await;
                match probe {
                    Ok(Ok(value)) => value,
                    _ if !path.ends_with(".ac4") => return Ok(source),
                    _ => return Err("AC-4 source probe failed".into()),
                }
            }
        };
        let raw = head
            .get(..2)
            .is_some_and(|h| h == [0xac, 0x40] || h == [0xac, 0x41]);
        let (packets, timing) = if raw {
            // Raw sync headers contain lengths, but no total PCM duration. Build
            // the small packet index without decoding or retaining audio data.
            let mut packets = Vec::new();
            let mut offset = 0;
            let mut window = Vec::new();
            let mut window_start = 0;
            while offset < total {
                if packets.len() >= MAX_PACKETS {
                    return Err("AC-4 packet index exceeds limit".into());
                }
                if window.is_empty()
                    || offset < window_start
                    || offset + 7 > window_start + window.len() as u64
                {
                    let (bytes, len) =
                        read_source(&self.shared.client, &src, &headers, offset, 256 * 1024)
                            .await?;
                    if len != total {
                        return Err("AC-4 source changed length".into());
                    }
                    window = bytes;
                    window_start = offset;
                }
                let h = &window[(offset - window_start) as usize..];
                if h.len() < 4 || h[0] != 0xac || ![0x40, 0x41].contains(&h[1]) {
                    return Err("Invalid raw AC-4 frame".into());
                }
                let short = u16::from_be_bytes([h[2], h[3]]);
                let mut size = if short == 0xffff {
                    if h.len() < 7 {
                        return Err("Truncated AC-4 sync header".into());
                    }
                    7 + u32::from_be_bytes([0, h[4], h[5], h[6]]) as u64
                } else {
                    4 + u64::from(short)
                };
                if h[1] == 0x41 {
                    size += 2;
                }
                if !(4..=MAX_PACKET).contains(&size) || offset + size > total {
                    return Err("Invalid AC-4 packet bounds".into());
                }
                packets.push((offset, size as u32));
                offset += size;
            }
            (packets, None)
        } else if head.get(4..8) == Some(b"ftyp") {
            let moov = match find_moov(&self.shared.client, &src, &headers, total).await {
                Ok(moov) => moov,
                Err(_) if optional => return Ok(source),
                Err(error) => return Err(error),
            };
            // Opaque MP4 sources still belong to the platform until an actual
            // audio sample entry identifies AC-4. After that point unsupported
            // tables/edits and decoder failures must remain visible to callers.
            if optional && !has_ac4_track(&moov) {
                return Ok(source);
            }
            let Some(track) = track(&moov, total)? else {
                if optional {
                    return Err("Unsupported AC-4 sample description".into());
                }
                return Ok(source);
            };
            track
        } else {
            return Ok(source);
        };
        if packets.is_empty() {
            return Err("Empty AC-4 track".into());
        }
        let pending = Pending {
            ticket: src
                .to_file_path()
                .ok()
                .map(|path| baka_original_io::scope::ticket(&path))
                .unwrap_or_default(),
            total,
            packets: Arc::new(packets),
            timing,
            layout: Arc::new(OnceCell::new()),
        };
        let parent = self.alac_parent(&src);
        let session = Arc::new(Session {
            src,
            headers,
            decoder: Decoder::Ac4(pending),
            total: 0,
            mime: "audio/wav",
            policy: Mutex::new(None),
        });
        let mut fallback = source.clone();
        fallback
            .as_object_mut()
            .ok_or("Invalid media source")?
            .remove("compatibilitySource");
        fallback["playbackDecoder"] = serde_json::json!("baka-ac4-rust");
        fallback["audioInfo"] = serde_json::json!({"codec":"ac4", "decoder":"baka-ac4-rust",
            "processing":"decode", "pcmBits":32, "outputVerified":false,
            "layoutEvidence":"decoder-channel-mask", "spatialOutput":"unverified"});
        let fallback = register(&self.shared, fallback, session, "wav", parent)?;
        let mut source = source;
        source["compatibilitySource"] = fallback;
        Ok(source)
    }
}

async fn read_source(
    client: &Client,
    src: &Url,
    headers: &HeaderMap,
    offset: u64,
    count: u64,
) -> Result<(Vec<u8>, u64)> {
    if src.scheme() != "file" {
        return fetch(client, src, headers, offset, count, MAX_LAYOUT).await;
    }
    let path = src.to_file_path().map_err(|_| "Invalid local audio URL")?;
    tokio::task::spawn_blocking(move || {
        baka_original_io::with_read(&path, |actual| {
            let mut file = std::fs::File::open(actual)?;
            let total = file.metadata()?.len();
            if total == 0 || total > MAX_MEDIA || offset >= total {
                return Err(io::Error::other("Invalid original audio bounds"));
            }
            file.seek(SeekFrom::Start(offset))?;
            let mut bytes = vec![0; count.min(total - offset) as usize];
            file.read_exact(&mut bytes)?;
            Ok((bytes, total))
        })
        .map_err(|_| "Original audio unavailable".to_owned())
    })
    .await
    .map_err(|_| "Original audio reader failed")?
}

async fn find_moov(client: &Client, src: &Url, headers: &HeaderMap, total: u64) -> Result<Vec<u8>> {
    let mut offset = 0;
    for _ in 0..4096 {
        if offset + 8 > total {
            break;
        }
        let (head, len) = read_source(client, src, headers, offset, 16).await?;
        if len != total || head.len() < 8 {
            return Err("MP4 source changed".into());
        }
        let short = u32::from_be_bytes(head[..4].try_into().unwrap());
        let size = match short {
            0 => total - offset,
            1 if head.len() >= 16 => u64::from_be_bytes(head[8..16].try_into().unwrap()),
            1 => return Err("Truncated extended MP4 box".into()),
            n => u64::from(n),
        };
        if size < if short == 1 { 16 } else { 8 } || size > total - offset {
            return Err("Invalid MP4 box bounds".into());
        }
        if &head[4..8] == b"moov" {
            if size > MAX_LAYOUT {
                return Err("MP4 metadata exceeds limit".into());
            }
            return Ok(read_source(client, src, headers, offset, size).await?.0);
        }
        offset += size;
    }
    Err("MP4 moov missing or fragmented input unsupported".into())
}

fn invalid() -> String {
    "Invalid or unsupported AC-4 MP4 sample table".into()
}
fn u32_at(data: &[u8], offset: usize) -> Result<u32> {
    Ok(u32::from_be_bytes(
        data.get(offset..offset + 4)
            .ok_or_else(invalid)?
            .try_into()
            .unwrap(),
    ))
}
fn children(data: &[u8]) -> Result<Vec<(&[u8], &[u8])>> {
    let mut out = Vec::new();
    let mut rest = data;
    while let Some(node) = next_box(&mut rest)? {
        if out.len() >= MAX_PACKETS {
            return Err(invalid());
        }
        out.push(node);
    }
    Ok(out)
}

fn next_box<'a>(rest: &mut &'a [u8]) -> Result<Option<(&'a [u8], &'a [u8])>> {
    let data = *rest;
    if data.is_empty() {
        return Ok(None);
    }
    let short = u32_at(data, 0)?;
    let (size, header) = match short {
        0 => (data.len(), 8),
        1 => {
            let raw = data.get(8..16).ok_or_else(invalid)?;
            (
                usize::try_from(u64::from_be_bytes(raw.try_into().unwrap()))
                    .map_err(|_| invalid())?,
                16,
            )
        }
        n => (n as usize, 8),
    };
    if size < header || size > data.len() {
        return Err(invalid());
    }
    *rest = &data[size..];
    Ok(Some((&data[4..8], &data[header..size])))
}

// Classification reads only bounded box structure, without requiring sample
// tables to be valid. In particular, a corrupt later stsz must not hide AC-4.
fn located_child<'a>(mut data: &'a [u8], name: &[u8]) -> Option<&'a [u8]> {
    for _ in 0..MAX_PACKETS {
        let (kind, bytes) = next_box(&mut data).ok()??;
        if kind == name {
            return Some(bytes);
        }
    }
    None
}

fn has_ac4_track(moov: &[u8]) -> bool {
    let Some(mut root) = located_child(moov, b"moov") else {
        return false;
    };
    for _ in 0..MAX_PACKETS {
        let Ok(Some((kind, trak))) = next_box(&mut root) else {
            return false;
        };
        if kind != b"trak" {
            continue;
        }
        let entry = || {
            let mdia = located_child(trak, b"mdia")?;
            if located_child(mdia, b"hdlr")?.get(8..12) != Some(b"soun") {
                return None;
            }
            let minf = located_child(mdia, b"minf")?;
            let stbl = located_child(minf, b"stbl")?;
            let stsd = located_child(stbl, b"stsd")?;
            let count = u32_at(stsd, 4).ok()? as usize;
            if count == 0 || count > MAX_PACKETS {
                return None;
            }
            let mut entries = stsd.get(8..)?;
            for _ in 0..count {
                let (kind, _) = next_box(&mut entries).ok()??;
                if kind == b"ac-4" {
                    return Some(());
                }
            }
            None
        };
        if entry().is_some() {
            return true;
        }
    }
    false
}
fn child<'a>(data: &'a [u8], name: &[u8]) -> Result<&'a [u8]> {
    children(data)?
        .into_iter()
        .find(|(kind, _)| *kind == name)
        .map(|(_, b)| b)
        .ok_or_else(invalid)
}
fn entries(data: &[u8], width: usize) -> Result<usize> {
    let count = u32_at(data, 4)? as usize;
    if count > MAX_PACKETS
        || count
            .checked_mul(width)
            .and_then(|n| n.checked_add(8))
            .is_none_or(|n| n != data.len())
    {
        return Err(invalid());
    }
    Ok(count)
}
fn edits(trak: &[u8], root: &[u8]) -> Result<Option<Edit>> {
    let boxes = children(trak)?;
    let Some((_, edts)) = boxes.iter().find(|(kind, _)| *kind == b"edts") else {
        return Ok(None);
    };
    let data = child(edts, b"elst")?;
    let version = *data.first().ok_or_else(invalid)?;
    let width = match version {
        0 => 12,
        1 => 20,
        _ => return Err(invalid()),
    };
    let count = entries(data, width)?;
    if !(1..=2).contains(&count) {
        return Err("AC-4 edit sequence unsupported".into());
    }
    let mvhd = child(root, b"mvhd")?;
    let scale_offset = match mvhd.first() {
        Some(0) => 12,
        Some(1) => 20,
        _ => return Err(invalid()),
    };
    let movie_scale = u32_at(mvhd, scale_offset)?;
    if movie_scale == 0 {
        return Err(invalid());
    }
    let mut gap = 0;
    for i in 0..count {
        let offset = 8 + i * width;
        let (duration, media_time, rate) = if version == 0 {
            (
                u64::from(u32_at(data, offset)?),
                i64::from(u32_at(data, offset + 4)? as i32),
                u32_at(data, offset + 8)?,
            )
        } else {
            (
                u64::from_be_bytes(data[offset..offset + 8].try_into().unwrap()),
                i64::from_be_bytes(data[offset + 8..offset + 16].try_into().unwrap()),
                u32_at(data, offset + 16)?,
            )
        };
        if duration == 0 || rate != 0x10000 {
            return Err(invalid());
        }
        if count == 2 && i == 0 && media_time == -1 {
            gap = duration;
        } else if i == count - 1 && media_time >= 0 {
            return Ok(Some(Edit {
                movie_scale,
                gap,
                duration,
                media_start: media_time as u64,
            }));
        } else {
            return Err("AC-4 edit sequence unsupported".into());
        }
    }
    Err(invalid())
}

type TrackIndex = (Vec<(u64, u32)>, Option<Timing>);
fn track(moov: &[u8], total: u64) -> Result<Option<TrackIndex>> {
    let root = child(moov, b"moov")?;
    for (kind, trak) in children(root)? {
        if kind != b"trak" {
            continue;
        }
        let mdia = child(trak, b"mdia")?;
        let hdlr = child(mdia, b"hdlr")?;
        if hdlr.get(8..12) != Some(b"soun") {
            continue;
        }
        let stbl = child(child(mdia, b"minf")?, b"stbl")?;
        let stsd = child(stbl, b"stsd")?;
        if u32_at(stsd, 4)? != 1 || stsd.get(12..16) != Some(b"ac-4") {
            continue;
        }
        let edit = edits(trak, root)?;
        let stsz = child(stbl, b"stsz")?;
        let fixed = u32_at(stsz, 4)?;
        let count = u32_at(stsz, 8)? as usize;
        if count == 0 || count > MAX_PACKETS || (fixed == 0 && stsz.len() != 12 + count * 4) {
            return Err(invalid());
        }
        let mut sizes = Vec::with_capacity(count);
        for i in 0..count {
            let size = if fixed == 0 {
                u32_at(stsz, 12 + 4 * i)?
            } else {
                fixed
            };
            if size == 0 || u64::from(size) > MAX_PACKET {
                return Err(invalid());
            }
            sizes.push(size);
        }
        let stsc = child(stbl, b"stsc")?;
        let runs = entries(stsc, 12)?;
        if runs == 0 || u32_at(stsc, 8)? != 1 {
            return Err(invalid());
        }
        let mut mapping = Vec::with_capacity(runs);
        for i in 0..runs {
            let first = u32_at(stsc, 8 + 12 * i)?;
            let samples = u32_at(stsc, 12 + 12 * i)?;
            if samples == 0
                || samples as usize > count
                || u32_at(stsc, 16 + 12 * i)? != 1
                || mapping.last().is_some_and(|&(prev, _)| prev >= first)
            {
                return Err(invalid());
            }
            mapping.push((first, samples));
        }
        let (offsets, width) = match child(stbl, b"stco") {
            Ok(b) => (b, 4),
            Err(_) => (child(stbl, b"co64")?, 8),
        };
        let chunks = entries(offsets, width)?;
        let mut packets = Vec::with_capacity(count);
        let mut run = 0;
        for i in 0..chunks {
            while run + 1 < runs && mapping[run + 1].0 <= i as u32 + 1 {
                run += 1;
            }
            let o = 8 + i * width;
            let mut offset = if width == 4 {
                u64::from(u32_at(offsets, o)?)
            } else {
                u64::from_be_bytes(offsets[o..o + 8].try_into().unwrap())
            };
            for _ in 0..mapping[run].1 {
                let size = *sizes.get(packets.len()).ok_or_else(invalid)?;
                if offset
                    .checked_add(u64::from(size))
                    .is_none_or(|end| end > total)
                {
                    return Err(invalid());
                }
                packets.push((offset, size));
                offset += u64::from(size);
            }
        }
        if packets.len() != count {
            return Err(invalid());
        }
        let stts = child(stbl, b"stts")?;
        let timing_entries = entries(stts, 8)?;
        let mut ticks = 0u64;
        let mut frames = 0u64;
        let fixed_delta = u32_at(stts, 12)?;
        for i in 0..timing_entries {
            let n = u64::from(u32_at(stts, 8 + 8 * i)?);
            let delta = u64::from(u32_at(stts, 12 + 8 * i)?);
            if delta != u64::from(fixed_delta) || delta == 0 {
                return Err("Variable AC-4 MP4 timing unsupported".into());
            }
            frames = frames.checked_add(n).ok_or_else(invalid)?;
            ticks = ticks
                .checked_add(n.checked_mul(delta).ok_or_else(invalid)?)
                .ok_or_else(invalid)?;
        }
        if frames != count as u64 {
            return Err(invalid());
        }
        let mdhd = child(mdia, b"mdhd")?;
        let scale = u32_at(mdhd, if mdhd.first() == Some(&1) { 20 } else { 12 })?;
        if scale == 0 {
            return Err(invalid());
        }
        return Ok(Some((packets, Some(Timing { ticks, scale, edit }))));
    }
    Ok(None)
}

pub(super) async fn materialize(
    shared: Arc<Shared>,
    session: Arc<Session>,
) -> Result<Arc<Session>> {
    let Decoder::Ac4(pending) = &session.decoder else {
        return Ok(session);
    };
    let _scope = pending
        .ticket
        .acquire()
        .map_err(|_| "Original directory unavailable")?;
    let admission = session.admission()?;
    let prepare = async {
        pending
            .layout
            .get_or_try_init(|| async {
                let (offset, size) = pending.packets[0];
                let client = session.client(&shared.client);
                let (packet, total) = read_source(
                    &client,
                    &session.src,
                    &session.headers,
                    offset,
                    u64::from(size),
                )
                .await?;
                if total != pending.total {
                    return Err("AC-4 source changed length".to_owned());
                }
                let count = pending.packets.len() as u64;
                let timing = pending.timing;
                let permit = shared
                    .flac_workers
                    .clone()
                    .try_acquire_owned()
                    .map_err(|_| "PCM workers busy".to_owned())?;
                tokio::task::spawn_blocking(move || {
                    let _permit = permit;
                    let mut decoder = PcmDecoder::new()?;
                    let size = decoder.decode(&packet, &mut vec![0; MAX_PCM], false)?;
                    if size == 0 {
                        return Err("AC-4 requires an initial iframe".into());
                    }
                    let channels = decoder.channels;
                    let rate = decoder.rate;
                    let mask = decoder.channel_mask;
                    let frame_samples = size / (channels * 4);
                    if mask > u64::from(u32::MAX) || frame_samples == 0 {
                        return Err("Unsupported AC-4 PCM layout".into());
                    }
                    let samples = count
                        .checked_mul(frame_samples as u64)
                        .ok_or("PCM length overflow")?;
                    let timeline = timeline(timing, samples, rate)?;
                    let output_samples = timeline
                        .gap
                        .checked_add(timeline.length)
                        .ok_or("PCM length overflow")?;
                    let bytes = output_samples
                        .checked_mul(channels as u64 * 4)
                        .filter(|n| *n <= u64::from(u32::MAX) - 72)
                        .ok_or("AC-4 PCM exceeds RIFF limit")?;
                    // WAVEFORMATEXTENSIBLE preserves speaker positions and float PCM.
                    let mut h = Vec::new();
                    h.extend_from_slice(b"RIFF");
                    h.extend_from_slice(&(bytes as u32 + 72).to_le_bytes());
                    h.extend_from_slice(b"WAVEfmt ");
                    h.extend_from_slice(&40u32.to_le_bytes());
                    h.extend_from_slice(&0xfffeu16.to_le_bytes());
                    h.extend_from_slice(&(channels as u16).to_le_bytes());
                    h.extend_from_slice(&rate.to_le_bytes());
                    h.extend_from_slice(&(rate * channels as u32 * 4).to_le_bytes());
                    h.extend_from_slice(&(channels as u16 * 4).to_le_bytes());
                    h.extend_from_slice(&32u16.to_le_bytes());
                    h.extend_from_slice(&22u16.to_le_bytes());
                    h.extend_from_slice(&32u16.to_le_bytes());
                    h.extend_from_slice(&(mask as u32).to_le_bytes());
                    h.extend_from_slice(&[
                        3, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71,
                    ]);
                    h.extend_from_slice(b"fact");
                    h.extend_from_slice(&4u32.to_le_bytes());
                    h.extend_from_slice(&(output_samples as u32).to_le_bytes());
                    h.extend_from_slice(b"data");
                    h.extend_from_slice(&(bytes as u32).to_le_bytes());
                    Ok(Layout {
                        rate,
                        mask,
                        channels,
                        samples: frame_samples,
                        timeline,
                        total: h.len() as u64 + bytes,
                        header: h,
                    })
                })
                .await
                .map_err(|_| "AC-4 probe worker failed".to_owned())?
            })
            .await
    };
    let layout = match admission {
        Some(request) => request.run(prepare).await?,
        None => prepare.await?,
    };
    let policy = session
        .policy
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clone();
    Ok(Arc::new(Session {
        src: session.src.clone(),
        headers: session.headers.clone(),
        decoder: Decoder::Ac4(pending.clone()),
        total: layout.total,
        mime: "audio/wav",
        policy: Mutex::new(policy),
    }))
}

pub(super) async fn stream(
    shared: Arc<Shared>,
    session: Arc<Session>,
    pending: Pending,
    start: u64,
    end: u64,
) -> Result<Body> {
    let layout = pending.layout.get().ok_or("AC-4 layout not ready")?.clone();
    let h = layout.header.len() as u64;
    if end < h {
        return Ok(Body::from(
            layout.header[start as usize..=end as usize].to_vec(),
        ));
    }
    let scope = pending
        .ticket
        .acquire()
        .map_err(|_| "Original directory unavailable")?;
    let permit = shared
        .flac_workers
        .clone()
        .try_acquire_owned()
        .map_err(|_| "PCM workers busy")?;
    let (sender, mut receiver) = mpsc::channel::<Chunk>(2);
    let runtime = tokio::runtime::Handle::current();
    tokio::task::spawn_blocking(move || {
        let _permit = permit;
        let _scope = scope;
        let result = (|| -> io::Result<()> {
            if session.src.scheme() == "file" {
                let path = session
                    .src
                    .to_file_path()
                    .map_err(|_| io::Error::other("Invalid original file URL"))?;
                let cancelled = sender.clone();
                baka_original_io::with_read_cancellable(
                    &path,
                    move || cancelled.is_closed(),
                    |actual| {
                        let mut reader = std::fs::File::open(actual)?;
                        decode(&mut reader, &pending, &layout, start, end, &sender)
                    },
                )
            } else {
                let mut reader = flac::RemoteReader::new(
                    shared,
                    session,
                    runtime,
                    sender.clone(),
                    pending.total,
                );
                decode(&mut reader, &pending, &layout, start, end, &sender)
            }
        })();
        if let Err(error) = result {
            let _ = sender.blocking_send(Err(error));
        }
    });
    Ok(Body::from_stream(
        async_stream::stream! {while let Some(chunk)=receiver.recv().await {yield chunk;}},
    ))
}
trait ReadSeek: Read + Seek {}
impl<T: Read + Seek> ReadSeek for T {}
fn decode(
    reader: &mut dyn ReadSeek,
    pending: &Pending,
    layout: &Layout,
    start: u64,
    end: u64,
    sender: &mpsc::Sender<Chunk>,
) -> io::Result<()> {
    let send = |data: Vec<u8>| {
        sender
            .blocking_send(Ok(Bytes::from(data)))
            .map_err(|_| io::Error::other("AC-4 request cancelled"))
    };
    let h = layout.header.len() as u64;
    if start < h {
        send(layout.header[start as usize..(end + 1).min(h) as usize].to_vec())?;
    }
    let align = layout.channels as u64 * 4;
    let silence_end = h + layout.timeline.gap * align;
    let mut position = start.max(h);
    // Large empty edits are generated in bounded chunks, without reading media.
    while position < silence_end && position <= end {
        let count = (silence_end.min(end + 1) - position).min(64 * 1024);
        send(vec![0; count as usize])?;
        position += count;
    }
    if position > end {
        return Ok(());
    }
    let mut decoder = PcmDecoder::new().map_err(io::Error::other)?;
    let mut pcm = vec![0; MAX_PCM];
    let mut packet = Vec::new();
    let mut source_sample = 0;
    let media_end = layout.timeline.start + layout.timeline.length;
    // Replaying from the initial iframe preserves every QMF/overlap history,
    // including samples removed by an edit. Each Range owns fresh state.
    for &(offset, size) in pending.packets.iter() {
        if sender.is_closed() {
            return Err(io::Error::other("AC-4 request cancelled"));
        }
        reader.seek(SeekFrom::Start(offset))?;
        packet.resize(size as usize, 0);
        reader.read_exact(&mut packet)?;
        let size = decoder
            .decode(&packet, &mut pcm, false)
            .map_err(io::Error::other)?;
        if size == 0 {
            return Err(io::Error::other("Missing AC-4 iframe"));
        }
        if decoder.rate != layout.rate
            || decoder.channel_mask != layout.mask
            || size / (decoder.channels * 4) != layout.samples
        {
            return Err(io::Error::other("AC-4 output layout changed"));
        }
        let next = source_sample + layout.samples as u64;
        let first = source_sample.max(layout.timeline.start);
        let last = next.min(media_end);
        if last > first {
            let output_start = silence_end + (first - layout.timeline.start) * align;
            let output_end = silence_end + (last - layout.timeline.start) * align;
            if output_end > start && output_start <= end {
                let first_byte = ((first - source_sample) * align) as usize;
                let last_byte = ((last - source_sample) * align) as usize;
                let bytes = &pcm[first_byte..last_byte];
                let a = start.saturating_sub(output_start) as usize;
                let b = (end + 1).min(output_end).saturating_sub(output_start) as usize;
                if b > a {
                    send(bytes[a..b].to_vec())?;
                }
            }
            position = output_end;
            if position > end {
                return Ok(());
            }
        }
        source_sample = next;
        if source_sample >= media_end {
            break;
        }
    }
    if position <= end {
        return Err(io::Error::other("Truncated AC-4 PCM"));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::{extract::State, routing::get};
    use serde_json::json;
    use std::{
        future::Future,
        path::PathBuf,
        sync::atomic::{AtomicUsize, Ordering},
    };

    const RAW: &[u8] = include_bytes!("../../baka-ac4-core/tests/fixtures/p83_iframe_plus5.ac4");
    fn run(future: impl Future<Output = ()> + Send + 'static) {
        // Upstream's unoptimized parser has large temporaries; production ships
        // Release Rust. Also make the default debug test invocation safe.
        std::thread::Builder::new()
            .stack_size(64 * 1024 * 1024)
            .spawn(move || {
                tokio::runtime::Builder::new_multi_thread()
                    .worker_threads(2)
                    .thread_stack_size(64 * 1024 * 1024)
                    .enable_all()
                    .build()
                    .unwrap()
                    .block_on(future);
            })
            .unwrap()
            .join()
            .unwrap();
    }
    struct Original(PathBuf);
    impl Original {
        fn new(bytes: &[u8], ext: &str) -> Self {
            let mut nonce = [0; 16];
            getrandom::fill(&mut nonce).unwrap();
            let path = std::env::temp_dir().join(format!("baka-ac4-{}.{ext}", hex::encode(nonce)));
            std::fs::write(&path, bytes).unwrap();
            Self(path)
        }
        fn url(&self) -> String {
            Url::from_file_path(&self.0).unwrap().to_string()
        }
    }
    impl Drop for Original {
        fn drop(&mut self) {
            let _ = std::fs::remove_file(&self.0);
        }
    }
    fn packets() -> Vec<&'static [u8]> {
        let mut data = RAW;
        let mut packets = Vec::new();
        while !data.is_empty() {
            let len = 4
                + u16::from_be_bytes([data[2], data[3]]) as usize
                + usize::from(data[1] == 0x41) * 2;
            packets.push(&data[..len]);
            data = &data[len..];
        }
        packets
    }
    fn reference() -> (u32, usize, Vec<u8>) {
        let mut decoder = Ac4Decoder::new().unwrap();
        let mut output = Vec::new();
        let mut rate = 0;
        let mut n = 0;
        for packet in packets() {
            let frame = decoder.decode_frame(packet).unwrap().unwrap();
            rate = frame.sample_rate;
            n = frame.nb_samples;
            for i in 0..frame.nb_samples {
                for ch in &frame.data {
                    output.extend_from_slice(&ch[i].to_le_bytes());
                }
            }
        }
        (rate, n, output)
    }
    fn bx(kind: &[u8], bytes: Vec<u8>) -> Vec<u8> {
        let mut out = ((bytes.len() + 8) as u32).to_be_bytes().to_vec();
        out.extend_from_slice(kind);
        out.extend(bytes);
        out
    }
    fn words(values: &[u32]) -> Vec<u8> {
        values.iter().flat_map(|n| n.to_be_bytes()).collect()
    }
    fn mp4() -> Vec<u8> {
        mp4_with_edits(None, 0)
    }

    #[test]
    fn ios_pro_discovers_ac4_despite_aac_filename() {
        run(async {
            let proxy = MediaProxy::start().await.unwrap();
            let reference = Original::new(RAW, "ac4");
            let baseline = proxy
                .prepare_ios_playback(json!({"url":reference.url(),"codec":"ac4"}))
                .await
                .unwrap();
            let expected = client()
                .get(baseline["url"].as_str().unwrap())
                .send()
                .await
                .unwrap()
                .bytes()
                .await
                .unwrap();
            for bytes in [RAW.to_vec(), mp4()] {
                let file = Original::new(&bytes, "aac");
                let prepared = proxy
                    .prepare_ios_playback(json!({"url":file.url(),"quality":"atmos_pro"}))
                    .await
                    .unwrap();
                assert_eq!(prepared["playbackDecoder"], "baka-ac4-rust");
                assert_eq!(prepared["quality"], "atmos_pro");
                assert!(prepared.get("compatibilitySource").is_none());
                let wave = client()
                    .get(prepared["url"].as_str().unwrap())
                    .send()
                    .await
                    .unwrap()
                    .bytes()
                    .await
                    .unwrap();
                assert_eq!(wave, expected);
            }
        });
    }
    fn mp4_with_edits(edit: Option<Vec<u8>>, movie_scale: u32) -> Vec<u8> {
        let (rate, n, _) = reference();
        let count = packets().len() as u32;
        let ftyp = bx(b"ftyp", b"isom\0\0\0\0isom".to_vec());
        let mdat = bx(b"mdat", RAW.to_vec());
        let mut entry = vec![0; 36];
        entry[..4].copy_from_slice(&36u32.to_be_bytes());
        entry[4..8].copy_from_slice(b"ac-4");
        let mut stsd = words(&[0, 1]);
        stsd.extend(entry);
        let mut stsz = words(&[0, 0, count]);
        for p in packets() {
            stsz.extend_from_slice(&(p.len() as u32).to_be_bytes());
        }
        let stbl = bx(
            b"stbl",
            [
                bx(b"stsd", stsd),
                bx(b"stsz", stsz),
                bx(b"stsc", words(&[0, 1, 1, count, 1])),
                bx(b"stco", words(&[0, 1, ftyp.len() as u32 + 8])),
                bx(b"stts", words(&[0, 1, count, n as u32])),
            ]
            .concat(),
        );
        let mut hdlr = vec![0; 12];
        hdlr[8..12].copy_from_slice(b"soun");
        let mdia = bx(
            b"mdia",
            [
                bx(b"hdlr", hdlr),
                bx(b"mdhd", words(&[0, 0, 0, rate, count * n as u32, 0])),
                bx(b"minf", stbl),
            ]
            .concat(),
        );
        let (movie, track) = match edit {
            Some(edit) => (
                bx(b"mvhd", words(&[0, 0, 0, movie_scale])),
                [bx(b"edts", bx(b"elst", edit)), mdia].concat(),
            ),
            None => (Vec::new(), mdia),
        };
        [
            ftyp,
            mdat,
            bx(b"moov", [movie, bx(b"trak", track)].concat()),
        ]
        .concat()
    }
    fn edit_list(version: u8, edits: &[(u64, i64, u32)]) -> Vec<u8> {
        let mut out = words(&[u32::from(version) << 24, edits.len() as u32]);
        for &(duration, media, rate) in edits {
            if version == 0 {
                out.extend(words(&[duration as u32, media as u32, rate]));
            } else {
                out.extend_from_slice(&duration.to_be_bytes());
                out.extend_from_slice(&media.to_be_bytes());
                out.extend_from_slice(&rate.to_be_bytes());
            }
        }
        out
    }
    fn client() -> Client {
        baka_plugin_host::http_client_builder()
            .no_proxy()
            .timeout(Duration::from_secs(20))
            .build()
            .unwrap()
    }
    async fn exercise(proxy: &MediaProxy, source: Value) {
        let (_, _, expected) = reference();
        exercise_pcm(proxy, source, &expected, &[]).await;
    }
    async fn exercise_primary(proxy: &MediaProxy, source: Value, expected: &[u8]) -> Value {
        let prepared = proxy.prepare_ac4_primary(source, None, true).await.unwrap();
        assert_eq!(prepared["playbackDecoder"], "baka-ac4-rust");
        assert!(prepared.get("compatibilitySource").is_none());
        assert_eq!(prepared["audioInfo"]["pcmBits"], 32);
        assert_eq!(
            proxy
                .prepare_ac4_primary(prepared.clone(), None, true)
                .await
                .unwrap(),
            prepared
        );
        let mut stale_metadata = prepared.clone();
        stale_metadata["audioInfo"] = json!("stale metadata");
        stale_metadata["playbackDecoder"] = json!("platform");
        assert_eq!(
            proxy
                .prepare_ac4_primary(stale_metadata, None, true)
                .await
                .unwrap(),
            prepared
        );
        let url = prepared["url"].as_str().unwrap();
        let client = client();
        let response = client.head(url).send().await.unwrap();
        assert_eq!(response.status(), StatusCode::OK);
        let total = response.headers()["content-length"]
            .to_str()
            .unwrap()
            .parse::<usize>()
            .unwrap();
        let wave = client.get(url).send().await.unwrap().bytes().await.unwrap();
        assert_eq!(wave.len(), total);
        assert_eq!(&wave[80..], expected);
        assert_eq!(
            prepared["audioInfo"]["sampleRate"],
            u32::from_le_bytes(wave[24..28].try_into().unwrap())
        );
        assert_eq!(
            prepared["audioInfo"]["pcmChannels"],
            u16::from_le_bytes(wave[22..24].try_into().unwrap())
        );
        for (start, end) in [
            (0, 0),
            (70, 90),
            (81, 510),
            (total - 17, total - 1),
            (7, 19),
        ] {
            let response = client
                .get(url)
                .header("range", format!("bytes={start}-{end}"))
                .send()
                .await
                .unwrap();
            assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
            assert_eq!(response.bytes().await.unwrap().as_ref(), &wave[start..=end]);
        }
        prepared
    }

    #[test]
    fn forced_primary_local_raw_and_mp4_validate_layout_and_pcm_ranges() {
        run(async {
            let proxy = MediaProxy::start().await.unwrap();
            let (_, _, expected) = reference();
            for (bytes, ext) in [(RAW.to_vec(), "ac4"), (mp4(), "m4a")] {
                let original = Original::new(&bytes, ext);
                exercise_primary(&proxy, json!({"url": original.url()}), &expected).await;
                assert_eq!(std::fs::read(&original.0).unwrap(), bytes);
            }
        });
    }

    #[test]
    fn shared_packet_adapter_matches_original_core_and_proxy_pcm_ranges() {
        run(async {
            let mut decoder = PcmDecoder::new().unwrap();
            let mut output = vec![0; MAX_PCM];
            let mut expected = Vec::new();
            let mut first = Vec::new();
            for (index, packet) in packets().iter().enumerate() {
                let size = decoder.decode(packet, &mut output, false).unwrap();
                assert!(size > 0 && size <= MAX_PCM);
                expected.extend_from_slice(&output[..size]);
                if index == 0 {
                    first.extend_from_slice(&output[..size]);
                }
            }
            let (rate, _, original_core) = reference();
            assert_eq!(expected, original_core);
            assert_eq!(decoder.rate, rate);
            assert_eq!(
                decoder.android_channel_mask().unwrap(),
                (decoder.channel_mask as u32) << 2
            );
            decoder.reset();
            assert_eq!(
                (decoder.rate, decoder.channels, decoder.channel_mask),
                (0, 0, 0)
            );
            let size = decoder.decode(packets()[0], &mut output, false).unwrap();
            assert_eq!(output[..size], first);
            let proxy = MediaProxy::start().await.unwrap();
            for (bytes, ext) in [(RAW.to_vec(), "ac4"), (mp4(), "m4a")] {
                let original = Original::new(&bytes, ext);
                exercise_pcm(&proxy, json!({"url":original.url()}), &expected, &[]).await;
                exercise_primary(&proxy, json!({"url":original.url()}), &expected).await;
            }
        });
    }

    #[test]
    fn forced_primary_rejects_unrecognized_and_undecodable_sources() {
        run(async {
            let proxy = MediaProxy::start().await.unwrap();
            let file = Original::new(b"ordinary non-AC4 audio", "wav");
            let source = json!({"url":file.url()});
            assert_eq!(
                proxy
                    .prepare_ac4_primary(source.clone(), None, false)
                    .await
                    .unwrap(),
                source
            );
            assert!(proxy.prepare_ac4_primary(source, None, true).await.is_err());
            let file = Original::new(&[0xac, 0x40, 0, 4, 0, 0, 0, 0], "ac4");
            for required in [false, true] {
                assert!(
                    proxy
                        .prepare_ac4_primary(json!({"url":file.url()}), None, required)
                        .await
                        .is_err()
                );
            }
            let file = Original::new(RAW, "ac4");
            let spoofed = json!({"url":file.url(), "compatibilitySource": {
                "url":"http://127.0.0.1:1/stream/fake.wav", "playbackDecoder":"baka-ac4-rust"
            }});
            assert!(
                proxy
                    .prepare_ac4_primary(spoofed, None, true)
                    .await
                    .is_err()
            );
        });
    }

    #[test]
    fn optional_primary_preserves_unknown_mp4_but_rejects_identified_ac4_errors() {
        run(async {
            let proxy = MediaProxy::start().await.unwrap();
            let mut unsupported = mp4();
            let stsd = unsupported
                .windows(4)
                .position(|bytes| bytes == b"stsd")
                .unwrap();
            unsupported[stsd + 8..stsd + 12].copy_from_slice(&2u32.to_be_bytes());
            let file = Original::new(&unsupported, "m4a");
            assert!(
                proxy
                    .prepare_ac4_primary(json!({"url":file.url()}), None, false)
                    .await
                    .is_err()
            );
            for corrupt_bounds in [false, true] {
                let mut recognized = mp4();
                let stsz = recognized
                    .windows(4)
                    .position(|bytes| bytes == b"stsz")
                    .unwrap();
                let offset = if corrupt_bounds { stsz - 4 } else { stsz + 12 };
                recognized[offset..offset + 4].copy_from_slice(&u32::MAX.to_be_bytes());
                let file = Original::new(&recognized, "m4a");
                let source = json!({"url":file.url()});
                assert!(
                    proxy
                        .prepare_ac4_primary(source, None, false)
                        .await
                        .is_err()
                );

                let entry = recognized
                    .windows(4)
                    .position(|bytes| bytes == b"ac-4")
                    .unwrap();
                recognized[entry..entry + 4].copy_from_slice(b"mp4a");
                let file = Original::new(&recognized, "m4a");
                let source = json!({"url":file.url()});
                assert_eq!(
                    proxy
                        .prepare_ac4_primary(source.clone(), None, false)
                        .await
                        .unwrap(),
                    source
                );
            }

            let ftyp = bx(b"ftyp", b"isom\0\0\0\0isom".to_vec());
            let malformed = [
                ftyp.clone(),
                bx(b"moov", b"ac-4 malformed unrelated metadata".to_vec()),
            ]
            .concat();
            let file = Original::new(&malformed, "m4a");
            let source = json!({"url":file.url()});
            assert_eq!(
                proxy
                    .prepare_ac4_primary(source.clone(), None, false)
                    .await
                    .unwrap(),
                source
            );

            // The initial ftyp probe succeeded, but metadata became unavailable
            // before discovery could identify any codec.
            let file = Original::new(&ftyp, "m4a");
            let source = json!({"url":file.url()});
            std::fs::remove_file(&file.0).unwrap();
            assert_eq!(
                proxy
                    .prepare_ac4_primary(source.clone(), Some((ftyp.clone(), 100)), false)
                    .await
                    .unwrap(),
                source
            );
            assert!(
                proxy
                    .prepare_ac4_primary(source.clone(), Some((vec![0xac, 0x40], 100)), false)
                    .await
                    .is_err()
            );
            assert!(
                proxy
                    .prepare_ac4_primary(source, Some((ftyp.clone(), 100)), true)
                    .await
                    .is_err()
            );

            // An otherwise opaque MP4 may exceed the AC-4 metadata budget;
            // platform playback must still receive the original source.
            let moov_size = MAX_LAYOUT + 1;
            let mut oversized = ftyp;
            oversized.extend_from_slice(&(moov_size as u32).to_be_bytes());
            oversized.extend_from_slice(b"moov");
            let file = Original::new(&oversized, "m4a");
            std::fs::OpenOptions::new()
                .write(true)
                .open(&file.0)
                .unwrap()
                .set_len((oversized.len() - 8) as u64 + moov_size)
                .unwrap();
            let source = json!({"url":file.url()});
            assert_eq!(
                proxy
                    .prepare_ac4_primary(source.clone(), None, false)
                    .await
                    .unwrap(),
                source
            );
        });
    }
    async fn exercise_pcm(
        proxy: &MediaProxy,
        source: Value,
        expected: &[u8],
        boundaries: &[usize],
    ) {
        let original = source["url"].clone();
        let prepared = proxy.prepare_apple_playback(source).await.unwrap();
        assert_eq!(prepared["url"], original);
        let url = prepared["compatibilitySource"]["url"].as_str().unwrap();
        assert_eq!(
            prepared["compatibilitySource"]["audioInfo"]["decoder"],
            "baka-ac4-rust"
        );
        assert!(
            proxy
                .shared
                .sessions
                .lock()
                .unwrap()
                .values()
                .any(|entry| matches!(&entry.session.decoder,
            Decoder::Ac4(p) if p.layout.get().is_none()))
        );
        let client = client();
        let head = client.head(url).send().await.unwrap();
        assert_eq!(head.status(), StatusCode::OK);
        assert_eq!(head.headers()["accept-ranges"], "bytes");
        let total = head.headers()["content-length"]
            .to_str()
            .unwrap()
            .parse::<usize>()
            .unwrap();
        let wave = client.get(url).send().await.unwrap().bytes().await.unwrap();
        assert_eq!(wave.len(), total);
        assert_eq!(&wave[..4], b"RIFF");
        assert_eq!(&wave[72..76], b"data");
        assert_eq!(&wave[80..], expected);
        assert_eq!(
            u32::from_le_bytes(wave[76..80].try_into().unwrap()) as usize,
            expected.len()
        );
        let channels = u16::from_le_bytes(wave[22..24].try_into().unwrap()) as usize;
        let mask = u32::from_le_bytes(wave[40..44].try_into().unwrap());
        assert_eq!(mask.count_ones() as usize, channels);
        if channels == 12 {
            assert_eq!(mask, 0x2d63f);
        }
        assert_eq!(
            u32::from_le_bytes(wave[68..72].try_into().unwrap()) as usize,
            expected.len() / (channels * 4)
        );
        // Byte-accurate forward, backwards, sub-sample, header, cross-boundary
        // and EOF reads must reproduce the same continuous decode history.
        for (start, end) in [
            (0, 0),
            (70, 90),
            (14001, 19008),
            (81, 510),
            (total - 17, total - 1),
            (7, 19),
        ]
        .into_iter()
        .chain(boundaries.iter().map(|&b| (b.saturating_sub(5), b + 9)))
        {
            let response = client
                .get(url)
                .header("range", format!("bytes={start}-{end}"))
                .send()
                .await
                .unwrap();
            assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
            assert_eq!(response.bytes().await.unwrap().as_ref(), &wave[start..=end]);
        }
        let (a, b) = tokio::join!(
            client.get(url).header("range", "bytes=9001-11000").send(),
            client.get(url).header("range", "bytes=81-900").send()
        );
        assert_eq!(
            a.unwrap().bytes().await.unwrap().as_ref(),
            &wave[9001..=11000]
        );
        assert_eq!(b.unwrap().bytes().await.unwrap().as_ref(), &wave[81..=900]);
        assert_eq!(
            client
                .get(url)
                .header("range", format!("bytes={total}-"))
                .send()
                .await
                .unwrap()
                .status(),
            StatusCode::RANGE_NOT_SATISFIABLE
        );
        // Drop a response without consuming PCM, then prove a later request is
        // independent and all worker permits are eventually released.
        drop(client.get(url).send().await.unwrap());
        tokio::time::timeout(Duration::from_secs(5), async {
            while proxy.shared.flac_workers.available_permits() != 4 {
                tokio::task::yield_now().await;
            }
        })
        .await
        .unwrap();
        assert_eq!(
            client
                .get(url)
                .header("range", "bytes=90-199")
                .send()
                .await
                .unwrap()
                .bytes()
                .await
                .unwrap()
                .as_ref(),
            &wave[90..200]
        );
    }
    #[test]
    #[ignore = "set BAKA_AC4_IMMERSIVE_DIR to local raw A-JOC acceptance samples"]
    fn ajoc_714_wave_header_and_ranges_preserve_rendered_speaker_feeds() {
        run(async {
            let root = PathBuf::from(std::env::var_os("BAKA_AC4_IMMERSIVE_DIR").unwrap());
            for tier in ["dolbyajoc448", "dolbyajoc1500"] {
                let raw = std::fs::read(root.join(format!("{tier}-first48.ac4"))).unwrap();
                let original = Original::new(&raw, "ac4");
                let mut decoder = new_playback_decoder().unwrap();
                let mut expected = Vec::new();
                let mut offset = 0;
                while offset < raw.len() {
                    let size = u16::from_be_bytes([raw[offset + 2], raw[offset + 3]]) as usize;
                    assert_ne!(size, 0xffff, "acceptance sample uses short sync headers");
                    let end = offset + 4 + size + usize::from(raw[offset + 1] == 0x41) * 2;
                    let frame = decoder.decode_frame(&raw[offset..end]).unwrap().unwrap();
                    assert_eq!(frame.audio_kind, baka_ac4_core::AudioKind::AjocSpeakerFeeds);
                    assert_eq!(frame.channel_mask, 0x2d63f);
                    for s in 0..frame.nb_samples {
                        for plane in &frame.data {
                            assert!(plane[s].is_finite());
                            expected.extend_from_slice(&plane[s].to_le_bytes());
                        }
                    }
                    offset = end;
                }
                let proxy = MediaProxy::start().await.unwrap();
                exercise_pcm(&proxy, json!({"url": original.url()}), &expected, &[]).await;
                assert_eq!(std::fs::read(&original.0).unwrap(), raw);
            }
        });
    }

    #[test]
    fn local_original_raw_and_mp4_are_seekable_without_pcm_files() {
        run(async {
            let proxy = MediaProxy::start().await.unwrap();
            for (bytes, ext) in [(RAW.to_vec(), "ac4"), (mp4(), "m4a")] {
                let original = Original::new(&bytes, ext);
                exercise(&proxy, json!({"url":original.url()})).await;
                assert_eq!(std::fs::read(&original.0).unwrap(), bytes);
            }
        });
    }
    #[test]
    fn mp4_edits_preserve_trimmed_pcm_and_range_timeline() {
        run(async {
            let proxy = MediaProxy::start().await.unwrap();
            let (rate, n, reference) = reference();
            let samples = n * packets().len();
            let align = reference.len() / samples;
            for (version, scale, gap, start, duration) in [
                (0, rate, 0, n as u64 / 2 + 7, n as u64 * 4 + 11),
                (1, rate, n as u64 + 13, n as u64 + 7, n as u64 * 4 + 9),
                (0, 1001, 1, 7, 100),
            ] {
                let mut entries = Vec::new();
                if gap != 0 {
                    entries.push((gap, -1, 0x10000));
                }
                entries.push((duration, start as i64, 0x10000));
                let bytes = mp4_with_edits(Some(edit_list(version, &entries)), scale);
                let original = Original::new(&bytes, "m4a");
                let rounded = |ticks: u64| {
                    ((u128::from(ticks) * u128::from(rate) + u128::from(scale) / 2)
                        / u128::from(scale)) as usize
                };
                let silence = rounded(gap);
                let length = rounded(gap + duration) - silence;
                let mut expected = vec![0; silence * align];
                expected.extend_from_slice(
                    &reference[start as usize * align..(start as usize + length) * align],
                );
                exercise_pcm(
                    &proxy,
                    json!({"url":original.url()}),
                    &expected,
                    &[80 + silence * align],
                )
                .await;
                assert_eq!(std::fs::read(&original.0).unwrap(), bytes);
            }
        });
    }
    #[test]
    fn empty_edit_range_never_reads_or_decodes_media() {
        struct Unavailable;
        impl Read for Unavailable {
            fn read(&mut self, _: &mut [u8]) -> io::Result<usize> {
                panic!("silence read original media")
            }
        }
        impl Seek for Unavailable {
            fn seek(&mut self, _: SeekFrom) -> io::Result<u64> {
                panic!("silence sought original media")
            }
        }
        let pending = Pending {
            ticket: Default::default(),
            total: 0,
            packets: Arc::new(vec![]),
            timing: None,
            layout: Arc::new(OnceCell::new()),
        };
        let layout = Layout {
            rate: 48000,
            mask: 3,
            channels: 2,
            samples: 2048,
            timeline: Timeline {
                gap: 48000,
                start: 0,
                length: 2048,
            },
            header: vec![0; 80],
            total: 400464,
        };
        let (sender, mut receiver) = mpsc::channel(2);
        decode(&mut Unavailable, &pending, &layout, 81, 100080, &sender).unwrap();
        drop(sender);
        let mut bytes = Vec::new();
        while let Some(chunk) = receiver.blocking_recv() {
            bytes.extend_from_slice(&chunk.unwrap());
        }
        assert_eq!(bytes, vec![0; 100000]);
    }

    #[test]
    fn malformed_and_unrepresentable_edits_are_rejected() {
        run(async {
            let (rate, n, _) = reference();
            for entries in [
                vec![],
                vec![(100, -1, 0x10000)],
                vec![(100, -2, 0x10000)],
                vec![(100, 0, 0)],
                vec![(0, 0, 0x10000)],
                vec![(10, 0, 0x10000), (10, 0, 0x10000)],
                vec![(10, -1, 0x10000), (10, 0, 0x10000), (10, 0, 0x10000)],
            ] {
                for version in [0, 1] {
                    let bytes = mp4_with_edits(Some(edit_list(version, &entries)), rate);
                    let moov = children(&bytes)
                        .unwrap()
                        .into_iter()
                        .find(|(k, _)| *k == b"moov")
                        .unwrap();
                    assert!(track(&bx(b"moov", moov.1.to_vec()), bytes.len() as u64).is_err());
                }
            }
            let base = Timing {
                ticks: n as u64 * packets().len() as u64,
                scale: rate,
                edit: None,
            };
            let samples = base.ticks;
            let edit = |gap, duration, media_start| {
                Some(Timing {
                    edit: Some(Edit {
                        movie_scale: rate,
                        gap,
                        duration,
                        media_start,
                    }),
                    ..base
                })
            };
            assert!(timeline(edit(0, samples, 10), samples, rate).is_err());
            assert!(timeline(edit(0, 1, samples + 1), samples, rate).is_err());
            assert!(timeline(edit(u64::MAX, 10, 0), samples, rate).is_err());
            assert!(sample_time(u64::MAX, 1, rate).is_err());
            assert_eq!(
                timeline(edit(0, samples + 1, 0), samples, rate)
                    .unwrap()
                    .length,
                samples
            );
        });
    }

    #[test]
    fn remote_mp4_retains_headers_and_streams_pcm() {
        run(async {
            let (rate, n, pcm) = reference();
            let align = pcm.len() / (n * packets().len());
            let gap = n + 3;
            let start = n / 2 + 1;
            let length = n * 4;
            let data = Arc::new(mp4_with_edits(
                Some(edit_list(
                    1,
                    &[
                        (gap as u64, -1, 0x10000),
                        (length as u64, start as i64, 0x10000),
                    ],
                )),
                rate,
            ));
            let mut expected = vec![0; gap * align];
            expected.extend_from_slice(&pcm[start * align..(start + length) * align]);
            let reads = Arc::new(AtomicUsize::new(0));
            async fn origin(
                State((data, reads)): State<(Arc<Vec<u8>>, Arc<AtomicUsize>)>,
                headers: HeaderMap,
            ) -> Response {
                if headers.get("x-test-key").is_none_or(|h| h != "native-only") {
                    return StatusCode::FORBIDDEN.into_response();
                }
                reads.fetch_add(1, Ordering::SeqCst);
                let Some((a, b)) = super::super::parse_range(
                    headers.get("range").and_then(|v| v.to_str().ok()),
                    data.len() as u64,
                ) else {
                    // Origin clamps an oversized range to the remaining bytes.
                    let raw = headers["range"].to_str().unwrap();
                    let start = raw[6..]
                        .split('-')
                        .next()
                        .unwrap()
                        .parse::<usize>()
                        .unwrap();
                    return (
                        StatusCode::PARTIAL_CONTENT,
                        [(
                            "content-range",
                            format!("bytes {}-{}/{}", start, data.len() - 1, data.len()),
                        )],
                        data[start..].to_vec(),
                    )
                        .into_response();
                };
                (
                    StatusCode::PARTIAL_CONTENT,
                    [("content-range", format!("bytes {a}-{b}/{}", data.len()))],
                    data[a as usize..=b as usize].to_vec(),
                )
                    .into_response()
            }
            let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
            let addr = listener.local_addr().unwrap();
            let task = tokio::spawn(async move {
                axum::serve(
                    listener,
                    Router::new()
                        .route("/track", get(origin))
                        .with_state((data, reads)),
                )
                .await
                .unwrap();
            });
            let proxy = MediaProxy::start().await.unwrap();
            let source = json!({"url":format!("http://{addr}/track"),"headers":{"x-test-key":"native-only"}});
            exercise_pcm(&proxy, source.clone(), &expected, &[80 + gap * align]).await;
            exercise_primary(&proxy, source.clone(), &expected).await;
            // A resolved/decrypted upstream is retained by the promoted source.
            let parent = Arc::new(Session {
                src: Url::parse(source["url"].as_str().unwrap()).unwrap(),
                headers: source_headers(&source).unwrap(),
                decoder: Decoder::Relay,
                total: mp4_with_edits(
                    Some(edit_list(
                        1,
                        &[
                            (gap as u64, -1, 0x10000),
                            (length as u64, start as i64, 0x10000),
                        ],
                    )),
                    rate,
                )
                .len() as u64,
                mime: "audio/mp4",
                policy: Mutex::new(None),
            });
            let relayed = proxy.register(source, parent.clone(), "m4a").unwrap();
            let gate = baka_plugin_host::workspace_transport::WorkspaceTransport::default();
            let command = |command| {
                gate.command(json!({"version":1,"command":command}))
                    .unwrap()
            };
            command(json!({"op":"restore","preferences":null}));
            let revision = command(json!({"op":"snapshot"}))["revision"].clone();
            command(json!({"op":"commit","revision":revision,
                "transition":{"type":"unlock","confirmed":true}}));
            let revision = command(json!({"op":"snapshot"}))["revision"].clone();
            command(json!({"op":"commit","revision":revision,
                "transition":{"type":"switch","mode":"online"}}));
            let guard = gate
                .admit(baka_core::workspace::NetworkCapability::Stream)
                .unwrap()
                .guard();
            proxy.bind_playback_policy(&relayed, &guard).unwrap();
            let primary = exercise_primary(&proxy, relayed, &expected).await;
            let owned = Url::parse(primary["url"].as_str().unwrap()).unwrap();
            let token = owned
                .path()
                .strip_prefix("/stream/")
                .unwrap()
                .split('.')
                .next()
                .unwrap();
            let sessions = proxy.shared.sessions.lock().unwrap();
            assert!(Arc::ptr_eq(
                sessions[token]._parent.as_ref().unwrap(),
                &parent
            ));
            task.abort();
        });
    }
    #[test]
    fn discovery_does_not_decode_and_non_ac4_sources_remain_platform_owned() {
        run(async {
            let proxy = MediaProxy::start().await.unwrap();
            // Syntactically valid raw framing, deliberately undecodable payload.
            let file = Original::new(&[0xac, 0x40, 0, 4, 0, 0, 0, 0], "ac4");
            let source = json!({"url":file.url()});
            let prepared = proxy.prepare_apple_playback(source.clone()).await.unwrap();
            assert_eq!(source["url"], prepared["url"]);
            assert!(prepared["compatibilitySource"].is_object());
            assert_eq!(
                client()
                    .head(prepared["compatibilitySource"]["url"].as_str().unwrap())
                    .send()
                    .await
                    .unwrap()
                    .status(),
                StatusCode::BAD_GATEWAY
            );
            let mut normal = mp4();
            let i = normal.windows(4).position(|w| w == b"ac-4").unwrap();
            normal[i..i + 4].copy_from_slice(b"mp4a");
            let file = Original::new(&normal, "m4a");
            let source = json!({"url":file.url()});
            assert_eq!(
                proxy.prepare_apple_playback(source.clone()).await.unwrap(),
                source
            );
        });
    }
    #[test]
    fn workspace_revocation_denies_lazy_probe_and_aborts_active_pcm() {
        run(async {
            use baka_core::workspace::NetworkCapability;
            use baka_plugin_host::workspace_transport::WorkspaceTransport;
            fn command(gate: &WorkspaceTransport, command: Value) -> Value {
                gate.command(json!({"version":1,"command":command}))
                    .unwrap()
            }
            fn switch(gate: &WorkspaceTransport, mode: &str) {
                let revision = command(gate, json!({"op":"snapshot"}))["revision"].clone();
                command(
                    gate,
                    json!({"op":"commit","revision":revision,"transition":{"type":"switch","mode":mode}}),
                );
            }
            let gate = WorkspaceTransport::default();
            command(&gate, json!({"op":"restore","preferences":null}));
            let revision = command(&gate, json!({"op":"snapshot"}))["revision"].clone();
            command(
                &gate,
                json!({"op":"commit","revision":revision,"transition":{"type":"unlock","confirmed":true}}),
            );
            switch(&gate, "online");
            let proxy = MediaProxy::start().await.unwrap();
            let file = Original::new(&RAW.repeat(500), "ac4");
            let source = proxy
                .prepare_apple_playback(json!({"url":file.url()}))
                .await
                .unwrap();
            let guard = gate.admit(NetworkCapability::Stream).unwrap().guard();
            proxy.bind_playback_policy(&source, &guard).unwrap();
            let url = source["compatibilitySource"]["url"].as_str().unwrap();
            switch(&gate, "local");
            assert_eq!(
                client().head(url).send().await.unwrap().status(),
                StatusCode::FORBIDDEN
            );
            assert!(
                proxy
                    .shared
                    .sessions
                    .lock()
                    .unwrap()
                    .values()
                    .any(|entry| matches!(&entry.session.decoder,
            Decoder::Ac4(p) if p.layout.get().is_none()))
            );
            switch(&gate, "online");
            // An old session cannot acquire a new permit after a workspace switch.
            assert_eq!(
                client().head(url).send().await.unwrap().status(),
                StatusCode::FORBIDDEN
            );
            let fresh = proxy
                .prepare_apple_playback(json!({"url":file.url()}))
                .await
                .unwrap();
            let guard = gate.admit(NetworkCapability::Stream).unwrap().guard();
            proxy.bind_playback_policy(&fresh, &guard).unwrap();
            let url = fresh["compatibilitySource"]["url"].as_str().unwrap();
            let mut response = client().get(url).send().await.unwrap();
            assert_eq!(response.status(), StatusCode::OK);
            assert!(response.chunk().await.unwrap().is_some());
            switch(&gate, "local");
            assert!(response.bytes().await.is_err());
            tokio::time::timeout(Duration::from_secs(5), async {
                while proxy.shared.flac_workers.available_permits() != 4 {
                    tokio::task::yield_now().await;
                }
            })
            .await
            .unwrap();
        });
    }
    #[test]
    fn malformed_sample_tables_fail_boundedly() {
        run(async {
            let bytes = mp4();
            let moov = bytes.windows(4).position(|b| b == b"moov").unwrap() - 4;
            let mut metadata = bytes[moov..].to_vec();
            let at = metadata.windows(4).position(|b| b == b"stsz").unwrap();
            metadata[at + 12..at + 16].copy_from_slice(&u32::MAX.to_be_bytes());
            assert!(track(&metadata, bytes.len() as u64).is_err());
            for n in 0..80 {
                assert!(track(&metadata[..n.min(metadata.len())], bytes.len() as u64).is_err());
            }
        });
    }
}
