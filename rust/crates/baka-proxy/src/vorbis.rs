//! Extended Vorbis PCM playback. Sixteen channels use the application's 7.1.4
//! fold policy; other nonstandard layouts retain discrete/explicit-map behavior.
use super::flac::{Chunk, RemoteReader};
use super::*;
use lewton::inside_ogg::OggStreamReader;
use std::io::{self, Cursor};
use tokio::sync::mpsc;

const HEADER: u64 = 68;
const TAIL: u64 = 128 * 1024;
#[derive(Clone)]
pub(super) struct Layout {
    rate: u32,
    source_channels: usize,
    serial: u32,
    samples: u64,
    source_total: u64,
    // Ascending WAVE speaker order; None mixes all unknown channels equally
    // to mono, duplicated to L/R. This is not spatial rendering.
    order: Option<Vec<usize>>,
    fold_16: bool,
    header: Vec<u8>,
    data_len: u64,
}
impl Layout {
    fn channels(&self) -> usize {
        if self.fold_16 {
            12
        } else {
            self.order.as_ref().map_or(2, Vec::len)
        }
    }
    fn align(&self) -> u64 {
        self.channels() as u64 * 3
    }
    fn total(&self) -> u64 {
        HEADER + self.data_len + self.data_len % 2
    }
}

fn declared_order(source: &Value, channels: usize) -> Result<Option<(Vec<usize>, u32)>> {
    let Some(value) = source.get("pcmChannelMap") else {
        return Ok(None);
    };
    let names = [
        "FL", "FR", "FC", "LFE", "BL", "BR", "FLC", "FRC", "BC", "SL", "SR", "TC", "TFL", "TFC",
        "TFR", "TBL", "TBC", "TBR",
    ];
    let values = value
        .as_array()
        .filter(|v| v.len() == channels)
        .ok_or("Invalid PCM channel map length")?;
    let mut mapped = Vec::new();
    let mut mask = 0u32;
    for (index, value) in values.iter().enumerate() {
        let bit = names
            .iter()
            .position(|name| Some(*name) == value.as_str())
            .ok_or("Unknown PCM speaker name")?;
        if mask & (1 << bit) != 0 {
            return Err("Duplicate PCM speaker".into());
        }
        mask |= 1 << bit;
        mapped.push((bit, index));
    }
    mapped.sort_unstable();
    Ok(Some((
        mapped.into_iter().map(|(_, index)| index).collect(),
        mask,
    )))
}

// Vorbis I 4.3.9 -> ascending WAVE speaker bits. Larger layouts still require
// provider evidence and retain the existing explicit compatibility fallback.
fn standard_order(channels: usize) -> Option<(Vec<usize>, u32)> {
    let (order, mask): (&[usize], u32) = match channels {
        1 => (&[0], 0x4),
        2 => (&[0, 1], 0x3),
        3 => (&[0, 2, 1], 0x7),
        4 => (&[0, 1, 2, 3], 0x33),
        5 => (&[0, 2, 1, 3, 4], 0x37),
        6 => (&[0, 2, 1, 5, 3, 4], 0x3f),
        7 => (&[0, 2, 1, 6, 5, 3, 4], 0x70f),
        8 => (&[0, 2, 1, 7, 5, 6, 3, 4], 0x63f),
        _ => return None,
    };
    Some((order.to_vec(), mask))
}

// CRC-checked EOS page at physical EOF, same logical stream. Duration comments
// and incidental OggS bytes are not evidence of the decoded sample count.
fn final_granule(tail: &[u8], serial: u32) -> Result<u64> {
    for start in 0..tail.len().saturating_sub(26) {
        let p = &tail[start..];
        if !p.starts_with(b"OggS\0")
            || p[5] & 4 == 0
            || u32::from_le_bytes(p[14..18].try_into().unwrap()) != serial
        {
            continue;
        }
        let n = p[26] as usize;
        if p.len() < 27 + n {
            continue;
        }
        let size = 27 + n + p[27..27 + n].iter().map(|b| *b as usize).sum::<usize>();
        if size != p.len() {
            continue;
        }
        let crc = p.iter().enumerate().fold(0u32, |mut crc, (i, b)| {
            crc ^= u32::from(if (22..26).contains(&i) { 0 } else { *b }) << 24;
            for _ in 0..8 {
                crc = if crc & 0x80000000 != 0 {
                    (crc << 1) ^ 0x04c11db7
                } else {
                    crc << 1
                };
            }
            crc
        });
        if crc != u32::from_le_bytes(p[22..26].try_into().unwrap()) {
            continue;
        }
        let samples = u64::from_le_bytes(p[6..14].try_into().unwrap());
        if samples > 0 && samples != u64::MAX {
            return Ok(samples);
        }
    }
    Err("Ogg requires a complete single-stream EOS page with a valid sample count".into())
}

