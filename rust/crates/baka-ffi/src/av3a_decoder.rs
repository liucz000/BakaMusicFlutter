//! Stateful AV3A packet decoding on Media3's decoder thread.
use baka_av3a_core::{
    FrameHeader, Profile, decoder::Decoder, model::HyperModel, shaping::LsfCodebooks,
};
use std::sync::Arc;

pub(crate) const MAX_PACKET: usize = 1024 * 1024;
pub(crate) const MAX_PCM: usize = 1024 * 16 * 4;

// Android position-mask PCM is interleaved in ascending mask-bit order.
fn android_layout(profile: Profile) -> Result<(i32, &'static [usize]), String> {
    let Profile::ChannelBed { configuration } = profile else {
        return Err("AV3A object/HOA playback requires an explicit output mapping".into());
    };
    Ok(match configuration {
        0 => (4, &[0]),
        1 => (12, &[0, 1]),
        2 => (252, &[0, 1, 2, 3, 4, 5]),
        3 => (6396, &[0, 1, 2, 3, 6, 7, 4, 5]),
        7 => (0x140fc, &[0, 1, 2, 3, 4, 5, 6, 7]),
        8 => (0xb40fc, &[0, 1, 2, 3, 4, 5, 6, 7, 8, 9]),
        9 => (0x158fc, &[0, 1, 2, 3, 6, 7, 4, 5, 8, 9]),
        10 => (0xb58fc, &[0, 1, 2, 3, 6, 7, 4, 5, 8, 9, 10, 11]),
        _ => return Err("Unsupported AV3A Android speaker layout".into()),
    })
}

pub(crate) fn channel_mask(packet: &[u8]) -> Result<i32, String> {
    let header = FrameHeader::validate_crc(packet).map_err(|e| e.to_string())?;
    android_layout(header.profile).map(|layout| layout.0)
}

#[derive(Clone)]
pub(crate) struct Assets {
    model: Arc<HyperModel>,
    lsf: Arc<LsfCodebooks>,
}

impl Assets {
    pub(crate) fn parse(model: &[u8], lsf: &[u8]) -> Result<Self, String> {
        if model.len() > 32 * 1024 * 1024 || lsf.len() != 43976 {
            return Err("Invalid AV3A model or codebook size".into());
        }
        Ok(Self {
            model: Arc::new(HyperModel::parse(model).map_err(|e| e.to_string())?),
            lsf: Arc::new(LsfCodebooks::parse(lsf).map_err(|e| e.to_string())?),
        })
    }
}

pub(crate) struct PcmDecoder {
    decoder: Decoder,
    pub(crate) rate: u32,
    pub(crate) channels: usize,
}
impl PcmDecoder {
    pub(crate) fn new(assets: &Assets) -> Self {
        Self {
            decoder: Decoder::new(assets.model.clone(), assets.lsf.clone()),
            rate: 0,
            channels: 0,
        }
    }
    pub(crate) fn decode(
        &mut self,
        packet: &[u8],
        output: &mut [u8],
        reset: bool,
    ) -> Result<usize, String> {
        if packet.len() > MAX_PACKET || output.len() < MAX_PCM {
            return Err("Invalid AV3A input/output buffer size".into());
        }
        let header = FrameHeader::validate_crc(packet).map_err(|e| e.to_string())?;
        let (_, channel_order) = android_layout(header.profile)?;
        if channel_order.len() != usize::from(header.channels) {
            return Err("Invalid AV3A Android channel mapping".into());
        }
        if reset {
            self.decoder.reset();
            self.rate = 0;
            self.channels = 0;
        }
        let pcm = self.decoder.decode(packet).map_err(|e| e.to_string())?;
        if pcm.channels == 0 || pcm.channels > 16 || pcm.samples.len() > MAX_PCM / 4 {
            return Err("Invalid AV3A PCM layout".into());
        }
        if pcm.samples.iter().any(|v| !v.is_finite()) {
            return Err("Non-finite AV3A PCM sample".into());
        }
        self.rate = pcm.sample_rate;
        self.channels = usize::from(pcm.channels);
        write_pcm(&pcm.samples, self.channels, channel_order, output);
        Ok(pcm.samples.len() * 4)
    }
}

