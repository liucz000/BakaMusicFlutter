//! AV3A originals exposed as bounded, seekable WAVEFORMATEXTENSIBLE float PCM.
use super::av3a_packet::{Assets, MAX_PACKET, MAX_PCM, PcmDecoder, wave_layout as speakers};
use super::*;
use baka_av3a_container::range::{RangeProbe, RangeTrack};
use baka_av3a_core::{FrameHeader, Profile};
use std::io::{self, Read, Seek, SeekFrom};
use tokio::sync::mpsc;

#[path = "av3a/diagnostics.rs"]
mod diagnostics;
#[path = "av3a/timeline.rs"]
mod timeline;
use timeline::{Segment, Timeline};

const MAX_PACKETS: usize = 1_000_000;
type Chunk = io::Result<Bytes>;

/// Sparse container discovery; never invokes the decoder or loads model assets.
pub(super) fn is_av3a(reader: &mut (impl Read + Seek), total: u64) -> io::Result<bool> {
    let result = (|| -> Result<bool> {
        let mut probe =
            RangeProbe::new(usize::try_from(total).map_err(|_| "AV3A source too large")?)
                .map_err(|e| e.to_string())?;
        while let Some(request) = probe.next_request().map_err(|e| e.to_string())? {
            reader
                .seek(SeekFrom::Start(request.bytes.start as u64))
                .map_err(|e| e.to_string())?;
            let mut bytes = vec![0; request.bytes.len()];
            let mut filled = 0;
            while filled < bytes.len() {
                let count = reader
                    .read(&mut bytes[filled..])
                    .map_err(|e| e.to_string())?;
                if count == 0 {
                    return Err("Truncated AV3A discovery response".into());
                }
                filled += count;
                // A complete moov settles codec ownership. Do not consume the
                // rest of a Range window (or scan later free/media boxes) just
                // to reject an unrelated codec. AV3A ownership precedes table
                // validation, so malformed recognized tables still fail later.
                if let Some(found) =
                    complete_moov_codec(&bytes[..filled], total - request.bytes.start as u64)
                {
                    return Ok(found);
                }
            }
            probe.accept(&request, &bytes).map_err(|e| e.to_string())?;
        }
        probe.into_track().map_err(|e| e.to_string())?;
        Ok(true)
    })();
    match result {
        Err(e) if e == "no AV3A audio track" => Ok(false),
        other => other.map_err(io::Error::other),
    }
}

fn complete_moov_codec(mut bytes: &[u8], mut remaining: u64) -> Option<bool> {
    while bytes.len() >= 8 {
        let short = u32::from_be_bytes(bytes[..4].try_into().unwrap());
        let (size, head) = match short {
            0 => (remaining, 8),
            1 if bytes.len() >= 16 => (u64::from_be_bytes(bytes[8..16].try_into().unwrap()), 16),
            1 => return None,
            n => (u64::from(n), 8),
        };
        if size < head || size > bytes.len() as u64 || size > remaining {
            return None;
        }
        if &bytes[4..8] == b"moov" {
            return Some(av3a_entry(&bytes[..size as usize], false, 0));
        }
        bytes = &bytes[size as usize..];
        remaining -= size;
    }
    None
}

fn av3a_entry(mut bytes: &[u8], entries: bool, depth: u8) -> bool {
    if depth > 8 {
        return false;
    }
    while bytes.len() >= 8 {
        if entries && &bytes[4..8] == b"av3a" {
            return true;
        }
        let short = u32::from_be_bytes(bytes[..4].try_into().unwrap());
        let (size, head) = match short {
            0 => (bytes.len() as u64, 8),
            1 if bytes.len() >= 16 => (u64::from_be_bytes(bytes[8..16].try_into().unwrap()), 16),
            1 => return false,
            n => (u64::from(n), 8),
        };
        if size < head as u64 || size > bytes.len() as u64 {
            return false;
        }
        let size = size as usize;
        let body = &bytes[head..size];
        let found = match &bytes[4..8] {
            b"moov" | b"trak" | b"mdia" | b"minf" | b"stbl" => av3a_entry(body, false, depth + 1),
            b"stsd" => body
                .get(8..)
                .is_some_and(|entries| av3a_entry(entries, true, depth + 1)),
            _ => false,
        };
        if found {
            return true;
        }
        bytes = &bytes[size..];
    }
    false
}

