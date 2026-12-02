//! Bounded, seekable float WAV over an E-AC-3 MP4 source.
//!
//! Nonsequential PCM reads replay from the beginning. This deliberately retains
//! dependent-substream, JOC metadata and overlap history; seeking costs O(time).
//! Network-backed MediaSource implementations must be used on a blocking worker.
use baka_eac3::{NativeEac3Decoder, OutputInfo, PcmFrame, validate_dec3};
use std::{
    io::{self, Read, Seek, SeekFrom},
    sync::{Arc, Mutex},
};
use symphonia::core::{
    codecs::audio::well_known::CODEC_ID_EAC3,
    common::Limit,
    formats::{
        FormatOptions, FormatReader,
        probe::{Hint, Probe},
    },
    io::{MediaSource, MediaSourceStream},
    meta::MetadataOptions,
};

const MAX_PACKET: usize = 221_192;
const MAX_FRAME_SAMPLES: usize = 1536 * 16;
const HEADER_LEN: u64 = 68;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Eac3Metadata {
    pub sample_rate: u32,
    pub channels: u16,
    pub sample_frames: u64,
    /// Speakers in WAVE channel-mask bit order (the order of emitted PCM).
    pub speakers: Vec<String>,
    pub channel_mask: u32,
    pub is_joc: bool,
}

pub struct Eac3Reader {
    format: Box<dyn FormatReader>,
    source: SharedSource,
    decoder: NativeEac3Decoder,
    track: u32,
    metadata: Eac3Metadata,
    native_labels: Vec<String>,
    permutation: Vec<usize>,
    header: Vec<u8>,
    pcm: Vec<u8>,
    pcm_start: u64,
    position: u64,
    decoded_frames: u64,
    packet_frames: u64,
    coded_frames: u64,
    edit_start: u64,
    trim: u64,
    finished: bool,
    verified_end: bool,
}

impl Eac3Reader {
    pub fn open_media(source: Box<dyn MediaSource>) -> io::Result<Self> {
        Self::try_open_media(source)?.ok_or_else(|| invalid("MP4 has no E-AC-3 audio track"))
    }
    pub fn try_open_media(source: Box<dyn MediaSource>) -> io::Result<Option<Self>> {
        if !source.is_seekable() {
            return Err(invalid("E-AC-3 MP4 source must be seekable"));
        }
        let source = SharedSource(Arc::new(Mutex::new(source)));
        let edits = inspect_edits(&mut source.clone());
        let format = probe_source(source.clone())?;

        let Some(track) = format.tracks().iter().find(|t| {
            t.codec_params
                .as_ref()
                .and_then(|p| p.audio())
                .is_some_and(|p| p.codec == CODEC_ID_EAC3)
        }) else {
            return Ok(None);
        };
        let edits = edits?;
        let params = track.codec_params.as_ref().and_then(|p| p.audio()).unwrap();
        let config = validate_dec3(
            params
                .extra_data
                .as_deref()
                .ok_or_else(|| invalid("Missing E-AC-3 configuration"))?,
        )
        .map_err(io::Error::other)?;
        let rate = config.sample_rate;
        let frames = track
            .num_frames
            .filter(|n| *n > 0)
            .ok_or_else(|| invalid("Missing E-AC-3 sample count"))?;
        // Even mono float PCM must fit RIFF. Bound before decoder arithmetic.
        if frames > (u64::from(u32::MAX) - 60) / 4 {
            return Err(invalid("E-AC-3 PCM exceeds WAV size limit"));
        }
        if track
            .time_base
            .is_none_or(|tb| tb.numer.get() != 1 || tb.denom.get() != rate)
        {
            return Err(invalid("Unsupported E-AC-3 time base"));
        }
        edits.validate_duration(rate, frames)?;
        let edit_start = edits.media_start;
        let presentation_frames = frames - edit_start;
        let track_id = track.id;
        let mut reader = Self {
            format,
            source,
            decoder: NativeEac3Decoder::with_config(config.clone()).map_err(io::Error::other)?,
            track: track_id,
            metadata: Eac3Metadata {
                sample_rate: rate,
                channels: 0,
                sample_frames: presentation_frames,
                speakers: vec![],
                channel_mask: 0,
                is_joc: config.joc,
            },
            native_labels: vec![],
            permutation: vec![],
            header: vec![],
            pcm: vec![],
            pcm_start: 0,
            position: 0,
            decoded_frames: 0,
            packet_frames: 0,
            coded_frames: frames,
            edit_start,
            trim: 0,
            finished: false,
            verified_end: false,
        };
        let frame = reader
            .next_frame()?
            .ok_or_else(|| invalid("No decoded E-AC-3 programme"))?;
        let info = reader
            .decoder
            .output_info()
            .ok_or_else(|| invalid("Missing decoder layout"))?;
        reader.configure(&info)?;
        // Programme signalling and the actual reconstructed session must agree.
        if config.joc != info.is_joc
            || (!info.is_joc && config.channel_count != info.channel_labels.len())
        {
            return Err(invalid(
                "E-AC-3 configuration does not match decoded programme",
            ));
        }
        reader.accept_frame(frame)?;
        reader.header = wave_header(&reader.metadata)?;
        Ok(Some(reader))
    }

