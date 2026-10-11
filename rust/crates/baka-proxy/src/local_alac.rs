//! Seekable virtual WAV over original ALAC/FLAC files. No network or music cache.
use std::{
    fs::File,
    io::{self, Read, Seek, SeekFrom},
};
use symphonia::core::{
    audio::SampleBuffer,
    codecs::{CODEC_TYPE_ALAC, CODEC_TYPE_FLAC, Decoder, DecoderOptions},
    formats::{FormatOptions, FormatReader, SeekMode, SeekTo},
    io::{MediaSource, MediaSourceStream},
    meta::{Limit, MetadataOptions},
    probe::{Hint, Probe},
};

/// Bounds an Android asset descriptor, including nonzero provider offsets.
struct OriginalFile {
    file: File,
    base: u64,
    len: u64,
    position: u64,
}
impl Read for OriginalFile {
    fn read(&mut self, data: &mut [u8]) -> io::Result<usize> {
        let size = data
            .len()
            .min(self.len.saturating_sub(self.position) as usize);
        let read = self.file.read(&mut data[..size])?;
        self.position += read as u64;
        Ok(read)
    }
}
impl Seek for OriginalFile {
    fn seek(&mut self, from: SeekFrom) -> io::Result<u64> {
        let next = match from {
            SeekFrom::Start(n) => i128::from(n),
            SeekFrom::Current(n) => i128::from(self.position) + i128::from(n),
            SeekFrom::End(n) => i128::from(self.len) + i128::from(n),
        };
        if next < 0 || next > i128::from(self.len) {
            return Err(io::Error::other("Invalid original-file seek"));
        }
        self.file.seek(SeekFrom::Start(
            self.base
                .checked_add(next as u64)
                .ok_or_else(|| io::Error::other("Asset offset overflow"))?,
        ))?;
        self.position = next as u64;
        Ok(self.position)
    }
}
impl MediaSource for OriginalFile {
    fn is_seekable(&self) -> bool {
        true
    }
    fn byte_len(&self) -> Option<u64> {
        Some(self.len)
    }
}