#[derive(Clone)]
pub(super) struct Layout {
    ticket: baka_original_io::scope::Ticket,
    original_total: u64,
    etag: Option<HeaderValue>,
    packets: Arc<Vec<(u64, u32)>>,
    track: Option<Arc<RangeTrack>>,
    assets: Assets,
    rate: u32,
    profile: Profile,
    order: &'static [usize],
    header: Vec<u8>,
    total: u64,
    segments: Vec<Segment>,
}

async fn read_source(
    client: &Client,
    src: &Url,
    headers: &HeaderMap,
    offset: u64,
    count: u64,
) -> Result<(Vec<u8>, u64)> {
    if src.scheme() != "file" {
        return read_http(client, src, headers, offset, count)
            .await
            .map(|(bytes, total, _)| (bytes, total));
    }
    let path = src
        .to_file_path()
        .map_err(|_| "Invalid AV3A original URL")?;
    let (cancelled, receiver) = tokio::sync::oneshot::channel::<()>();
    let result = tokio::task::spawn_blocking(move || {
        baka_original_io::with_read_cancellable(
            &path,
            move || cancelled.is_closed(),
            |actual| {
                let mut file = std::fs::File::open(actual)?;
                let total = file.metadata()?.len();
                if total == 0 || total > MAX_MEDIA || offset >= total || count > MAX_LAYOUT {
                    return Err(io::Error::other("Invalid AV3A original bounds"));
                }
                file.seek(SeekFrom::Start(offset))?;
                let mut bytes = vec![0; count.min(total - offset) as usize];
                file.read_exact(&mut bytes)?;
                Ok((bytes, total))
            },
        )
        .map_err(|_| "AV3A original unavailable".to_owned())
    })
    .await
    .map_err(|_| "AV3A original reader failed")?;
    drop(receiver);
    result
}

async fn read_http(
    client: &Client,
    src: &Url,
    headers: &HeaderMap,
    offset: u64,
    count: u64,
) -> Result<(Vec<u8>, u64, Option<HeaderValue>)> {
    tokio::time::timeout(
        Duration::from_secs(15),
        read_http_inner(client, src, headers, offset, count),
    )
    .await
    .map_err(|_| "AV3A original read timed out".to_owned())?
}

async fn read_http_inner(
    client: &Client,
    src: &Url,
    headers: &HeaderMap,
    offset: u64,
    count: u64,
) -> Result<(Vec<u8>, u64, Option<HeaderValue>)> {
    if count == 0 || count > MAX_LAYOUT {
        return Err("Invalid AV3A read size".into());
    }
    let end = offset.checked_add(count - 1).ok_or("AV3A range overflow")?;
    let (mut response, total, mut skip) = upstream(client, src, headers, offset, end).await?;
    let etag = response
        .headers()
        .get("etag")
        .filter(|v| {
            v.to_str()
                .is_ok_and(|v| v.starts_with('"') && v.ends_with('"') && !v.starts_with("W/"))
        })
        .cloned();
    if let Some(expected) = headers.get("if-range")
        && etag.as_ref() != Some(expected)
    {
        return Err("AV3A source representation changed".into());
    }
    let mut remaining = count.min(total - offset);
    let mut bytes = Vec::with_capacity(remaining as usize);
    let mut received = 0u64;
    while remaining != 0 {
        let chunk = response
            .chunk()
            .await
            .map_err(|_| "AV3A original read failed")?
            .ok_or("Truncated AV3A original")?;
        received += chunk.len() as u64;
        if received > MAX_LAYOUT {
            return Err("AV3A original response exceeds read budget".into());
        }
        let discard = skip.min(chunk.len() as u64) as usize;
        skip -= discard as u64;
        let data = &chunk[discard..];
        let n = remaining.min(data.len() as u64) as usize;
        bytes.extend_from_slice(&data[..n]);
        remaining -= n as u64;
    }
    Ok((bytes, total, etag))
}

