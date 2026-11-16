//! Bounded streaming download conversion. No subprocess, FFmpeg or full PCM file.
mod encode;
use std::{
    fs::File,
    io::{Seek, Write},
    path::Path,
};
use symphonia::core::{
    codecs::audio::{AudioDecoderOptions, well_known::*},
    common::Limit,
    formats::{FormatOptions, probe::Hint},
    io::MediaSourceStream,
    meta::MetadataOptions,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Target {
    Flac,
    Mp3,
}
impl Target {
    pub fn extension(self) -> &'static str {
        match self {
            Self::Flac => "flac",
            Self::Mp3 => "mp3",
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Mode {
    #[default]
    Off,
    Auto,
}
impl Mode {
    pub fn parse(value: &str) -> Result<Self, String> {
        match value {
            "off" => Ok(Self::Off),
            "auto" => Ok(Self::Auto),
            _ => Err("download_transcode_invalid_mode".into()),
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Mp3Bitrate {
    Cbr192,
    Cbr256,
    Cbr320,
    #[default]
    V0,
}
impl Mp3Bitrate {
    pub fn parse(value: &str) -> Result<Self, String> {
        match value {
            "192k" => Ok(Self::Cbr192),
            "256k" => Ok(Self::Cbr256),
            "320k" => Ok(Self::Cbr320),
            "v0" => Ok(Self::V0),
            _ => Err("download_transcode_invalid_bitrate".into()),
        }
    }
}

/// Desktop reference: BakaMusic src/common/audio-transcode.ts at e11c352e.
/// Ordinary native containers, unknown codecs and surround/object audio stay
/// untouched. Only supported codecs in ambiguous MP4 containers are converted.
pub fn is_transcodable_container(input: &Path) -> bool {
    input.extension().and_then(|e| e.to_str()).is_some_and(|e| {
        ["mp4", "m4a", "m4b", "m4r"]
            .iter()
            .any(|ext| e.eq_ignore_ascii_case(ext))
    })
}
fn resolve_target(codec: symphonia::core::codecs::audio::AudioCodecId) -> Option<Target> {
    match codec {
        CODEC_ID_ALAC
        | CODEC_ID_FLAC
        | CODEC_ID_WAVPACK
        | CODEC_ID_MONKEYS_AUDIO
        | CODEC_ID_TTA
        | CODEC_ID_PCM_S8
        | CODEC_ID_PCM_U8
        | CODEC_ID_PCM_S16LE
        | CODEC_ID_PCM_S16BE
        | CODEC_ID_PCM_U16LE
        | CODEC_ID_PCM_U16BE
        | CODEC_ID_PCM_S24LE
        | CODEC_ID_PCM_S24BE
        | CODEC_ID_PCM_U24LE
        | CODEC_ID_PCM_U24BE
        | CODEC_ID_PCM_S32LE
        | CODEC_ID_PCM_S32BE
        | CODEC_ID_PCM_U32LE
        | CODEC_ID_PCM_U32BE => Some(Target::Flac),
        CODEC_ID_AAC | CODEC_ID_MP3 => Some(Target::Mp3),
        _ => None,
    }
}

fn fail(_: impl std::fmt::Display) -> String {
    "download_transcode_codec_failed".into()
}

/// Returns the actual target after codec inspection, or None for a preserved
/// source. Output is caller-owned staging; publication stays task-bound.
pub fn convert(
    input: &Path,
    output: &mut File,
    mode: Mode,
    bitrate: Mp3Bitrate,
    mut check: impl FnMut() -> Result<(), String>,
    mut progress: impl FnMut(u64, u64),
) -> Result<Option<Target>, String> {
    check()?;
    if mode != Mode::Auto || !is_transcodable_container(input) {
        return Ok(None);
    }
    let file = File::open(input).map_err(fail)?;
    let stream = MediaSourceStream::new(Box::new(file), Default::default());
    let mut hint = Hint::new();
    // m4b/m4r and case variants share the same demuxer.
    hint.with_extension("m4a");
    let mut format = symphonia::default::get_probe()
        .probe(
            &hint,
            stream,
            FormatOptions::default(),
            MetadataOptions::default()
                .limit_tag_bytes(Limit::Maximum(1024 * 1024))
                .limit_visual_bytes(Limit::Maximum(0)),
        )
        .map_err(fail)?;
    let Some(track) = format
        .tracks()
        .iter()
        .find(|t| t.codec_params.as_ref().and_then(|p| p.audio()).is_some())
    else {
        return Ok(None);
    };
    let params = track.codec_params.as_ref().unwrap().audio().unwrap();
    let Some(target) = resolve_target(params.codec) else {
        return Ok(None);
    };
    let id = track.id;
    let expected = track.num_frames.unwrap_or(0);
    let bits = if params.codec == CODEC_ID_ALAC {
        params
            .extra_data
            .as_deref()
            .and_then(|d| d.get(5))
            .copied()
            .map(u32::from)
            .ok_or("download_transcode_missing_alac_cookie")?
    } else {
        params.bits_per_sample.unwrap_or(24)
    };
    if !(8..=24).contains(&bits) && target == Target::Flac {
        return Err("download_transcode_unsupported_bit_depth".into());
    }
    let mut decoder = symphonia::default::get_codecs()
        .make_audio_decoder(params, &AudioDecoderOptions::default())
        .map_err(fail)?;
    let mut encoder = None;
    let mut spec = None;
    let mut samples = Vec::<i32>::new();
    let mut frames = 0u64;
    while let Some(packet) = format.next_packet().map_err(fail)? {
        check()?;
        if packet.track_id != id {
            continue;
        }
        let audio = decoder.decode(&packet).map_err(fail)?;
        let current = audio.spec().clone();
        let channels = current.channels().count();
        if current.rate() == 0
            || current.rate() > 384000
            || !(1..=8).contains(&channels)
            || audio.frames() > 65536
        {
            return Err("download_transcode_invalid_layout".into());
        }
        if let Some(previous) = &spec {
            if previous != &current {
                return Err("download_transcode_layout_changed".into());
            }
        } else {
            encoder = Some(encode::Encoder::new(
                output,
                target,
                current.rate(),
                channels,
                bits,
                bitrate,
            )?);
            spec = Some(current);
        }
        audio.copy_to_vec_interleaved(&mut samples);
        encoder.as_mut().unwrap().push(output, &samples)?;
        frames = frames
            .checked_add(audio.frames() as u64)
            .ok_or("download_transcode_too_long")?;
        if frames > 384000 * 60 * 60 * 24 {
            return Err("download_transcode_too_long".into());
        }
        progress(frames, expected);
    }
    check()?;
    if frames == 0 {
        return Err("download_transcode_empty_audio".into());
    }
    encoder
        .ok_or("download_transcode_empty_audio")?
        .finish(output)?;
    output.flush().map_err(fail)?;
    output.sync_all().map_err(fail)?;
    output.rewind().map_err(fail)?;
    check()?;
    Ok(Some(target))
}

#[cfg(test)]
mod tests;