    pub fn metadata(&self) -> &Eac3Metadata {
        &self.metadata
    }
    pub fn len(&self) -> u64 {
        HEADER_LEN + self.data_len()
    }
    fn align(&self) -> u64 {
        u64::from(self.metadata.channels) * 4
    }
    fn data_len(&self) -> u64 {
        self.metadata.sample_frames * self.align()
    }

    fn configure(&mut self, info: &OutputInfo) -> io::Result<()> {
        if info.sample_rate != self.metadata.sample_rate {
            return Err(invalid("E-AC-3 sample rate changed"));
        }
        let (mask, order, speakers) = wave_order(&info.channel_labels)?;
        self.native_labels = info.channel_labels.clone();
        self.permutation = order;
        self.metadata.channels = speakers.len() as u16;
        self.metadata.speakers = speakers;
        self.metadata.channel_mask = mask;
        self.metadata.is_joc = info.is_joc;
        // Base synthesis overlap is part of the ordinary codec PCM timeline.
        // The QMF timeline already aligns reconstruction. Only the linked-gain
        // output delay (and matching EOS tail) is trimmed, never causal609.
        self.trim = self.edit_start + info.presentation_trim_samples as u64;
        Ok(())
    }

    fn rewind(&mut self) -> io::Result<()> {
        self.format = probe_source(self.source.clone())?;
        self.decoder.reset().map_err(io::Error::other)?;
        self.pcm.clear();
        self.decoded_frames = 0;
        self.packet_frames = 0;
        self.finished = false;
        self.verified_end = false;
        Ok(())
    }

    fn next_frame(&mut self) -> io::Result<Option<PcmFrame>> {
        let mut packet_budget = 256usize;
        loop {
            if let Some(frame) = self.decoder.receive_frame() {
                return Ok(Some(frame));
            }
            if self.finished {
                return Ok(None);
            }
            packet_budget = packet_budget
                .checked_sub(1)
                .ok_or_else(|| invalid("E-AC-3 decode progress exceeds packet bound"))?;
            let Some(packet) = self.format.next_packet().map_err(io::Error::other)? else {
                if self.packet_frames != self.coded_frames {
                    return Err(io::Error::new(
                        io::ErrorKind::UnexpectedEof,
                        "E-AC-3 ended before declared duration",
                    ));
                }
                self.decoder.finish().map_err(io::Error::other)?;
                self.finished = true;
                continue;
            };
            if packet.track_id != self.track {
                continue;
            }
            let pts = u64::try_from(packet.pts.get())
                .map_err(|_| invalid("Negative E-AC-3 timestamp"))?;
            let duration = packet.dur.get();
            if packet.data.is_empty()
                || packet.data.len() > MAX_PACKET
                || duration == 0
                || packet.trim_start.get() != 0
                || packet.trim_end.get() != 0
                || pts != self.packet_frames
                || packet.dts != packet.pts
            {
                return Err(invalid("Invalid E-AC-3 packet size or timeline"));
            }
            self.packet_frames = self
                .packet_frames
                .checked_add(duration)
                .filter(|n| *n <= self.coded_frames)
                .ok_or_else(|| invalid("E-AC-3 packet exceeds declared duration"))?;
            self.decoder
                .push_bytes(&packet.data)
                .map_err(io::Error::other)?;
        }
    }

