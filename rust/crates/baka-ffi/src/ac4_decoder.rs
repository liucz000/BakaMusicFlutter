//! Android packet adapter over the shared playback decoder.
#[cfg(test)]
use baka_ac4_core::Ac4Decoder;
pub(crate) use baka_proxy::ac4_packet::{MAX_PACKET, MAX_PCM, PcmDecoder};

#[cfg(test)]
mod tests {
    use super::*;

    fn packets() -> Vec<&'static [u8]> {
        split_packets(include_bytes!(
            "../../baka-ac4-core/tests/fixtures/p83_iframe_plus5.ac4"
        ))
    }

    fn split_packets(mut source: &[u8]) -> Vec<&[u8]> {
        let mut packets = Vec::new();
        while source.len() >= 4 {
            let short = u16::from_be_bytes([source[2], source[3]]) as usize;
            let mut size = if short == 0xffff {
                7 + u32::from_be_bytes([0, source[4], source[5], source[6]]) as usize
            } else {
                short + 4
            };
            if source[1] == 0x41 {
                size += 2;
            }
            packets.push(&source[..size]);
            source = &source[size..];
        }
        packets
    }

    #[test]
    fn interleaving_preserves_core_samples_and_reset_isolates_history() {
        // Unoptimized upstream frame parsing has large temporary stack frames;
        // match its own debug fuzz harness. Android ships optimized native code.
        std::thread::Builder::new()
            .stack_size(64 * 1024 * 1024)
            .spawn(check_interleaving)
            .unwrap()
            .join()
            .unwrap();
    }

    fn check_interleaving() {
        let packets = packets();
        let mut core = Ac4Decoder::new().unwrap();
        let mut adapter = PcmDecoder::new().unwrap();
        let mut output = vec![0; MAX_PCM];
        let mut first = Vec::new();
        for (index, packet) in packets.iter().enumerate() {
            let reference = core.decode_frame(packet).unwrap().unwrap();
            let count = adapter.decode(packet, &mut output, false).unwrap();
            let expected: Vec<_> = (0..reference.nb_samples)
                .flat_map(|s| {
                    reference
                        .data
                        .iter()
                        .flat_map(move |ch| ch[s].to_le_bytes())
                })
                .collect();
            assert_eq!(output[..count], expected);
            assert_eq!(adapter.rate, reference.sample_rate);
            assert_eq!(
                adapter.android_channel_mask().unwrap(),
                (reference.channel_mask as u32) << 2
            );
            if index == 0 {
                first = expected;
            }
        }
        let count = adapter.decode(packets[0], &mut output, true).unwrap();
        assert_eq!(output[..count], first);
        assert!(
            adapter
                .decode(&[0; MAX_PACKET + 1], &mut output, false)
                .is_err()
        );
        assert!(adapter.decode(packets[0], &mut [0; 1], false).is_err());
    }

    #[test]
    #[ignore = "set BAKA_AC4_IMMERSIVE_DIR to local raw A-JOC acceptance samples"]
    fn ajoc_714_interleaving_height_energy_and_seek_reset() {
        std::thread::Builder::new()
            .stack_size(64 * 1024 * 1024)
            .spawn(|| {
                use baka_ac4_core::AudioKind;
                use baka_ac4_core::ajoc::render::{RenderOptions, SpeakerLayout};
                let root =
                    std::path::PathBuf::from(std::env::var_os("BAKA_AC4_IMMERSIVE_DIR").unwrap());
                for tier in ["dolbyajoc448", "dolbyajoc1500"] {
                    let raw = std::fs::read(root.join(format!("{tier}-first48.ac4"))).unwrap();
                    let packets = split_packets(&raw);
                    assert!(packets.len() >= 48);
                    let mut reference = Ac4Decoder::new().unwrap();
                    reference
                        .set_ajoc_render(Some(RenderOptions::new(SpeakerLayout::Surround714)))
                        .unwrap();
                    let mut adapter = PcmDecoder::new().unwrap();
                    let mut output = vec![0; MAX_PCM];
                    let mut first = Vec::new();
                    let mut energy = [0f64; 12];
                    for (index, packet) in packets.iter().enumerate() {
                        let frame = reference.decode_frame(packet).unwrap().unwrap();
                        assert_eq!(frame.audio_kind, AudioKind::AjocSpeakerFeeds);
                        assert_eq!(frame.channel_mask, 0x2d63f);
                        assert_eq!(frame.data.len(), 12);
                        let count = adapter.decode(packet, &mut output, false).unwrap();
                        assert_eq!(adapter.channels, 12);
                        assert_eq!(adapter.android_channel_mask().unwrap(), 0x2d63f << 2);
                        assert_eq!(count, frame.nb_samples * 12 * 4);
                        for (s, samples) in output[..count].chunks_exact(48).enumerate() {
                            for (ch, bytes) in samples.chunks_exact(4).enumerate() {
                                let value = f32::from_le_bytes(bytes.try_into().unwrap());
                                assert!(value.is_finite());
                                assert_eq!(value, frame.data[ch][s]);
                                energy[ch] += f64::from(value).powi(2);
                            }
                        }
                        if index == 0 {
                            first = output[..count].to_vec();
                        }
                    }
                    assert!(
                        energy[8..].iter().all(|&e| e > 0.),
                        "missing height feeds: {tier}"
                    );
                    let count = adapter.decode(packets[0], &mut output, true).unwrap();
                    assert_eq!(output[..count], first);
                    assert_eq!(adapter.channels, 12);
                    assert!(adapter.decode(&[0; 7], &mut output, false).is_err());
                    let count = adapter.decode(packets[0], &mut output, true).unwrap();
                    assert_eq!(output[..count], first);
                    eprintln!(
                        "{tier}: {} rendered frames; height energy {:?}",
                        packets.len(),
                        &energy[8..]
                    );
                }
            })
            .unwrap()
            .join()
            .unwrap();
    }
}
