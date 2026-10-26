//! Apple AC-4 fallback: bounded original-file reads and a virtual float PCM WAV.
//! Discovery never invokes the decoder. Only a request for the fallback does.
use super::*;
use baka_ac4_core::Ac4Decoder;
use std::io::{self, Read, Seek, SeekFrom};
use tokio::sync::{OnceCell, mpsc};

const MAX_PACKETS: usize = 1_000_000;
const MAX_PACKET: u64 = 1024 * 1024;

type Chunk = io::Result<Bytes>;
#[derive(Clone)]
pub(super) struct Pending {
    total: u64,
    packets: Arc<Vec<(u64, u32)>>,
    timing: Option<(u64, u32)>,
    layout: Arc<OnceCell<Layout>>,
}
#[derive(Clone)]
struct Layout {
    rate: u32,
    mask: u64,
    channels: usize,
    samples: usize,
    header: Vec<u8>,
    total: u64,
}

impl MediaProxy {
    pub(super) async fn prepare_ac4(
        &self,
        source: Value,
        initial: Option<(Vec<u8>, u64)>,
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
        if [".flac", ".ogg", ".mp3", ".wav", ".aac", ".m3u8", ".mpd"]
            .iter()
            .any(|ext| path.ends_with(ext))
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
            let moov = find_moov(&self.shared.client, &src, &headers, total).await?;
            let Some(track) = track(&moov, total)? else {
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
            total,
            packets: Arc::new(packets),
            timing,
            layout: Arc::new(OnceCell::new()),
        };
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
        let fallback = self.register(fallback, session, "wav")?;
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
        let mut file = std::fs::File::open(path).map_err(|_| "Original audio file unavailable")?;
        let total = file
            .metadata()
            .map_err(|_| "Cannot inspect original audio")?
            .len();
        if total == 0 || total > MAX_MEDIA || offset >= total {
            return Err("Invalid original audio bounds".into());
        }
        file.seek(SeekFrom::Start(offset))
            .map_err(|_| "Cannot seek original audio")?;
        let mut bytes = vec![0; count.min(total - offset) as usize];
        file.read_exact(&mut bytes)
            .map_err(|_| "Cannot read original audio")?;
        Ok((bytes, total))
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
    let mut offset = 0;
    while offset < data.len() {
        if out.len() >= MAX_PACKETS {
            return Err(invalid());
        }
        let short = u32_at(data, offset)?;
        let (size, header) = match short {
            0 => (data.len() - offset, 8),
            1 => {
                let raw = data.get(offset + 8..offset + 16).ok_or_else(invalid)?;
                (
                    usize::try_from(u64::from_be_bytes(raw.try_into().unwrap()))
                        .map_err(|_| invalid())?,
                    16,
                )
            }
            n => (n as usize, 8),
        };
        if size < header || size > data.len() - offset {
            return Err(invalid());
        }
        out.push((
            &data[offset + 4..offset + 8],
            &data[offset + header..offset + size],
        ));
        offset += size;
    }
    Ok(out)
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
type TrackIndex = (Vec<(u64, u32)>, Option<(u64, u32)>);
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
        // Only identity edits are safe without an explicit gapless timeline.
        let edit_duration = if let Ok(edts) = child(trak, b"edts") {
            let edit = child(edts, b"elst")?;
            let version = edit.first().copied().ok_or_else(invalid)?;
            if u32_at(edit, 4)? != 1 {
                return Err("AC-4 MP4 non-identity edits unsupported".into());
            }
            let (duration, media_time, rate) = match version {
                0 if edit.len() == 20 => (
                    u64::from(u32_at(edit, 8)?),
                    u64::from(u32_at(edit, 12)?),
                    u32_at(edit, 16)?,
                ),
                1 if edit.len() == 28 => (
                    u64::from_be_bytes(edit[8..16].try_into().unwrap()),
                    u64::from_be_bytes(edit[16..24].try_into().unwrap()),
                    u32_at(edit, 24)?,
                ),
                _ => return Err(invalid()),
            };
            if media_time != 0 || rate != 0x10000 {
                return Err("AC-4 MP4 non-identity edits unsupported".into());
            }
            let mvhd = child(root, b"mvhd")?;
            let scale = u32_at(mvhd, if mvhd.first() == Some(&1) { 20 } else { 12 })?;
            if scale == 0 {
                return Err(invalid());
            }
            Some((duration, scale))
        } else {
            None
        };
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
        if let Some((duration, movie_scale)) = edit_duration {
            let a = u128::from(duration) * u128::from(scale);
            let b = u128::from(ticks) * u128::from(movie_scale);
            if a.abs_diff(b) > u128::from(scale) {
                return Err("AC-4 MP4 trimming edits unsupported".into());
            }
        }
        return Ok(Some((packets, Some((ticks, scale)))));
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
                    let mut decoder = Ac4Decoder::new().map_err(|e| e.to_string())?;
                    let frame = decoder
                        .decode_frame(&packet)
                        .map_err(|e| e.to_string())?
                        .ok_or("AC-4 requires an initial iframe")?;
                    let channels = frame.channel_mask.count_ones() as usize;
                    if channels == 0
                        || channels > 8
                        || frame.channel_mask > u64::from(u32::MAX)
                        || frame.sample_rate == 0
                        || frame.nb_samples == 0
                    {
                        return Err("Unsupported AC-4 PCM layout".into());
                    }
                    let samples = count
                        .checked_mul(frame.nb_samples as u64)
                        .ok_or("PCM length overflow")?;
                    if let Some((ticks, scale)) = timing {
                        // Allow one tick of container rounding, never guessed duration.
                        let expected = u128::from(samples) * u128::from(scale);
                        let actual = u128::from(ticks) * u128::from(frame.sample_rate);
                        if expected.abs_diff(actual) > u128::from(frame.sample_rate) {
                            return Err("Variable AC-4 frame timing unsupported".into());
                        }
                    }
                    let bytes = samples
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
                    h.extend_from_slice(&frame.sample_rate.to_le_bytes());
                    h.extend_from_slice(&(frame.sample_rate * channels as u32 * 4).to_le_bytes());
                    h.extend_from_slice(&(channels as u16 * 4).to_le_bytes());
                    h.extend_from_slice(&32u16.to_le_bytes());
                    h.extend_from_slice(&22u16.to_le_bytes());
                    h.extend_from_slice(&32u16.to_le_bytes());
                    h.extend_from_slice(&(frame.channel_mask as u32).to_le_bytes());
                    h.extend_from_slice(&[
                        3, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71,
                    ]);
                    h.extend_from_slice(b"fact");
                    h.extend_from_slice(&4u32.to_le_bytes());
                    h.extend_from_slice(&(samples as u32).to_le_bytes());
                    h.extend_from_slice(b"data");
                    h.extend_from_slice(&(bytes as u32).to_le_bytes());
                    Ok(Layout {
                        rate: frame.sample_rate,
                        mask: frame.channel_mask,
                        channels,
                        samples: frame.nb_samples,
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
    let permit = shared
        .flac_workers
        .clone()
        .try_acquire_owned()
        .map_err(|_| "PCM workers busy")?;
    let (sender, mut receiver) = mpsc::channel::<Chunk>(2);
    let runtime = tokio::runtime::Handle::current();
    tokio::task::spawn_blocking(move || {
        let _permit = permit;
        let result = (|| -> io::Result<()> {
            let mut reader: Box<dyn ReadSeek> = if session.src.scheme() == "file" {
                Box::new(std::fs::File::open(
                    session
                        .src
                        .to_file_path()
                        .map_err(|_| io::Error::other("Invalid original file URL"))?,
                )?)
            } else {
                Box::new(flac::RemoteReader::new(
                    shared,
                    session,
                    runtime,
                    sender.clone(),
                    pending.total,
                ))
            };
            decode(&mut *reader, &pending, &layout, start, end, &sender)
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
    let mut decoder = Ac4Decoder::new().map_err(io::Error::other)?;
    let mut pcm = Vec::new();
    let mut packet = Vec::new();
    let mut position = h;
    // Replaying from the initial iframe preserves every QMF/overlap history.
    // Each Range owns fresh state, so backwards/concurrent seeks cannot bleed.
    for &(offset, size) in pending.packets.iter() {
        if sender.is_closed() {
            return Err(io::Error::other("AC-4 request cancelled"));
        }
        reader.seek(SeekFrom::Start(offset))?;
        packet.resize(size as usize, 0);
        reader.read_exact(&mut packet)?;
        let frame = decoder
            .decode_frame_into(&packet, &mut pcm)
            .map_err(io::Error::other)?
            .ok_or_else(|| io::Error::other("Missing AC-4 iframe"))?;
        if frame.sample_rate != layout.rate
            || frame.channel_mask != layout.mask
            || frame.nb_samples != layout.samples
        {
            return Err(io::Error::other("AC-4 output layout changed"));
        }
        let next = position + (layout.channels * layout.samples * 4) as u64;
        if next > start {
            let mut bytes = Vec::with_capacity((next - position) as usize);
            for sample in 0..layout.samples {
                for channel in &pcm {
                    let value = channel[sample];
                    if !value.is_finite() {
                        return Err(io::Error::other("Non-finite AC-4 output"));
                    }
                    bytes.extend_from_slice(&value.to_le_bytes());
                }
            }
            let a = start.saturating_sub(position) as usize;
            let b = (end + 1).min(next).saturating_sub(position) as usize;
            if b > a {
                send(bytes[a..b].to_vec())?;
            }
        }
        position = next;
        if position > end {
            return Ok(());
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
        [ftyp, mdat, bx(b"moov", bx(b"trak", mdia))].concat()
    }
    fn client() -> Client {
        baka_plugin_host::http_client_builder()
            .no_proxy()
            .timeout(Duration::from_secs(20))
            .build()
            .unwrap()
    }
    async fn exercise(proxy: &MediaProxy, source: Value) {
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
        let (_, _, expected) = reference();
        assert_eq!(wave.len(), total);
        assert_eq!(&wave[..4], b"RIFF");
        assert_eq!(&wave[72..76], b"data");
        assert_eq!(&wave[80..], expected.as_slice());
        // Byte-accurate forward, backwards, sub-sample, header, cross-boundary
        // and EOF reads must reproduce the same continuous decode history.
        for (start, end) in [
            (0, 0),
            (70, 90),
            (14001, 19008),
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
    fn remote_mp4_retains_headers_and_streams_pcm() {
        run(async {
            let data = Arc::new(mp4());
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
            exercise(&proxy,json!({"url":format!("http://{addr}/track"),"headers":{"x-test-key":"native-only"}})).await;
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