    fn accept_frame(&mut self, frame: PcmFrame) -> io::Result<()> {
        let channels = self.native_labels.len();
        if frame.sample_rate != self.metadata.sample_rate
            || frame.channel_labels != self.native_labels
            || frame.sample_count == 0
            || frame.interleaved_f32.len() > MAX_FRAME_SAMPLES
            || frame.sample_count.checked_mul(channels) != Some(frame.interleaved_f32.len())
            || u64::try_from(frame.pts_samples).ok() != Some(self.decoded_frames)
            || frame.interleaved_f32.iter().any(|v| !v.is_finite())
        {
            return Err(invalid("Invalid E-AC-3 decoded PCM layout or timeline"));
        }
        let start = self.decoded_frames;
        self.decoded_frames = start
            .checked_add(frame.sample_count as u64)
            .ok_or_else(|| invalid("E-AC-3 PCM timestamp overflow"))?;
        if self.decoded_frames > self.metadata.sample_frames + self.trim + 1536 {
            return Err(invalid("E-AC-3 decoder exceeded declared duration"));
        }
        let first = self
            .trim
            .saturating_sub(start)
            .min(frame.sample_count as u64) as usize;
        let last = (self.metadata.sample_frames + self.trim)
            .saturating_sub(start)
            .min(frame.sample_count as u64) as usize;
        self.pcm.clear();
        self.pcm_start = start.saturating_sub(self.trim) * self.align();
        for samples in frame.interleaved_f32[first * channels..last.max(first) * channels]
            .chunks_exact(channels)
        {
            for &channel in &self.permutation {
                self.pcm.extend_from_slice(&samples[channel].to_le_bytes());
            }
        }
        Ok(())
    }

    fn verify_end(&mut self) -> io::Result<()> {
        if self.verified_end {
            return Ok(());
        }
        while let Some(frame) = self.next_frame()? {
            self.accept_frame(frame)?;
        }
        if self.decoded_frames < self.metadata.sample_frames + self.trim {
            return Err(io::Error::new(
                io::ErrorKind::UnexpectedEof,
                "Truncated E-AC-3 PCM tail",
            ));
        }
        self.verified_end = true;
        Ok(())
    }

    /// Reads exact arbitrary byte ranges, including unaligned float samples.
    /// A discontinuous PCM request replays from sample zero rather than losing
    /// inherited spatial metadata by entering midway through a compressed stream.
    pub fn read_at(&mut self, offset: u64, output: &mut [u8]) -> io::Result<usize> {
        if offset >= self.len() || output.is_empty() {
            return Ok(0);
        }
        if offset != self.position {
            self.rewind()?;
        }
        self.position = offset;
        let target = output.len().min((self.len() - offset) as usize);
        let mut written = 0;
        while written < target {
            if self.position < HEADER_LEN {
                let begin = self.position as usize;
                let size = (HEADER_LEN as usize - begin).min(target - written);
                output[written..written + size].copy_from_slice(&self.header[begin..begin + size]);
                written += size;
                self.position += size as u64;
                continue;
            }
            let desired = self.position - HEADER_LEN;
            if desired >= self.pcm_start && desired < self.pcm_start + self.pcm.len() as u64 {
                let begin = (desired - self.pcm_start) as usize;
                let size = (self.pcm.len() - begin).min(target - written);
                output[written..written + size].copy_from_slice(&self.pcm[begin..begin + size]);
                written += size;
                self.position += size as u64;
            } else if let Some(frame) = self.next_frame()? {
                self.accept_frame(frame)?;
            } else {
                return Err(io::Error::new(
                    io::ErrorKind::UnexpectedEof,
                    "Truncated E-AC-3 PCM",
                ));
            }
        }
        if self.position == self.len() {
            self.verify_end()?;
        }
        Ok(written)
    }
}

fn invalid(message: &'static str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, message)
}

fn wave_order(labels: &[String]) -> io::Result<(u32, Vec<usize>, Vec<String>)> {
    if labels.is_empty() || labels.len() > 16 {
        return Err(invalid("Unsupported E-AC-3 channel count"));
    }
    let mut positioned = Vec::with_capacity(labels.len());
    let mut mask = 0;
    for (index, label) in labels.iter().enumerate() {
        let (bit, canonical) = match label.as_str() {
            "L" | "FL" => (0, "FL"),
            "R" | "FR" => (1, "FR"),
            "C" | "FC" => (2, "FC"),
            "LFE" | "LFE1" => (3, "LFE"),
            "Lb" | "BL" => (4, "BL"),
            "Rb" | "BR" => (5, "BR"),
            "Lc" | "FLC" => (6, "FLC"),
            "Rc" | "FRC" => (7, "FRC"),
            "Cs" | "BC" => (8, "BC"),
            "Ls" | "SL" => (9, "SL"),
            "Rs" | "SR" => (10, "SR"),
            "TFL" => (12, "TFL"),
            "TFC" => (13, "TFC"),
            "TFR" => (14, "TFR"),
            "TBL" => (15, "TBL"),
            "TBC" => (16, "TBC"),
            "TBR" => (17, "TBR"),
            _ => return Err(invalid("Unsupported E-AC-3 speaker label")),
        };
        if mask & (1 << bit) != 0 {
            return Err(invalid("Duplicate E-AC-3 speaker"));
        }
        mask |= 1 << bit;
        positioned.push((bit, index, canonical.to_owned()));
    }
    positioned.sort_by_key(|entry| entry.0);
    Ok((
        mask,
        positioned.iter().map(|e| e.1).collect(),
        positioned.into_iter().map(|e| e.2).collect(),
    ))
}

