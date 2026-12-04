//! Shared Android and Apple AV3A packet decoding and speaker ordering.
use baka_av3a_core::{
    FrameHeader, Profile, decoder::Decoder, model::HyperModel, shaping::LsfCodebooks,
};
use std::sync::{Arc, OnceLock};

pub const MAX_PACKET: usize = 1024 * 1024;
pub const MAX_PCM: usize = 1024 * 16 * 4;

fn layout(profile: Profile) -> Result<(i32, u32, &'static [usize]), String> {
    let Profile::ChannelBed { configuration } = profile else {
        return Err("AV3A object/HOA playback requires an explicit output mapping".into());
    };
    Ok(match configuration {
        0 => (4, 0x4, &[0]),
        1 => (12, 0x3, &[0, 1]),
        2 => (252, 0x3f, &[0, 1, 2, 3, 4, 5]),
        3 => (6396, 0x63f, &[0, 1, 2, 3, 6, 7, 4, 5]),
        7 => (0x140fc, 0x503f, &[0, 1, 2, 3, 4, 5, 6, 7]),
        8 => (0xb40fc, 0x2d03f, &[0, 1, 2, 3, 4, 5, 6, 7, 8, 9]),
        9 => (0x158fc, 0x563f, &[0, 1, 2, 3, 6, 7, 4, 5, 8, 9]),
        10 => (0xb58fc, 0x2d63f, &[0, 1, 2, 3, 6, 7, 4, 5, 8, 9, 10, 11]),
        _ => return Err("Unsupported AV3A speaker layout".into()),
    })
}

pub fn android_layout(profile: Profile) -> Result<(i32, &'static [usize]), String> {
    layout(profile).map(|(android, _, order)| (android, order))
}
pub fn wave_layout(profile: Profile) -> Result<(u32, &'static [usize]), String> {
    layout(profile).map(|(_, wave, order)| (wave, order))
}
pub fn channel_mask(packet: &[u8]) -> Result<i32, String> {
    let header = FrameHeader::validate_crc(packet).map_err(|e| e.to_string())?;
    android_layout(header.profile).map(|layout| layout.0)
}

#[derive(Clone)]
pub struct Assets {
    model: Arc<HyperModel>,
    lsf: Arc<LsfCodebooks>,
}
impl Assets {
    pub fn parse(model: &[u8], lsf: &[u8]) -> Result<Self, String> {
        if model.len() > 32 * 1024 * 1024 || lsf.len() != 43976 {
            return Err("Invalid AV3A model or codebook size".into());
        }
        Ok(Self {
            model: Arc::new(HyperModel::parse(model).map_err(|e| e.to_string())?),
            lsf: Arc::new(LsfCodebooks::parse(lsf).map_err(|e| e.to_string())?),
        })
    }
    pub fn embedded() -> Result<Self, String> {
        static ASSETS: OnceLock<Result<Assets, String>> = OnceLock::new();
        ASSETS
            .get_or_init(|| {
                Self::parse(
                    include_bytes!("../../../../android/app/src/main/assets/av3a/model.bin"),
                    include_bytes!("../../../../android/app/src/main/assets/av3a/lsf.bin"),
                )
            })
            .clone()
    }
}

pub struct PcmDecoder {
    decoder: Decoder,
    pub rate: u32,
    pub channels: usize,
}
impl PcmDecoder {
    pub fn new(assets: &Assets) -> Self {
        Self {
            decoder: Decoder::new(assets.model.clone(), assets.lsf.clone()),
            rate: 0,
            channels: 0,
        }
    }
    pub fn decode(
        &mut self,
        packet: &[u8],
        output: &mut [u8],
        reset: bool,
    ) -> Result<usize, String> {
        if packet.len() > MAX_PACKET || output.len() < MAX_PCM {
            return Err("Invalid AV3A input/output buffer size".into());
        }
        let header = FrameHeader::validate_crc(packet).map_err(|e| e.to_string())?;
        let (_, _, order) = layout(header.profile)?;
        if order.len() != usize::from(header.channels) {
            return Err("Invalid AV3A speaker mapping".into());
        }
        if reset {
            self.decoder.reset();
            self.rate = 0;
            self.channels = 0;
        }
        let pcm = self.decoder.decode(packet).map_err(|e| e.to_string())?;
        if pcm.sample_rate != header.sample_rate
            || pcm.channels != header.channels
            || pcm.samples.len() != FrameHeader::SAMPLES as usize * order.len()
            || pcm.samples.iter().any(|v| !v.is_finite())
        {
            return Err("Invalid or non-finite AV3A PCM layout".into());
        }
        self.rate = pcm.sample_rate;
        self.channels = usize::from(pcm.channels);
        write_pcm(&pcm.samples, self.channels, order, output);
        Ok(pcm.samples.len() * 4)
    }
}

pub fn write_pcm(samples: &[f32], channels: usize, order: &[usize], output: &mut [u8]) {
    if order
        .iter()
        .enumerate()
        .all(|(channel, &source)| channel == source)
    {
        for (bytes, &sample) in output[..samples.len() * 4]
            .as_chunks_mut::<4>()
            .0
            .iter_mut()
            .zip(samples)
        {
            *bytes = sample.to_le_bytes();
        }
    } else {
        for (frame, samples) in samples.chunks_exact(channels).enumerate() {
            for (channel, &source) in order.iter().enumerate() {
                let offset = (frame * channels + channel) * 4;
                output[offset..offset + 4].copy_from_slice(&samples[source].to_le_bytes());
            }
        }
    }
}