fn wave_header(rate: u32, mask: u32, samples: u64) -> Result<Vec<u8>> {
    let channels = mask.count_ones();
    let bytes = samples
        .checked_mul(u64::from(channels) * 4)
        .filter(|&n| n <= u64::from(u32::MAX) - 72)
        .ok_or("AV3A PCM exceeds RIFF limit")?;
    let byte_rate = rate
        .checked_mul(channels * 4)
        .ok_or("AV3A byte rate overflow")?;
    let mut h = Vec::with_capacity(80);
    h.extend_from_slice(b"RIFF");
    h.extend_from_slice(&(bytes as u32 + 72).to_le_bytes());
    h.extend_from_slice(b"WAVEfmt ");
    h.extend_from_slice(&40u32.to_le_bytes());
    h.extend_from_slice(&0xfffeu16.to_le_bytes());
    h.extend_from_slice(&(channels as u16).to_le_bytes());
    h.extend_from_slice(&rate.to_le_bytes());
    h.extend_from_slice(&byte_rate.to_le_bytes());
    h.extend_from_slice(&(channels as u16 * 4).to_le_bytes());
    h.extend_from_slice(&32u16.to_le_bytes());
    h.extend_from_slice(&22u16.to_le_bytes());
    h.extend_from_slice(&32u16.to_le_bytes());
    h.extend_from_slice(&mask.to_le_bytes());
    h.extend_from_slice(&[
        3, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71,
    ]);
    h.extend_from_slice(b"fact");
    h.extend_from_slice(&4u32.to_le_bytes());
    h.extend_from_slice(&(samples as u32).to_le_bytes());
    h.extend_from_slice(b"data");
    h.extend_from_slice(&(bytes as u32).to_le_bytes());
    Ok(h)
}