pub struct AlacReader {
    format: Box<dyn FormatReader>,
    decoder: Box<dyn Decoder>,
    track: u32,
    rate: u32,
    channels: u16,
    bits: u16,
    frames: u64,
    header: Vec<u8>,
    pcm: Vec<u8>,
    pcm_start: u64,
    position: u64,
}
impl AlacReader {
    /// None means a different codec: leave it to the existing platform source.
    pub fn open(mut file: File, base: u64, length: Option<u64>) -> io::Result<Option<Self>> {
        let total = file.metadata()?.len();
        let len = length.unwrap_or(total.saturating_sub(base));
        if base.checked_add(len).is_none_or(|end| end > total) {
            return Err(io::Error::other("Invalid asset bounds"));
        }
        file.seek(SeekFrom::Start(base))?;
        let mut signature = [0; 12];
        if len < 12 || file.read(&mut signature)? < 12 {
            return Ok(None);
        }
        let flac = &signature[..4] == b"fLaC";
        if !flac && &signature[4..8] != b"ftyp" {
            return Ok(None);
        }
        if flac {
            if len < 42 || signature[4] & 127 != 0 || signature[5..8] != [0, 0, 34] {
                return Err(io::Error::other("Invalid FLAC STREAMINFO"));
            }
            let mut stream_info = [0u8; 30];
            file.read_exact(&mut stream_info)?;
            let max_frame = u32::from_be_bytes([0, stream_info[3], stream_info[4], stream_info[5]]);
            if max_frame != 0 && max_frame <= 32768 {
                return Ok(None);
            }
        }
        file.seek(SeekFrom::Start(base))?;
        let input = MediaSourceStream::new(
            Box::new(OriginalFile {
                file,
                base,
                len,
                position: 0,
            }),
            Default::default(),
        );
        let mut hint = Hint::new();
        hint.with_extension(if flac { "flac" } else { "m4a" });
        let mut probe = Probe::default();
        probe.register_all::<symphonia::default::formats::IsoMp4Reader>();
        probe.register_all::<symphonia::default::formats::FlacReader>();
        let format = probe
            .format(
                &hint,
                input,
                &FormatOptions::default(),
                &MetadataOptions {
                    limit_metadata_bytes: Limit::Maximum(64 * 1024),
                    limit_visual_bytes: Limit::Maximum(0),
                },
            )
            .map_err(io::Error::other)?
            .format;
        let Some(track) = format.tracks().iter().find(|t| {
            t.codec_params.codec
                == if flac {
                    CODEC_TYPE_FLAC
                } else {
                    CODEC_TYPE_ALAC
                }
        }) else {
            return Ok(None);
        };
        let params = &track.codec_params;
        // MP4's generic codec parameters omit ALAC channels/bit depth. Use the
        // codec cookie and decoder's validated signal layout, not the suffix.
        let source_bits = if flac {
            params
                .bits_per_sample
                .filter(|bits| (4..=32).contains(bits))
                .ok_or_else(|| io::Error::other("Unsupported FLAC bit depth"))? as u16
        } else {
            let cookie = params
                .extra_data
                .as_deref()
                .ok_or_else(|| io::Error::other("Missing ALAC configuration"))?;
            if ![24, 48].contains(&cookie.len()) {
                return Err(io::Error::other("Invalid ALAC configuration"));
            }
            let frame_length = u32::from_be_bytes(cookie[..4].try_into().unwrap());
            let bits = u16::from(cookie[5]);
            if frame_length == 0 || frame_length > 65536 || ![16, 20, 24, 32].contains(&bits) {
                return Err(io::Error::other("Unsupported ALAC frame layout"));
            }
            bits
        };
        let decoder = symphonia::default::get_codecs()
            .make(params, &DecoderOptions::default())
            .map_err(io::Error::other)?;
        let signal = if flac {
            symphonia::core::audio::SignalSpec::new(
                params
                    .sample_rate
                    .ok_or_else(|| io::Error::other("Missing FLAC sample rate"))?,
                params
                    .channels
                    .ok_or_else(|| io::Error::other("Missing FLAC channels"))?,
            )
        } else {
            *decoder.last_decoded().spec()
        };
        let rate = signal.rate;
        let channels = signal.channels.count() as u16;
        let bits = (source_bits.div_ceil(8) * 8).max(16);
        let frames = params
            .n_frames
            .ok_or_else(|| io::Error::other("Missing ALAC sample count"))?;
        if rate == 0
            || rate > 768000
            || !(1..=8).contains(&channels)
            || frames == 0
            || params
                .time_base
                .is_none_or(|tb| tb.numer != 1 || tb.denom != rate)
        {
            return Err(io::Error::other("Unsupported ALAC PCM layout or time base"));
        }
        let align = channels * (bits / 8);
        let data = frames
            .checked_mul(u64::from(align))
            .filter(|n| *n < u32::MAX as u64 - 68)
            .ok_or_else(|| io::Error::other("ALAC PCM exceeds WAV limit"))?;
        let header = wave_header(rate, channels, bits, data, signal.channels.bits() as u32);
        Ok(Some(Self {
            track: track.id,
            rate,
            channels,
            bits,
            frames,
            header,
            decoder,
            format,
            pcm: vec![],
            pcm_start: 0,
            position: 0,
        }))
    }
    pub fn len(&self) -> u64 {
        self.header.len() as u64 + self.frames * self.align() + (self.frames * self.align()) % 2
    }
    pub fn is_empty(&self) -> bool {
        false
    }
    fn align(&self) -> u64 {
        u64::from(self.channels * (self.bits / 8))
    }
    pub fn read_at(&mut self, position: u64, data: &mut [u8]) -> io::Result<usize> {
        if position >= self.len() || data.is_empty() {
            return Ok(0);
        }
        if position != self.position {
            let sample = position.saturating_sub(self.header.len() as u64) / self.align();
            self.format
                .seek(
                    SeekMode::Accurate,
                    SeekTo::TimeStamp {
                        ts: sample,
                        track_id: self.track,
                    },
                )
                .map_err(io::Error::other)?;
            self.decoder.reset();
            self.pcm.clear();
        }
        self.position = position;
        let target = data.len().min((self.len() - position) as usize);
        let mut written = 0;
        while written < target {
            if self.position < self.header.len() as u64 {
                let start = self.position as usize;
                let count = (self.header.len() - start).min(target - written);
                data[written..written + count].copy_from_slice(&self.header[start..start + count]);
                self.position += count as u64;
                written += count;
                continue;
            }
            let desired = self.position - self.header.len() as u64;
            if desired == self.frames * self.align() {
                data[written] = 0;
                written += 1;
                self.position += 1;
                continue;
            }
            if desired >= self.pcm_start && desired < self.pcm_start + self.pcm.len() as u64 {
                let start = (desired - self.pcm_start) as usize;
                let count = (self.pcm.len() - start).min(target - written);
                data[written..written + count].copy_from_slice(&self.pcm[start..start + count]);
                self.position += count as u64;
                written += count;
                continue;
            }
            let packet = self.format.next_packet().map_err(io::Error::other)?;
            if packet.track_id() != self.track {
                continue;
            }
            // ALAC timestamps are sample frames. Reject gaps instead of emitting wrong audio.
            let packet_start = packet
                .ts()
                .checked_mul(self.align())
                .ok_or_else(|| io::Error::other("ALAC timestamp overflow"))?;
            let decoded = self.decoder.decode(&packet).map_err(io::Error::other)?;
            if decoded.spec().rate != self.rate
                || decoded.spec().channels.count() != self.channels as usize
            {
                return Err(io::Error::other("ALAC layout changed"));
            }
            let mut buffer = SampleBuffer::<i32>::new(decoded.capacity() as u64, *decoded.spec());
            buffer.copy_interleaved_ref(decoded);
            self.pcm.clear();
            for sample in buffer.samples() {
                self.pcm
                    .extend_from_slice(&sample.to_le_bytes()[4 - (self.bits / 8) as usize..]);
            }
            self.pcm_start = packet_start;
            if packet_start > desired {
                return Err(io::Error::other("ALAC seek left a PCM gap"));
            }
        }
        Ok(written)
    }
}
fn wave_header(rate: u32, channels: u16, bits: u16, data: u64, mask: u32) -> Vec<u8> {
    let extended = channels > 2;
    let align = channels * (bits / 8);
    let mut out = vec![];
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(
        &((if extended { 60 } else { 36 }) + data as u32 + (data % 2) as u32).to_le_bytes(),
    );
    out.extend_from_slice(b"WAVEfmt ");
    out.extend_from_slice(&(if extended { 40u32 } else { 16 }).to_le_bytes());
    out.extend_from_slice(&(if extended { 0xfffeu16 } else { 1 }).to_le_bytes());
    out.extend_from_slice(&channels.to_le_bytes());
    out.extend_from_slice(&rate.to_le_bytes());
    out.extend_from_slice(&(rate * u32::from(align)).to_le_bytes());
    out.extend_from_slice(&align.to_le_bytes());
    out.extend_from_slice(&bits.to_le_bytes());
    if extended {
        out.extend_from_slice(&22u16.to_le_bytes());
        out.extend_from_slice(&bits.to_le_bytes());
        out.extend_from_slice(&mask.to_le_bytes());
        out.extend_from_slice(&[1, 0, 0, 0, 0, 0, 16, 0, 128, 0, 0, 170, 0, 56, 155, 113]);
    }
    out.extend_from_slice(b"data");
    out.extend_from_slice(&(data as u32).to_le_bytes());
    out
}