fn wave_header(info: &Eac3Metadata) -> io::Result<Vec<u8>> {
    let align = info
        .channels
        .checked_mul(4)
        .ok_or_else(|| invalid("WAV alignment overflow"))?;
    let bytes = info
        .sample_frames
        .checked_mul(u64::from(align))
        .filter(|n| *n <= u64::from(u32::MAX) - 60)
        .ok_or_else(|| invalid("E-AC-3 PCM exceeds WAV size limit"))? as u32;
    let byte_rate = info
        .sample_rate
        .checked_mul(u32::from(align))
        .ok_or_else(|| invalid("WAV byte rate overflow"))?;
    let mut out = Vec::with_capacity(68);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&(bytes + 60).to_le_bytes());
    out.extend_from_slice(b"WAVEfmt ");
    out.extend_from_slice(&40u32.to_le_bytes());
    out.extend_from_slice(&0xfffeu16.to_le_bytes());
    out.extend_from_slice(&info.channels.to_le_bytes());
    out.extend_from_slice(&info.sample_rate.to_le_bytes());
    out.extend_from_slice(&byte_rate.to_le_bytes());
    out.extend_from_slice(&align.to_le_bytes());
    out.extend_from_slice(&32u16.to_le_bytes());
    out.extend_from_slice(&22u16.to_le_bytes());
    out.extend_from_slice(&32u16.to_le_bytes());
    out.extend_from_slice(&info.channel_mask.to_le_bytes());
    out.extend_from_slice(&[3, 0, 0, 0, 0, 0, 16, 0, 128, 0, 0, 170, 0, 56, 155, 113]);
    out.extend_from_slice(b"data");
    out.extend_from_slice(&bytes.to_le_bytes());
    Ok(out)
}

#[cfg(test)]
mod tests;

