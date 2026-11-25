use super::*;
use flacenc::{
    bitsink::ByteSink,
    component::{BitRepr, StreamInfo},
    error::{Verified, Verify},
    source::{Fill, FrameBuf},
};
use mp3lame_encoder::{Bitrate, Builder, FlushGap, InterleavedPcm, MonoPcm, Quality, VbrMode};
use std::io::SeekFrom;
const BLOCK: usize = 4096;

pub(super) enum Encoder {
    Flac(Box<Flac>),
    Mp3(Box<Mp3>),
}
impl Encoder {
    pub fn new(
        out: &mut File,
        target: Target,
        rate: u32,
        channels: usize,
        bits: u32,
        bitrate: Mp3Bitrate,
    ) -> Result<Self, String> {
        Ok(match target {
            Target::Flac => Self::Flac(Box::new(Flac::new(out, rate, channels, bits)?)),
            Target::Mp3 => Self::Mp3(Box::new(Mp3::new(rate, channels, bitrate)?)),
        })
    }
    pub fn push(&mut self, out: &mut File, samples: &[i32]) -> Result<(), String> {
        match self {
            Self::Flac(e) => e.push(out, samples),
            Self::Mp3(e) => e.push(out, samples),
        }
    }
    pub fn finish(self, out: &mut File) -> Result<(), String> {
        match self {
            Self::Flac(e) => e.finish(out),
            Self::Mp3(e) => e.finish(out),
        }
    }
}
pub(super) struct Flac {
    config: Verified<flacenc::config::Encoder>,
    info: StreamInfo,
    buffer: Vec<i32>,
    frame_buffer: FrameBuf,
    sink: ByteSink,
    number: usize,
    channels: usize,
    bits: u32,
}
impl Flac {
    fn new(out: &mut File, rate: u32, channels: usize, bits: u32) -> Result<Self, String> {
        out.write_all(&[b"fLaC".as_slice(), &[0x80, 0, 0, 34], &[0; 34]].concat())
            .map_err(fail)?;
        let mut config = flacenc::config::Encoder::default();
        config.block_size = BLOCK;
        Ok(Self {
            config: config
                .into_verified()
                .map_err(|_| "download_transcode_flac_config")?,
            info: StreamInfo::new(rate as usize, channels, bits as usize).map_err(fail)?,
            buffer: Vec::with_capacity(BLOCK * channels),
            frame_buffer: FrameBuf::with_size(channels, BLOCK).map_err(fail)?,
            sink: ByteSink::new(),
            number: 0,
            channels,
            bits,
        })
    }
    fn push(&mut self, out: &mut File, mut samples: &[i32]) -> Result<(), String> {
        while !samples.is_empty() {
            // Fill exactly one block. Appending a whole packet to a partial
            // block would grow the buffer and move the tail after every frame.
            let count = samples.len().min(BLOCK * self.channels - self.buffer.len());
            self.buffer
                .extend(samples[..count].iter().map(|s| *s >> (32 - self.bits)));
            samples = &samples[count..];
            if self.buffer.len() == BLOCK * self.channels {
                self.frame(out, BLOCK)?;
            }
        }
        Ok(())
    }
    fn frame(&mut self, out: &mut File, count: usize) -> Result<(), String> {
        self.frame_buffer
            .fill_interleaved(&self.buffer[..count * self.channels])
            .map_err(fail)?;
        let frame = flacenc::encode_fixed_size_frame(
            &self.config,
            &self.frame_buffer,
            self.number,
            &self.info,
        )
        .map_err(fail)?;
        self.sink.clear();
        frame.write(&mut self.sink).map_err(fail)?;
        out.write_all(self.sink.as_slice()).map_err(fail)?;
        self.info.update_frame_info(&frame);
        self.number += 1;
        self.buffer.clear();
        Ok(())
    }
    fn finish(mut self, out: &mut File) -> Result<(), String> {
        if !self.buffer.is_empty() {
            self.frame(out, self.buffer.len() / self.channels)?;
        }
        self.info.set_block_sizes(BLOCK, BLOCK).map_err(fail)?;
        self.sink.clear();
        self.info.write(&mut self.sink).map_err(fail)?;
        out.seek(SeekFrom::Start(8)).map_err(fail)?;
        out.write_all(self.sink.as_slice()).map_err(fail)?;
        Ok(())
    }
}
pub(super) struct Mp3 {
    encoder: mp3lame_encoder::Encoder,
    buffer: Vec<u8>,
    channels: usize,
}
impl Mp3 {
    fn new(rate: u32, channels: usize, bitrate: Mp3Bitrate) -> Result<Self, String> {
        if !(1..=2).contains(&channels) {
            return Err("download_transcode_mp3_requires_mono_or_stereo".into());
        }
        let output_rate = if [32000, 44100, 48000].contains(&rate) {
            rate
        } else if rate.is_multiple_of(44100) {
            44100
        } else {
            48000
        };
        let mut builder = Builder::new().ok_or("download_transcode_mp3_init_failed")?;
        builder.set_sample_rate(rate).map_err(fail)?;
        builder
            .set_output_sample_rate(std::num::NonZeroU32::new(output_rate))
            .map_err(fail)?;
        builder.set_num_channels(channels as u8).map_err(fail)?;
        builder.set_quality(Quality::Best).map_err(fail)?;
        builder.set_to_write_vbr_tag(true).map_err(fail)?;
        if bitrate == Mp3Bitrate::V0 {
            builder.set_vbr_mode(VbrMode::Mtrh).map_err(fail)?;
            builder.set_vbr_quality(Quality::Best).map_err(fail)?;
        } else {
            builder.set_vbr_mode(VbrMode::Off).map_err(fail)?;
            builder
                .set_brate(match bitrate {
                    Mp3Bitrate::Cbr192 => Bitrate::Kbps192,
                    Mp3Bitrate::Cbr256 => Bitrate::Kbps256,
                    Mp3Bitrate::Cbr320 => Bitrate::Kbps320,
                    Mp3Bitrate::V0 => unreachable!(),
                })
                .map_err(fail)?;
        }
        Ok(Self {
            encoder: builder.build().map_err(fail)?,
            buffer: Vec::new(),
            channels,
        })
    }
    fn push(&mut self, out: &mut File, samples: &[i32]) -> Result<(), String> {
        // LAME's signed-int entry points accept the full-scale i32 samples from
        // Symphonia and perform bounded resampling internally.
        for chunk in samples.chunks(BLOCK * self.channels) {
            self.buffer.clear();
            self.buffer
                .reserve(mp3lame_encoder::max_required_buffer_size(
                    chunk.len() / self.channels,
                ));
            if self.channels == 1 {
                self.encoder
                    .encode_to_vec(MonoPcm(chunk), &mut self.buffer)
                    .map_err(fail)?;
            } else {
                self.encoder
                    .encode_to_vec(InterleavedPcm(chunk), &mut self.buffer)
                    .map_err(fail)?;
            }
            out.write_all(&self.buffer).map_err(fail)?;
        }
        Ok(())
    }
    fn finish(mut self, out: &mut File) -> Result<(), String> {
        self.buffer.clear();
        self.buffer
            .reserve(mp3lame_encoder::max_required_buffer_size(0));
        self.encoder
            .flush_to_vec::<FlushGap>(&mut self.buffer)
            .map_err(fail)?;
        out.write_all(&self.buffer).map_err(fail)?;
        self.buffer.clear();
        self.buffer.reserve(self.encoder.lame_tag_size());
        self.encoder
            .lame_tag_encode_to_vec(&mut self.buffer)
            .ok_or("download_transcode_mp3_tag_failed")?;
        // No ID3 is emitted here. Replace LAME's reserved first frame with the
        // final Xing/Info seek table and encoder delay/padding before tagging.
        out.rewind().map_err(fail)?;
        out.write_all(&self.buffer).map_err(fail)?;
        Ok(())
    }
}