impl MediaProxy {
    pub(super) async fn prepare_av3a_playback(&self, mut source: Value) -> Result<Value> {
        let src = Url::parse(source["url"].as_str().ok_or("Missing AV3A URL")?)
            .map_err(|_| "Invalid AV3A URL")?;
        if !src.username().is_empty()
            || src.password().is_some()
            || !matches!(src.scheme(), "file" | "http" | "https")
            || src.path().ends_with(".m3u8")
            || src.path().ends_with(".mpd")
        {
            return Err("Unsupported AV3A playback source".into());
        }
        let parent = self.alac_parent(&src);
        let mut headers = source_headers(&source)?;
        let (head, total, etag) = if src.scheme() == "file" {
            let (head, total) = read_source(&self.shared.client, &src, &headers, 0, 32).await?;
            (head, total, None)
        } else {
            read_http(&self.shared.client, &src, &headers, 0, 32).await?
        };
        if let Some(etag) = &etag {
            headers.insert("if-range", etag.clone());
        }
        let mut packets = Vec::new();
        let mut presentation = None;
        let track = if head.starts_with(&[0xff, 0xf2]) {
            let mut offset = 0;
            let mut window = head;
            let mut window_start = 0;
            while offset < total {
                if packets.len() >= MAX_PACKETS {
                    return Err("AV3A packet index exceeds limit".into());
                }
                if offset < window_start || offset + 32 > window_start + window.len() as u64 {
                    let (bytes, length) =
                        read_source(&self.shared.client, &src, &headers, offset, 64 * 1024).await?;
                    if length != total {
                        return Err("AV3A source changed length".into());
                    }
                    window = bytes;
                    window_start = offset;
                }
                let header = FrameHeader::parse(&window[(offset - window_start) as usize..])
                    .map_err(|e| e.to_string())?;
                speakers(header.profile)?;
                let size = header.frame_bytes();
                if size == 0 || size > MAX_PACKET || size as u64 > total - offset {
                    return Err("Invalid AV3A packet bounds".into());
                }
                packets.push((offset, size as u32));
                offset += size as u64;
            }
            None
        } else {
            let mut probe =
                RangeProbe::new(usize::try_from(total).map_err(|_| "AV3A source too large")?)
                    .map_err(|e| e.to_string())?;
            while let Some(request) = probe.next_request().map_err(|e| e.to_string())? {
                let (bytes, length) = read_source(
                    &self.shared.client,
                    &src,
                    &headers,
                    request.bytes.start as u64,
                    request.bytes.len() as u64,
                )
                .await?;
                if length != total {
                    return Err("AV3A source changed length".into());
                }
                if let Some(value) = Timeline::inspect(&bytes, total - request.bytes.start as u64)?
                {
                    presentation = Some(value);
                }
                probe.accept(&request, &bytes).map_err(|e| e.to_string())?;
            }
            let index = probe.into_track().map_err(|e| e.to_string())?;
            if presentation.is_none() {
                return Err("AV3A MP4 presentation metadata missing".into());
            }
            if index.packet_count() > MAX_PACKETS {
                return Err("AV3A packet index exceeds limit".into());
            }
            for i in 0..index.packet_count() {
                let range = index.packet_range(i).ok_or("Invalid AV3A packet index")?;
                if range.is_empty() || range.len() > MAX_PACKET {
                    return Err("AV3A packet size limit".into());
                }
                packets.push((range.start as u64, range.len() as u32));
            }
            Some(Arc::new(index))
        };
        let &(offset, count) = packets.first().ok_or("Empty AV3A source")?;
        let (packet, length) = read_source(
            &self.shared.client,
            &src,
            &headers,
            offset,
            u64::from(count),
        )
        .await?;
        if length != total {
            return Err("AV3A source changed length".into());
        }
        if let Some(track) = &track {
            let first = track
                .validate_packet(0, &packet)
                .map_err(|e| e.to_string())?;
            if first.dts != 0 {
                return Err("AV3A nonzero media origin unsupported".into());
            }
        }
        let ticket = src
            .to_file_path()
            .ok()
            .map(|p| baka_original_io::scope::ticket(&p))
            .unwrap_or_default();
        let permit = self
            .shared
            .flac_workers
            .clone()
            .try_acquire_owned()
            .map_err(|_| "PCM workers busy")?;
        let layout = tokio::task::spawn_blocking(move || -> Result<Layout> {
            let _permit = permit;
            let h = FrameHeader::validate_crc(&packet).map_err(|e| e.to_string())?;
            let (mask, order) = speakers(h.profile)?;
            let assets = Assets::embedded()?;
            let mut decoder = PcmDecoder::new(&assets);
            decoder.decode(&packet, &mut vec![0; MAX_PCM], false)?;
            let samples = (packets.len() as u64)
                .checked_mul(u64::from(FrameHeader::SAMPLES))
                .ok_or("AV3A duration overflow")?;
            if let Some(track) = &track
                && u128::from(track.duration_ticks()) * u128::from(h.sample_rate)
                    != u128::from(samples) * u128::from(track.info().timescale)
            {
                return Err("AV3A coded timeline duration mismatch".into());
            }
            let segments = match presentation {
                Some(timeline) => timeline.segments(h.sample_rate, samples)?,
                None => vec![Segment {
                    frames: samples,
                    media_start: Some(0),
                }],
            };
            let samples = segments
                .iter()
                .try_fold(0u64, |sum, segment| sum.checked_add(segment.frames))
                .ok_or("AV3A presentation length overflow")?;
            if samples == 0 {
                return Err("Empty AV3A presentation".into());
            }
            let header = wave_header(h.sample_rate, mask, samples)?;
            let total_pcm = header.len() as u64 + samples * order.len() as u64 * 4;
            Ok(Layout {
                ticket,
                original_total: total,
                etag,
                packets: Arc::new(packets),
                track,
                assets,
                rate: h.sample_rate,
                profile: h.profile,
                order,
                header,
                total: total_pcm,
                segments,
            })
        })
        .await
        .map_err(|_| "AV3A preparation worker failed")??;
        source
            .as_object_mut()
            .ok_or("Invalid AV3A source")?
            .remove("compatibilitySource");
        source["playbackDecoder"] = serde_json::json!("baka-av3a-rust");
        source["audioInfo"] = serde_json::json!({"codec":"av3a","decoder":"baka-av3a-rust","processing":"decode",
            "sampleRate":layout.rate,"sourceChannels":layout.order.len(),"pcmChannels":layout.order.len(),
            "pcmBits":32,"outputVerified":false,"layoutEvidence":"decoder-channel-mask","spatialOutput":"unverified"});
        let session = Arc::new(Session {
            src,
            headers,
            total: layout.total,
            decoder: Decoder::Av3a(layout),
            mime: "audio/wav",
            policy: Mutex::new(None),
        });
        register(&self.shared, source, session, "wav", parent)
    }
}