impl MediaProxy {
    pub(super) async fn prepare_vorbis(
        &self,
        mut source: Value,
        src: Url,
        headers: HeaderMap,
        total: u64,
        apple: bool,
    ) -> Result<Value> {
        let (prefix, _) = fetch(
            &self.shared.client,
            &src,
            &headers,
            0,
            4096.min(total),
            MAX_LAYOUT,
        )
        .await?;
        let mut reader = ogg::PacketReader::new(Cursor::new(prefix));
        let packet = reader
            .read_packet()
            .map_err(|_| "Invalid Ogg identification page")?
            .ok_or("Missing Ogg identification")?;
        if !packet.data.starts_with(b"\x01vorbis") {
            return Ok(source);
        }
        let ident = lewton::header::read_header_ident(&packet.data)
            .map_err(|_| "Invalid Vorbis identification")?;
        let channels = ident.audio_channels as usize;
        let rate = ident.audio_sample_rate;
        source["audioInfo"] = serde_json::json!({"codec":"vorbis", "sourceChannels":channels,
            "sampleRate":rate, "decoder":"platform", "processing":"none", "outputVerified":false,
            "layoutEvidence":if channels <= 8 {"codec-default"} else {"unknown"},
            "spatialOutput":"unverified"});
        if channels <= 8 && !apple {
            return Ok(source);
        }
        if channels == 0 || channels > 18 || rate == 0 || rate > 384000 {
            return Err("Vorbis PCM supports 1-18 channels up to 384 kHz".into());
        }
        let start = total.saturating_sub(TAIL);
        let (tail, _) = fetch(
            &self.shared.client,
            &src,
            &headers,
            start,
            total - start,
            MAX_LAYOUT,
        )
        .await?;
        let samples = final_granule(&tail, packet.stream_serial())?;
        let fold_16 = channels == 16;
        let declared = if fold_16 {
            None
        } else {
            declared_order(&source, channels)?
        };
        let layout_evidence = if fold_16 {
            "application-policy"
        } else if declared.is_some() {
            "provider-declared"
        } else if channels <= 8 {
            "codec-default"
        } else {
            "unknown"
        };
        let (order, mask) = if fold_16 {
            (Some((0..12).collect()), super::surround::MASK)
        } else {
            match declared.or_else(|| standard_order(channels)) {
                Some((order, mask)) => (Some(order), mask),
                None => (Some((0..channels).collect()), 0),
            }
        };
        let output_channels = order.as_ref().map_or(2, Vec::len);
        let align = output_channels as u64 * 3;
        let data_len = samples
            .checked_mul(align)
            .filter(|n| *n <= u64::from(u32::MAX) - 61)
            .ok_or("Vorbis PCM exceeds RIFF limit")?;
        let mut header = b"RIFF".to_vec();
        header.extend_from_slice(&((60 + data_len + data_len % 2) as u32).to_le_bytes());
        header.extend_from_slice(b"WAVEfmt \x28\0\0\0\xfe\xff");
        header.extend_from_slice(&(output_channels as u16).to_le_bytes());
        header.extend_from_slice(&rate.to_le_bytes());
        header.extend_from_slice(&(rate * align as u32).to_le_bytes());
        header.extend_from_slice(&(align as u16).to_le_bytes());
        header.extend_from_slice(&24u16.to_le_bytes());
        header.extend_from_slice(&22u16.to_le_bytes());
        header.extend_from_slice(&24u16.to_le_bytes());
        header.extend_from_slice(&mask.to_le_bytes());
        header.extend_from_slice(&[
            1, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71,
        ]);
        header.extend_from_slice(b"data");
        header.extend_from_slice(&(data_len as u32).to_le_bytes());
        source["audioInfo"]["decoder"] = serde_json::json!("rust-vorbis-pcm");
        source["audioInfo"]["pcmChannels"] = serde_json::json!(output_channels);
        source["audioInfo"]["pcmBits"] = serde_json::json!(24);
        source["audioInfo"]["processing"] = serde_json::json!(if fold_16 {
            "16-to-12-linked-peak"
        } else if mask != 0 {
            "channel-reorder"
        } else {
            "unknown-layout-discrete"
        });
        source["audioInfo"]["layoutEvidence"] = serde_json::json!(layout_evidence);
        if fold_16 {
            source["audioInfo"]["pcmChannelMap"] = serde_json::json!(super::surround::SPEAKERS);
            source["audioInfo"]["channelMask"] = serde_json::json!(mask);
        }
        let layout = Layout {
            rate,
            source_channels: channels,
            serial: packet.stream_serial(),
            samples,
            source_total: total,
            order,
            fold_16,
            header,
            data_len,
        };
        // A separate explicit fallback keeps the primary source fully discrete.
        // No origin credentials enter metadata. The UI reports fallback activation.
        if mask == 0 {
            let mut compatibility = layout.clone();
            compatibility.order = None;
            compatibility.data_len = samples * 6;
            compatibility.header[4..8]
                .copy_from_slice(&((60 + compatibility.data_len) as u32).to_le_bytes());
            compatibility.header[22..24].copy_from_slice(&2u16.to_le_bytes());
            compatibility.header[28..32].copy_from_slice(&(rate * 6).to_le_bytes());
            compatibility.header[32..34].copy_from_slice(&6u16.to_le_bytes());
            compatibility.header[40..44].copy_from_slice(&3u32.to_le_bytes());
            compatibility.header[64..68]
                .copy_from_slice(&(compatibility.data_len as u32).to_le_bytes());
            let mut fallback = source.clone();
            fallback["audioInfo"]["pcmChannels"] = serde_json::json!(2);
            fallback["audioInfo"]["processing"] = serde_json::json!("unknown-layout-equal-mix");
            let session = Arc::new(Session {
                src: src.clone(),
                headers: headers.clone(),
                total: compatibility.total(),
                mime: "audio/wav",
                decoder: Decoder::Vorbis(compatibility),
                policy: Mutex::new(None),
            });
            source["compatibilitySource"] = self.register(fallback, session, "wav")?;
        }
        let session = Arc::new(Session {
            src,
            headers,
            total: layout.total(),
            mime: "audio/wav",
            decoder: Decoder::Vorbis(layout),
            policy: Mutex::new(None),
        });
        let mut prepared = self.register(source, session, "wav")?;
        prepared["playbackDecoder"] = serde_json::json!("rust-vorbis-pcm");
        Ok(prepared)
    }
}

