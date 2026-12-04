//! Android packet adapter: decoding and PCM conversion live in the shared core.
#[cfg(test)]
use baka_av3a_core::{FrameHeader, Profile};
#[cfg(any(target_os = "android", test))]
pub(crate) use baka_proxy::av3a_packet::MAX_PACKET;
pub(crate) use baka_proxy::av3a_packet::{Assets, MAX_PCM, PcmDecoder, channel_mask};
#[cfg(test)]
use baka_proxy::av3a_packet::{android_layout, write_pcm};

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