pub(super) async fn stream(
    shared: Arc<Shared>,
    session: Arc<Session>,
    layout: Layout,
    start: u64,
    end: u64,
) -> Result<Body> {
    let mut diagnostic = diagnostics::Request::new(start, end, layout.total, layout.order.len());
    if start > end || end >= layout.total {
        diagnostic.error();
        return Err("Invalid AV3A PCM range".into());
    }
    if end < layout.header.len() as u64 {
        let bytes = Bytes::copy_from_slice(&layout.header[start as usize..=end as usize]);
        return Ok(diagnostic.body(futures_util::stream::once(async move { Ok(bytes) })));
    }
    let scope = layout.ticket.acquire().map_err(|_| {
        diagnostic.error();
        "AV3A original directory unavailable"
    })?;
    let permit = shared
        .flac_workers
        .clone()
        .try_acquire_owned()
        .map_err(|_| {
            diagnostic.error();
            "PCM workers busy"
        })?;
    let (sender, mut receiver) = mpsc::channel::<Chunk>(2);
    let packets = diagnostic.packets();
    let runtime = tokio::runtime::Handle::current();
    tokio::task::spawn_blocking(move || {
        let _permit = permit;
        let _scope = scope;
        let result = if session.src.scheme() == "file" {
            session
                .src
                .to_file_path()
                .map_err(|_| io::Error::other("Invalid AV3A original URL"))
                .and_then(|path| {
                    let cancelled = sender.clone();
                    baka_original_io::with_read_cancellable(
                        &path,
                        move || cancelled.is_closed(),
                        |actual| {
                            let mut reader = std::fs::File::open(actual)?;
                            if reader.metadata()?.len() != layout.original_total {
                                return Err(io::Error::other("AV3A original changed length"));
                            }
                            decode_with_progress(
                                &mut reader,
                                &layout,
                                start,
                                end,
                                &sender,
                                &packets,
                            )
                        },
                    )
                })
        } else {
            let mut reader = flac::RemoteReader::new(
                shared,
                session,
                runtime,
                sender.clone(),
                layout.original_total,
            );
            reader.pin_etag(layout.etag.clone());
            decode_with_progress(&mut reader, &layout, start, end, &sender, &packets)
        };
        if let Err(error) = result {
            let _ = sender.blocking_send(Err(error));
        }
    });
    Ok(diagnostic
        .body(async_stream::stream! {while let Some(chunk) = receiver.recv().await {yield chunk;}}))
}

trait ReadSeek: Read + Seek {}
impl<T: Read + Seek> ReadSeek for T {}
#[cfg(test)]
fn decode(
    reader: &mut dyn ReadSeek,
    layout: &Layout,
    start: u64,
    end: u64,
    sender: &mpsc::Sender<Chunk>,
) -> io::Result<()> {
    decode_with_progress(
        reader,
        layout,
        start,
        end,
        sender,
        &std::sync::atomic::AtomicU64::new(0),
    )
}