fn write_pcm(samples: &[f32], channels: usize, order: &[usize], output: &mut [u8]) {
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

#[cfg(test)]
mod tests {
    use super::*;

    fn reference_pcm(samples: &[f32], channels: usize, order: &[usize], output: &mut [u8]) {
        for (frame, samples) in samples.chunks_exact(channels).enumerate() {
            for (channel, &source) in order.iter().enumerate() {
                let offset = (frame * channels + channel) * 4;
                output[offset..offset + 4].copy_from_slice(&samples[source].to_le_bytes());
            }
        }
    }

    #[test]
    fn pcm_bytes_match_original_for_every_android_layout_and_preserve_suffix() {
        for configuration in [0, 1, 2, 3, 7, 8, 9, 10] {
            let (_, order) = android_layout(Profile::ChannelBed { configuration }).unwrap();
            for frames in [0, 1, 127, 1024] {
                let values = [
                    0.,
                    -0.,
                    f32::MIN_POSITIVE,
                    f32::from_bits(1),
                    -1.,
                    1.,
                    f32::MAX,
                ];
                let samples: Vec<_> = (0..frames * order.len())
                    .map(|i| {
                        if i % 3 == 0 {
                            values[i % values.len()]
                        } else {
                            ((i * 7919 % 65537) as f32 - 32768.) / 32768.
                        }
                    })
                    .collect();
                let mut expected = vec![0xab; samples.len() * 4 + 31];
                let mut actual = expected.clone();
                reference_pcm(&samples, order.len(), order, &mut expected);
                write_pcm(&samples, order.len(), order, &mut actual);
                assert_eq!(
                    actual, expected,
                    "configuration={configuration} frames={frames}"
                );
            }
        }
    }

    #[test]
    #[ignore = "manual release host timing; not a device benchmark"]
    fn pcm_serialization_measurement() {
        use std::{hint::black_box, time::Instant};
        type Writer = fn(&[f32], usize, &[usize], &mut [u8]);
        for configuration in [1, 2, 3, 8, 10] {
            let (_, order) = android_layout(Profile::ChannelBed { configuration }).unwrap();
            let samples: Vec<_> = (0..1024 * order.len()).map(|i| i as f32 / 32768.).collect();
            let mut output = vec![0; samples.len() * 4];
            let mut measure = |writer: Writer| {
                let started = Instant::now();
                for _ in 0..10000 {
                    writer(
                        black_box(&samples),
                        order.len(),
                        black_box(order),
                        black_box(&mut output),
                    );
                    black_box(&output);
                }
                started.elapsed().as_micros()
            };
            let mut before = Vec::new();
            let mut after = Vec::new();
            for round in 0..10 {
                let (a, b) = if round % 2 == 0 {
                    (measure(reference_pcm), measure(write_pcm))
                } else {
                    let b = measure(write_pcm);
                    (measure(reference_pcm), b)
                };
                if round >= 3 {
                    before.push(a);
                    after.push(b);
                }
            }
            before.sort_unstable();
            after.sort_unstable();
            eprintln!(
                "AV3A PCM config={configuration} channels={} frames=1024 runs=10000 medianUs: before={} after={}",
                order.len(),
                before[3],
                after[3]
            );
        }
    }

    #[test]
    fn android_masks_distinguish_height_beds_and_reorder_surrounds() {
        for (configuration, channels) in [
            (0, 1),
            (1, 2),
            (2, 6),
            (3, 8),
            (7, 8),
            (8, 10),
            (9, 10),
            (10, 12),
        ] {
            let (mask, order) = android_layout(Profile::ChannelBed { configuration }).unwrap();
            assert_eq!(mask.count_ones(), channels);
            assert_eq!(order.len(), channels as usize);
            let mut unique = order.to_vec();
            unique.sort_unstable();
            assert_eq!(unique, (0..channels as usize).collect::<Vec<_>>());
        }
        assert_eq!(
            android_layout(Profile::ChannelBed { configuration: 10 })
                .unwrap()
                .1,
            &[0, 1, 2, 3, 6, 7, 4, 5, 8, 9, 10, 11]
        );
        assert_ne!(
            android_layout(Profile::ChannelBed { configuration: 3 })
                .unwrap()
                .0,
            android_layout(Profile::ChannelBed { configuration: 7 })
                .unwrap()
                .0
        );
        assert_ne!(
            android_layout(Profile::ChannelBed { configuration: 8 })
                .unwrap()
                .0,
            android_layout(Profile::ChannelBed { configuration: 9 })
                .unwrap()
                .0
        );
        assert!(android_layout(Profile::Objects { count: 2 }).is_err());
        assert!(channel_mask(&[]).is_err());
    }

    #[test]
    fn rejects_missing_and_oversized_assets() {
        assert!(Assets::parse(&[], &[]).is_err());
        assert!(Assets::parse(&[0], &[0; 43976]).is_err());
    }

    #[test]
    #[ignore = "requires caller-supplied AV3A assets and accepted PCM fixtures"]
    fn local_multichannel_interleaving_reset_and_error_history() {
        let root = std::path::PathBuf::from(std::env::var_os("BAKA_AV3A_VALIDATION_ROOT").unwrap());
        let assets = Assets::parse(
            &std::fs::read(root.join("model.bin")).unwrap(),
            &std::fs::read(root.join("lsf.bin")).unwrap(),
        )
        .unwrap();
        let raw = std::fs::read(root.join("mode-matrix/bed-10-240000-nn1.av3a")).unwrap();
        let mut expected = std::fs::read(root.join("mode-matrix/bed-10-240000-nn1.pcm")).unwrap();
        // Independent expected Android speaker order: backs precede sides.
        for frame in expected.as_chunks_mut::<24>().0 {
            let original = *frame;
            for (out, source) in [0, 1, 2, 3, 6, 7, 4, 5, 8, 9, 10, 11]
                .into_iter()
                .enumerate()
            {
                frame[out * 2..out * 2 + 2].copy_from_slice(&original[source * 2..source * 2 + 2]);
            }
        }
        let mut decoder = PcmDecoder::new(&assets);
        let mut output = vec![0; MAX_PCM];
        let mut actual = Vec::new();
        let mut rest = raw.as_slice();
        let first_length = FrameHeader::parse(rest).unwrap().frame_bytes();
        let first = &rest[..first_length];
        let mut first_pcm = Vec::new();
        while !rest.is_empty() {
            let length = FrameHeader::parse(rest).unwrap().frame_bytes();
            let packet = &rest[..length];
            let count = decoder.decode(packet, &mut output, false).unwrap();
            assert_eq!(count, 1024 * 12 * 4);
            if first_pcm.is_empty() {
                first_pcm.extend_from_slice(&output[..count]);
            }
            for bytes in output[..count].as_chunks::<4>().0 {
                let f = f32::from_le_bytes(*bytes);
                actual.extend_from_slice(
                    &((f * 32768.0 + 0.5).floor().clamp(-32768.0, 32767.0) as i16).to_le_bytes(),
                );
            }
            rest = &rest[length..];
        }
        assert_eq!(actual, expected);
        let count = decoder.decode(first, &mut output, true).unwrap();
        assert_eq!(output[..count], first_pcm);
        let mut clean = PcmDecoder::new(&assets);
        clean.decode(first, &mut output, false).unwrap();
        assert!(decoder.decode(&[], &mut output, false).is_err());
        assert!(decoder.decode(first, &mut [], false).is_err());
        let mut reference = vec![0; MAX_PCM];
        clean.decode(first, &mut reference, false).unwrap();
        decoder.decode(first, &mut output, false).unwrap();
        assert_eq!(output, reference);
    }
}