#[derive(Clone)]
struct SharedSource(Arc<Mutex<Box<dyn MediaSource>>>);
impl Read for SharedSource {
    fn read(&mut self, bytes: &mut [u8]) -> io::Result<usize> {
        self.0
            .lock()
            .map_err(|_| io::Error::other("E-AC-3 source lock poisoned"))?
            .read(bytes)
    }
}
impl Seek for SharedSource {
    fn seek(&mut self, position: SeekFrom) -> io::Result<u64> {
        self.0
            .lock()
            .map_err(|_| io::Error::other("E-AC-3 source lock poisoned"))?
            .seek(position)
    }
}
impl MediaSource for SharedSource {
    fn is_seekable(&self) -> bool {
        true
    }
    fn byte_len(&self) -> Option<u64> {
        self.0.lock().ok()?.byte_len()
    }
}
fn probe_source(mut source: SharedSource) -> io::Result<Box<dyn FormatReader>> {
    source.seek(SeekFrom::Start(0))?;
    let mut probe = Probe::default();
    probe.register_format::<symphonia::default::formats::IsoMp4Reader>();
    let mut hint = Hint::new();
    hint.with_extension("m4a");
    probe
        .probe(
            &hint,
            MediaSourceStream::new(Box::new(source), Default::default()),
            FormatOptions::default(),
            MetadataOptions::default()
                .limit_tag_bytes(Limit::Maximum(64 * 1024))
                .limit_visual_bytes(Limit::Maximum(0)),
        )
        .map_err(io::Error::other)
}
// Symphonia currently ignores MP4 edit lists. Reject nonidentity edits rather
// than shift or truncate playback silently. Only atom headers and tiny edit
// payloads are read; compressed media is skipped, never copied or cached.
#[derive(Debug, Default)]
struct Edits {
    timescale: u32,
    durations: Vec<u64>,
    media_start: u64,
}
impl Edits {
    fn validate_duration(&self, rate: u32, frames: u64) -> io::Result<()> {
        if self.durations.is_empty() {
            return Ok(());
        }
        if self.timescale == 0 || rate == 0 || frames == 0 || self.media_start >= frames {
            return Err(invalid("Invalid MP4 edit timescale or sample count"));
        }
        if self.durations.len() != 1 {
            return Err(invalid("Multiple MP4 edits are unsupported"));
        }
        let frames = frames - self.media_start;
        for &duration in &self.durations {
            if duration == 0 {
                return Err(invalid("Invalid MP4 edit duration"));
            }
            // Edit durations use the coarser movie clock. Admit nearest-tick
            // rounding (including exact half ticks), preserving the audio's
            // precise sample count rather than trimming or extending its PCM.
            let movie = u128::from(duration) * u128::from(rate);
            let audio = u128::from(frames) * u128::from(self.timescale);
            if movie.abs_diff(audio) * 2 > u128::from(rate) {
                return Err(invalid("E-AC-3 MP4 timeline edits are unsupported"));
            }
        }
        Ok(())
    }
}
fn inspect_edits(source: &mut SharedSource) -> io::Result<Edits> {
    let length = source
        .byte_len()
        .ok_or_else(|| invalid("Missing MP4 source length"))?;
    fn scan(
        source: &mut SharedSource,
        mut offset: u64,
        end: u64,
        depth: usize,
        budget: &mut usize,
        edits: &mut Edits,
    ) -> io::Result<()> {
        if depth > 4 {
            return Err(invalid("MP4 nesting exceeds bound"));
        }
        while offset < end {
            *budget = budget
                .checked_sub(1)
                .ok_or_else(|| invalid("MP4 atom count exceeds bound"))?;
            if end - offset < 8 {
                return Err(invalid("Truncated MP4 atom header"));
            }
            source.seek(SeekFrom::Start(offset))?;
            let mut header = [0u8; 8];
            source.read_exact(&mut header)?;
            let mut size = u64::from(u32::from_be_bytes(header[..4].try_into().unwrap()));
            let mut header_len = 8;
            if size == 1 {
                let mut large = [0u8; 8];
                source.read_exact(&mut large)?;
                size = u64::from_be_bytes(large);
                header_len = 16;
            } else if size == 0 {
                size = end - offset;
            }
            let next = offset
                .checked_add(size)
                .filter(|n| *n <= end)
                .ok_or_else(|| invalid("MP4 atom exceeds source bounds"))?;
            if size < header_len {
                return Err(invalid("Invalid MP4 atom length"));
            }
            match &header[4..8] {
                b"moov" | b"trak" | b"edts" => {
                    scan(source, offset + header_len, next, depth + 1, budget, edits)?
                }
                b"mvhd" => {
                    let mut fields = [0u8; 24];
                    if size - header_len < 24 {
                        return Err(invalid("Truncated MP4 movie header"));
                    }
                    source.read_exact(&mut fields)?;
                    let range = match fields[0] {
                        0 => 12..16,
                        1 => 20..24,
                        _ => return Err(invalid("Unsupported MP4 movie header")),
                    };
                    edits.timescale = u32::from_be_bytes(fields[range].try_into().unwrap());
                    if edits.timescale == 0 {
                        return Err(invalid("Invalid MP4 movie timescale"));
                    }
                }
                b"elst" => {
                    let length = usize::try_from(size - header_len).map_err(io::Error::other)?;
                    if ![20, 28].contains(&length) {
                        return Err(invalid("Unsupported MP4 edit list"));
                    }
                    let mut edit = vec![0; length];
                    source.read_exact(&mut edit)?;
                    let version = edit[0];
                    if edit[1..4] != [0, 0, 0]
                        || u32::from_be_bytes(edit[4..8].try_into().unwrap()) != 1
                    {
                        return Err(invalid("Unsupported MP4 edit list"));
                    }
                    let media_start = match (version, length) {
                        (0, 20) if edit[16..20] == [0, 1, 0, 0] => {
                            i64::from(i32::from_be_bytes(edit[12..16].try_into().unwrap()))
                        }
                        (1, 28) if edit[24..28] == [0, 1, 0, 0] => {
                            i64::from_be_bytes(edit[16..24].try_into().unwrap())
                        }
                        _ => return Err(invalid("E-AC-3 MP4 timeline edits are unsupported")),
                    };
                    let media_start = u64::try_from(media_start)
                        .map_err(|_| invalid("E-AC-3 MP4 gap edits are unsupported"))?;
                    let duration = if version == 0 {
                        u64::from(u32::from_be_bytes(edit[8..12].try_into().unwrap()))
                    } else {
                        u64::from_be_bytes(edit[8..16].try_into().unwrap())
                    };
                    if duration == 0 {
                        return Err(invalid("Invalid MP4 edit duration"));
                    }
                    if !edits.durations.is_empty() {
                        return Err(invalid("Multiple MP4 edits are unsupported"));
                    }
                    edits.media_start = media_start;
                    edits.durations.push(duration);
                }
                _ => {}
            }
            offset = next;
        }
        Ok(())
    }
    let mut edits = Edits::default();
    scan(source, 0, length, 0, &mut 100_000, &mut edits)?;
    Ok(edits)
}