pub(super) async fn stream(
    shared: Arc<Shared>,
    session: Arc<Session>,
    layout: Layout,
    start: u64,
    end: u64,
) -> Result<Body> {
    if end < HEADER {
        return Ok(Body::from(
            layout.header[start as usize..=end as usize].to_vec(),
        ));
    }
    if start >= HEADER + layout.data_len {
        return Ok(Body::from(vec![0]));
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
        let reader = RemoteReader::new(
            shared,
            session,
            runtime,
            sender.clone(),
            layout.source_total,
        );
        if let Err(error) = decode(reader, &layout, start, end, &sender) {
            #[cfg(debug_assertions)]
            eprintln!("Vorbis PCM stream [{start}-{end}] failed: {error}");
            let _ = sender.blocking_send(Err(error));
        }
    });
    Ok(Body::from_stream(
        async_stream::stream! { while let Some(chunk) = receiver.recv().await { yield chunk; } },
    ))
}

fn decode(
    reader: RemoteReader,
    layout: &Layout,
    start: u64,
    end: u64,
    sender: &mpsc::Sender<Chunk>,
) -> io::Result<()> {
    let send = |bytes: Vec<u8>| {
        sender
            .blocking_send(Ok(Bytes::from(bytes)))
            .map_err(|_| io::Error::other("PCM cancelled"))
    };
    if start < HEADER {
        send(layout.header[start as usize..].to_vec())?;
    }
    let mut decoder = OggStreamReader::new(reader).map_err(io::Error::other)?;
    if decoder.ident_hdr.audio_channels as usize != layout.source_channels
        || decoder.ident_hdr.audio_sample_rate != layout.rate
        || decoder.stream_serial() != layout.serial
    {
        return Err(io::Error::other("Vorbis layout changed"));
    }
    if layout.fold_16 {
        return decode_surround(decoder, layout, start, end, sender);
    }
    let mut cursor = start.max(HEADER);
    let pcm_end = end.min(HEADER + layout.data_len - 1);
    let target = (cursor - HEADER) / layout.align();
    let seek = target.saturating_sub(u64::from(layout.rate) * 2);
    let mut sequential = 0u64;
    // Anchor once after preroll. Later Ogg page granules can disagree with
    // decoded packet lengths (observed in Galaxy 7.1.4); re-anchoring every
    // packet turns otherwise continuous PCM into a gap at a page boundary.
    // Count decoded frames after the anchor, as for sequential playback.
    let mut seek_position = None;
    if seek > 0 {
        decoder.seek_absgp_pg(seek).map_err(io::Error::other)?;
    }
    while cursor <= pcm_end {
        if sender.is_closed() {
            return Err(io::Error::other("PCM cancelled"));
        }
        let packet: Vec<Vec<f32>> = decoder
            .read_dec_packet_generic()
            .map_err(io::Error::other)?
            .ok_or_else(|| io::Error::other("Truncated Vorbis PCM"))?;
        if decoder.stream_serial() != layout.serial || packet.len() != layout.source_channels {
            return Err(io::Error::other("Chained or changed Vorbis stream"));
        }
        let frames = packet[0].len();
        if frames == 0 {
            continue;
        }
        if packet.iter().any(|ch| ch.len() != frames) {
            return Err(io::Error::other("Unequal Vorbis channels"));
        }
        let sample_start = if seek == 0 {
            sequential
        } else if let Some(position) = seek_position {
            position
        } else {
            let Some(gp) = decoder.get_last_absgp() else {
                continue;
            };
            gp.checked_sub(frames as u64)
                .ok_or_else(|| io::Error::other("Invalid Vorbis granule"))?
        };
        seek_position = Some(sample_start + frames as u64);
        sequential += frames as u64;
        let packet_start = HEADER + sample_start * layout.align();
        let packet_end =
            HEADER + (sample_start + frames as u64).min(layout.samples) * layout.align();
        if packet_end <= cursor {
            continue;
        }
        if packet_start > cursor {
            return Err(io::Error::other("Vorbis seek left a PCM gap"));
        }
        let mut pcm = Vec::with_capacity(frames * layout.align() as usize);
        for frame in 0..frames {
            if let Some(order) = &layout.order {
                for ch in order {
                    write_i24(&mut pcm, packet[*ch][frame]);
                }
            } else {
                let mono = packet.iter().map(|ch| ch[frame] as f64).sum::<f64>()
                    / layout.source_channels as f64;
                write_i24(&mut pcm, mono as f32);
                write_i24(&mut pcm, mono as f32);
            }
        }
        let next = packet_end.min(pcm_end + 1);
        send(pcm[(cursor - packet_start) as usize..(next - packet_start) as usize].to_vec())?;
        cursor = next;
    }
    if end >= HEADER + layout.data_len {
        send(vec![0])?;
    }
    Ok(())
}