fn decode_with_progress(
    reader: &mut dyn ReadSeek,
    layout: &Layout,
    start: u64,
    end: u64,
    sender: &mpsc::Sender<Chunk>,
    packets: &std::sync::atomic::AtomicU64,
) -> io::Result<()> {
    let send = |bytes: Vec<u8>| {
        sender
            .blocking_send(Ok(Bytes::from(bytes)))
            .map_err(|_| io::Error::other("AV3A request cancelled"))
    };
    let h = layout.header.len() as u64;
    if start < h {
        send(layout.header[start as usize..(end + 1).min(h) as usize].to_vec())?;
    }
    let align = layout.order.len() as u64 * 4;
    let mut output_position = h;
    for segment in &layout.segments {
        let segment_bytes = segment
            .frames
            .checked_mul(align)
            .ok_or_else(|| io::Error::other("AV3A segment overflow"))?;
        let segment_end = output_position
            .checked_add(segment_bytes)
            .ok_or_else(|| io::Error::other("AV3A timeline overflow"))?;
        if segment_end <= start {
            output_position = segment_end;
            continue;
        }
        if output_position > end {
            return Ok(());
        }
        let first = start.max(output_position);
        let last = (end + 1).min(segment_end);
        if let Some(media_start) = segment.media_start {
            let source_start = media_start
                .checked_mul(align)
                .and_then(|v| v.checked_add(first - output_position))
                .ok_or_else(|| io::Error::other("AV3A media offset overflow"))?;
            let source_end = source_start
                .checked_add(last - first)
                .ok_or_else(|| io::Error::other("AV3A media end overflow"))?;
            decode_media(reader, layout, source_start, source_end, sender, packets)?;
        } else {
            let mut position = first;
            while position < last {
                let count = (last - position).min(64 * 1024);
                send(vec![0; count as usize])?;
                position += count;
            }
        }
        output_position = segment_end;
        if output_position > end {
            return Ok(());
        }
    }
    Err(io::Error::other("Truncated AV3A presentation"))
}

// Each discontinuous media edit owns fresh state and replays from packet zero,
// including priming removed from the presentation. Byte bounds are half-open.
fn decode_media(
    reader: &mut dyn ReadSeek,
    layout: &Layout,
    start: u64,
    end: u64,
    sender: &mpsc::Sender<Chunk>,
    packets: &std::sync::atomic::AtomicU64,
) -> io::Result<()> {
    let mut decoder = PcmDecoder::new(&layout.assets);
    let mut pcm = vec![0; MAX_PCM];
    let mut packet = Vec::new();
    let frame_bytes = u64::from(FrameHeader::SAMPLES) * layout.order.len() as u64 * 4;
    for (index, &(offset, size)) in layout.packets.iter().enumerate() {
        if sender.is_closed() {
            return Err(io::Error::other("AV3A request cancelled"));
        }
        reader.seek(SeekFrom::Start(offset))?;
        packet.resize(size as usize, 0);
        reader.read_exact(&mut packet)?;
        if let Some(track) = &layout.track {
            track
                .validate_packet(index, &packet)
                .map_err(io::Error::other)?;
        }
        let header = FrameHeader::validate_crc(&packet).map_err(io::Error::other)?;
        if header.profile != layout.profile {
            return Err(io::Error::other("AV3A speaker layout changed"));
        }
        let count = decoder
            .decode(&packet, &mut pcm, false)
            .map_err(io::Error::other)?;
        packets.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        if decoder.rate != layout.rate || decoder.channels != layout.order.len() {
            return Err(io::Error::other("AV3A PCM layout changed"));
        }
        let position = index as u64 * frame_bytes;
        let packet_end = position + count as u64;
        if packet_end > start && position < end {
            let first = start.saturating_sub(position) as usize;
            let last = end.min(packet_end).saturating_sub(position) as usize;
            if last > first {
                sender
                    .blocking_send(Ok(Bytes::copy_from_slice(&pcm[first..last])))
                    .map_err(|_| io::Error::other("AV3A request cancelled"))?;
            }
        }
        if packet_end >= end {
            return Ok(());
        }
    }
    Err(io::Error::other("Truncated AV3A PCM"))
}

#[cfg(test)]
#[path = "av3a_tests.rs"]
mod tests;

#[cfg(all(test, target_os = "macos"))]
#[path = "av3a_darwin_probe.rs"]
mod darwin_probe;