fn decode_surround(
    mut decoder: OggStreamReader<RemoteReader>,
    layout: &Layout,
    start: u64,
    end: u64,
    sender: &mpsc::Sender<Chunk>,
) -> io::Result<()> {
    let mut cursor = start.max(HEADER);
    let pcm_end = end.min(HEADER + layout.data_len - 1);
    let target = (cursor - HEADER) / layout.align();
    // Two seconds restore Vorbis overlap AND the finite 100 ms limiter history.
    // Process skipped packets too; skipping DSP would change gain after a seek.
    let seek = target.saturating_sub(u64::from(layout.rate) * 2);
    if seek > 0 {
        decoder.seek_absgp_pg(seek).map_err(io::Error::other)?;
    }
    let mut position = if seek == 0 { Some(0u64) } else { None };
    let mut renderer = None;
    let mut bytes = Vec::with_capacity(64 * 1024);
    let mut pcm = Vec::with_capacity(layout.align() as usize);
    let mut emit = |index: u64, frame: super::surround::Frame| -> io::Result<bool> {
        let a = HEADER + index * layout.align();
        let b = a + layout.align();
        if b <= cursor {
            return Ok(false);
        }
        if a > cursor {
            return Err(io::Error::other("Vorbis seek left a PCM gap"));
        }
        pcm.clear();
        for sample in frame {
            write_i24(&mut pcm, sample);
        }
        let next = b.min(pcm_end + 1);
        bytes.extend_from_slice(&pcm[(cursor - a) as usize..(next - a) as usize]);
        cursor = next;
        let done = cursor > pcm_end;
        if bytes.len() >= 64 * 1024 || done {
            sender
                .blocking_send(Ok(Bytes::from(std::mem::take(&mut bytes))))
                .map_err(|_| io::Error::other("PCM cancelled"))?;
        }
        Ok(done)
    };
    let mut done = false;
    while !done && position.is_none_or(|p| p < layout.samples) {
        if sender.is_closed() {
            return Err(io::Error::other("PCM cancelled"));
        }
        let Some(packet): Option<Vec<Vec<f32>>> = decoder
            .read_dec_packet_generic()
            .map_err(io::Error::other)?
        else {
            break;
        };
        if decoder.stream_serial() != layout.serial || packet.len() != 16 {
            return Err(io::Error::other("Chained or changed Vorbis stream"));
        }
        let frames = packet[0].len();
        if packet.iter().any(|ch| ch.len() != frames) {
            return Err(io::Error::other("Unequal Vorbis channels"));
        }
        if frames == 0 {
            continue;
        }
        let sample_start = match position {
            Some(p) => p,
            None => {
                let Some(gp) = decoder.get_last_absgp() else {
                    continue;
                };
                gp.checked_sub(frames as u64)
                    .ok_or_else(|| io::Error::other("Invalid Vorbis granule"))?
            }
        };
        let renderer = renderer
            .get_or_insert_with(|| super::surround::Renderer::new(layout.rate, sample_start));
        let available = (layout.samples.saturating_sub(sample_start) as usize).min(frames);
        for (frame, _) in packet[0].iter().take(available).enumerate() {
            if sender.is_closed() {
                return Err(io::Error::other("PCM cancelled"));
            }
            if let Some((index, output)) =
                renderer.push(std::array::from_fn(|ch| packet[ch][frame]))
            {
                done = emit(index, output)?;
                if done {
                    break;
                }
            }
        }
        position = Some(sample_start + available as u64);
    }
    if !done && let Some(renderer) = &mut renderer {
        while let Some((index, output)) = renderer.drain() {
            if emit(index, output)? {
                done = true;
                break;
            }
        }
    }
    if !done {
        return Err(io::Error::other("Truncated Vorbis PCM"));
    }
    if end >= HEADER + layout.data_len {
        sender
            .blocking_send(Ok(Bytes::from(vec![0])))
            .map_err(|_| io::Error::other("PCM cancelled"))?;
    }
    Ok(())
}
fn write_i24(out: &mut Vec<u8>, value: impl Into<f64>) {
    let value = value.into();
    let value = if value.is_finite() { value } else { 0.0 };
    let sample = (value * 8388608.0).round().clamp(-8388608.0, 8388607.0) as i32;
    out.extend_from_slice(&sample.to_le_bytes()[..3]);
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn mapping_is_explicit_unique_and_sorted() {
        assert!(
            declared_order(&serde_json::json!({}), 12)
                .unwrap()
                .is_none()
        );
        assert!(declared_order(&serde_json::json!({"pcmChannelMap":["FL","FL"]}), 2).is_err());
        assert!(declared_order(&serde_json::json!({"pcmChannelMap":["FL"]}), 2).is_err());
        let (order, mask) = declared_order(&serde_json::json!({"pcmChannelMap":["FR","FL"]}), 2)
            .unwrap()
            .unwrap();
        assert_eq!(order, vec![1, 0]);
        assert_eq!(mask, 3);
    }
    #[test]
    fn quantization_is_bounded_and_sanitizes_nonfinite() {
        let mut out = Vec::new();
        for x in [f32::NAN, f32::INFINITY, -2.0, 2.0] {
            write_i24(&mut out, x);
        }
        assert_eq!(out, [0, 0, 0, 0, 0, 0, 0, 0, 128, 255, 255, 127]);
    }
    #[test]
    fn standard_vorbis_layouts_preserve_all_channels_in_wave_order() {
        for channels in 1..=8 {
            let (order, mask) = standard_order(channels).unwrap();
            let mut indexes = order.clone();
            indexes.sort_unstable();
            assert_eq!(indexes, (0..channels).collect::<Vec<_>>());
            assert_eq!(mask.count_ones() as usize, channels);
        }
        assert_eq!(standard_order(6), Some((vec![0, 2, 1, 5, 3, 4], 0x3f)));
        assert_eq!(
            standard_order(8),
            Some((vec![0, 2, 1, 7, 5, 6, 3, 4], 0x63f))
        );
        assert!(standard_order(12).is_none());
    }
    #[test]
    fn random_tail_is_not_a_duration() {
        assert!(final_granule(&[0; 128], 1).is_err());
    }
}
