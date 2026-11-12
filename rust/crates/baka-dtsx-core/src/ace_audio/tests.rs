use super::*;

struct Bits(Vec<bool>);
impl Bits {
    fn put(&mut self, value: u32, width: u32) {
        self.0
            .extend((0..width).rev().map(|i| value & (1 << i) != 0));
    }
    fn unary(&mut self, value: u32, count: u32, bit: u32) {
        for _ in 0..value {
            self.put(bit, 1);
        }
        if value + 1 < count {
            self.put(bit ^ 1, 1);
        }
    }
    fn vlc(&mut self, mut value: u32, widths: &[u32]) {
        for (index, &width) in widths.iter().enumerate() {
            if value < 1 << width {
                self.unary(index as u32, widths.len() as u32, 0);
                self.put(value, width);
                return;
            }
            value -= 1 << width;
        }
        panic!("test VLC overflow");
    }
    fn bytes(self) -> Vec<u8> {
        let mut result = vec![0; self.0.len().div_ceil(8)];
        for (i, bit) in self.0.into_iter().enumerate() {
            result[i / 8] |= u8::from(bit) << (7 - i % 8);
        }
        result
    }
}
fn lfe_noise() -> Vec<u8> {
    let mut bits = Bits(Vec::new());
    bits.put(0, 1); // resolution 8 (uniform alphabet 3)
    bits.put(0, 2); // no predictor
    bits.put(61, 6); // nonzero synthetic noise
    bits.bytes()
}
fn packet(sync: bool, composition: u32, rate: u32, mode: u32, id: u32, bad: bool) -> Vec<u8> {
    let (lfe, mono, stereo) = [
        (0, 1, 0),
        (0, 0, 1),
        (1, 1, 2),
        (1, 1, 3),
        (1, 1, 5),
        (0, 1, 2),
        (0, 0, 4),
        (1, 1, 4),
        (1, 2, 3),
        (1, 2, 4),
    ][composition as usize];
    let mut w = Bits(Vec::new());
    w.put(u32::from(sync), 1);
    if sync {
        w.unary(0, 4, 1);
        w.unary(0, 3, 0);
        w.unary(rate, 3, 0);
    }
    w.vlc(0, &[0, 4, 10]);
    w.put(0, 1);
    w.vlc(id, &[0, 2, 4]);
    if sync || id != 0 {
        let mut value = composition;
        for width in [1, 1, 2, 2, 2, 4, 4, 16] {
            let part = value.min((1 << width) - 1);
            w.put(part, width);
            value -= part;
            if part < (1 << width) - 1 {
                break;
            }
        }
        if mono + stereo == 1 {
            w.put(mode, 2);
        } else {
            w.put(0, 1);
            w.put(mode, 2);
            w.put(mode, 2);
        }
    }
    let mut payloads = Vec::new();
    if lfe != 0 {
        payloads.push(lfe_noise());
    }
    for i in 0..mono + stereo {
        payloads.push(if bad && i == mono + stereo - 1 {
            vec![]
        } else {
            vec![0x40]
        });
    }
    for (i, payload) in payloads.iter().enumerate() {
        if i < lfe {
            w.put(payload.len() as u32, 5);
        } else {
            w.vlc(payload.len() as u32, &[2, 7, 9, 13]);
        }
    }
    let mut bytes = w.bytes();
    for payload in payloads {
        bytes.extend(payload);
    }
    bytes
}

#[test]
fn supported_compositions_have_encoded_identities_and_clear_unused_planes() {
    for composition in [0, 1, 2, 3, 5, 6, 7, 8] {
        for rate in 0..1 {
            let mut d = AceAudioDecoder::new();
            let mut output = [[17.; 1024]; ACE_AUDIO_CHANNELS];
            let bytes = packet(true, composition, rate, 2, 0, false);
            let parsed = AceFrameParser::new().parse(&bytes).unwrap();
            let result = d.decode_into(&bytes, &mut output).unwrap();
            assert_eq!(result.info.sample_rate_hz, [48000, 44100][rate as usize]);
            let ids: Vec<_> = parsed
                .streams()
                .iter()
                .enumerate()
                .flat_map(|(i, s)| {
                    (0..s.channels()).map(move |c| AceAudioChannel {
                        stream_index: i as u8,
                        channel_in_stream: c,
                        kind: s.kind,
                    })
                })
                .collect();
            assert_eq!(result.channels(), ids);
            let first_fullband = usize::from(parsed.streams()[0].kind == AceStreamKind::Lfe);
            assert!(output[first_fullband..].iter().flatten().all(|&v| v == 0.));
            assert_eq!(result.index, 0);
        }
    }
}

#[test]
fn lfe_routing_matches_independent_primitive_without_extra_delay_or_gain() {
    let mut d = AceAudioDecoder::new();
    let mut reference = LfeDecoder::new();
    let mut noise = AceNoiseSequence::new();
    let mut expected = [0.; 1024];
    let mut output = [[0.; 1024]; ACE_AUDIO_CHANNELS];
    for i in 0..8 {
        let bytes = packet(i % 2 == 0, 2, 0, 2, 0, false);
        let result = d.decode_into(&bytes, &mut output).unwrap();
        reference
            .decode_into(&lfe_noise(), noise.next_seed(), &mut expected)
            .unwrap();
        noise.advance_streams(3);
        assert_eq!(output[0], expected);
        assert_eq!(result.index, i);
        assert!(output[1..].iter().flatten().all(|&v| v == 0.));
        if i == 0 {
            assert!(expected[..512].iter().all(|&v| v == 0.));
            assert!(expected[512..].iter().any(|&v| v != 0.));
        } else {
            assert!(expected.iter().any(|&v| v != 0.));
        }
    }
}

#[test]
fn later_stream_failure_keeps_output_and_requires_explicit_reset() {
    let good = packet(true, 2, 0, 2, 0, false);
    let bad = packet(true, 2, 0, 2, 0, true);
    let mut d = AceAudioDecoder::new();
    let mut output = [[9.; 1024]; ACE_AUDIO_CHANNELS];
    assert!(matches!(
        d.decode_into(&bad, &mut output),
        Err(AceAudioError::FullBand { stream: 3, .. })
    ));
    assert_eq!(output, [[9.; 1024]; ACE_AUDIO_CHANNELS]);
    assert!(d.needs_reset());
    assert_eq!(
        d.decode_into(&good, &mut output),
        Err(AceAudioError::NeedReset)
    );
    d.reset();
    assert!(!d.needs_reset());
    let mut other = AceAudioDecoder::new();
    let mut expected = [[0.; 1024]; ACE_AUDIO_CHANNELS];
    for _ in 0..3 {
        assert_eq!(
            d.decode_into(&good, &mut output),
            other.decode_into(&good, &mut expected)
        );
        assert_eq!(output, expected);
    }
}

#[test]
fn configuration_changes_do_not_reuse_old_channel_histories() {
    let good = packet(true, 2, 0, 2, 0, false);
    for (composition, rate, mode, id) in [(1, 0, 2, 0), (2, 1, 2, 0), (2, 0, 1, 0), (2, 0, 2, 1)] {
        let mut d = AceAudioDecoder::new();
        let mut output = [[0.; 1024]; ACE_AUDIO_CHANNELS];
        d.decode_into(&good, &mut output).unwrap();
        output.fill([7.; 1024]);
        let error = d.decode_into(
            &packet(true, composition, rate, mode, id, false),
            &mut output,
        );
        assert_eq!(
            error,
            Err(if id == 0 && rate == 0 {
                AceAudioError::ConfigurationChanged
            } else {
                AceAudioError::UnsupportedConfiguration
            })
        );
        assert_eq!(output, [[7.; 1024]; ACE_AUDIO_CHANNELS]);
        assert!(d.needs_reset());
    }
}

#[test]
fn truncations_and_damaged_complete_units_fail_closed() {
    let good = packet(true, 2, 0, 2, 0, false);
    let mut d = AceAudioDecoder::new();
    let mut output = [[5.; 1024]; ACE_AUDIO_CHANNELS];
    for size in 0..good.len() {
        d.reset();
        assert!(d.decode_into(&good[..size], &mut output).is_err());
        assert_eq!(output, [[5.; 1024]; ACE_AUDIO_CHANNELS]);
        assert!(d.needs_reset());
    }
    let mut seed = 1234567_u32;
    for _ in 0..1000 {
        d.reset();
        let mut data = good.clone();
        for byte in &mut data {
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            if seed & 3 == 0 {
                *byte ^= (seed >> 24) as u8;
            }
        }
        output.fill([5.; 1024]);
        if d.decode_into(&data, &mut output).is_err() {
            assert_eq!(output, [[5.; 1024]; ACE_AUDIO_CHANNELS]);
            assert!(d.needs_reset());
        } else {
            assert!(output.iter().flatten().all(|v| v.is_finite()));
        }
    }
}

#[test]
fn interleaved_instances_and_reset_isolate_all_history() {
    let a = packet(true, 2, 0, 2, 0, false);
    let b = packet(true, 7, 0, 2, 0, false);
    let mut first = AceAudioDecoder::new();
    let mut second = AceAudioDecoder::new();
    let mut reference = AceAudioDecoder::new();
    let mut x = [[0.; 1024]; ACE_AUDIO_CHANNELS];
    let mut y = x;
    for _ in 0..4 {
        first.decode_into(&a, &mut x).unwrap();
        second.decode_into(&b, &mut y).unwrap();
        reference.decode_into(&a, &mut y).unwrap();
        assert_eq!(x, y);
    }
    first.reset();
    assert!(matches!(
        first.decode_into(&packet(false, 2, 0, 2, 0, false), &mut x),
        Err(AceAudioError::Header(AceError::NeedRandomAccess))
    ));
    first.reset();
    reference.reset();
    first.decode_into(&b, &mut x).unwrap();
    reference.decode_into(&b, &mut y).unwrap();
    assert_eq!(x, y);
    assert!(std::mem::size_of::<AceAudioDecoder>() < 256 * 1024);
}

#[test]
fn frame_counter_overflow_does_not_publish_partial_output() {
    let mut d = AceAudioDecoder::new();
    d.index = u64::MAX;
    let mut output = [[8.; 1024]; ACE_AUDIO_CHANNELS];
    assert_eq!(
        d.decode_into(&packet(true, 0, 0, 2, 0, false), &mut output),
        Err(AceAudioError::FrameIndexOverflow)
    );
    assert_eq!(output, [[8.; 1024]; ACE_AUDIO_CHANNELS]);
    assert!(d.needs_reset());
}

#[test]
fn borrowed_planes_match_copying_api_across_compositions_and_restore() {
    for composition in [0, 1, 2, 3, 5, 6, 7, 8] {
        let mut borrowed = AceAudioDecoder::new();
        let mut copied = AceAudioDecoder::new();
        let mut output = [[17.; 1024]; ACE_AUDIO_CHANNELS];
        for index in 0..6 {
            let bytes = packet(index % 2 == 0, composition, 0, 2, 0, false);
            let expected = copied.decode_into(&bytes, &mut output).unwrap();
            let (frame, planes) = borrowed.decode_borrowed(&bytes).unwrap();
            assert_eq!(frame, expected);
            assert_eq!(frame.index, index);
            for (&a, &b) in planes.as_flattened().iter().zip(output.as_flattened()) {
                assert_eq!(a.to_bits(), b.to_bits());
            }
            assert!(
                planes[frame.channels().len()..]
                    .iter()
                    .flatten()
                    .all(|v| v.to_bits() == 0)
            );
            if index == 2 {
                let checkpoint = borrowed.checkpoint();
                let extra = packet(false, composition, 0, 2, 0, false);
                borrowed.decode_borrowed(&extra).unwrap();
                borrowed.restore(&checkpoint);
            }
        }
    }
}

#[test]
fn borrowed_failure_is_sticky_for_both_apis_and_restore_recovers_history() {
    let good = packet(true, 2, 0, 2, 0, false);
    let bad = packet(false, 2, 0, 2, 0, true);
    let mut decoder = AceAudioDecoder::new();
    decoder.decode_borrowed(&good).unwrap();
    let checkpoint = decoder.checkpoint();
    let mut reference = AceAudioDecoder::new();
    reference.restore(&checkpoint);
    assert!(matches!(
        decoder.decode_borrowed(&bad),
        Err(AceAudioError::FullBand { stream: 3, .. })
    ));
    assert!(decoder.needs_reset());
    assert_eq!(
        decoder.decode_borrowed(&good),
        Err(AceAudioError::NeedReset)
    );
    let mut output = [[9.; 1024]; ACE_AUDIO_CHANNELS];
    assert_eq!(
        decoder.decode_into(&good, &mut output),
        Err(AceAudioError::NeedReset)
    );
    assert_eq!(output, [[9.; 1024]; ACE_AUDIO_CHANNELS]);
    decoder.restore(&checkpoint);
    for index in 1..4 {
        let expected = reference.decode_into(&good, &mut output).unwrap();
        let (frame, planes) = decoder.decode_borrowed(&good).unwrap();
        assert_eq!(frame, expected);
        assert_eq!(frame.index, index);
        for (&a, &b) in planes.as_flattened().iter().zip(output.as_flattened()) {
            assert_eq!(a.to_bits(), b.to_bits());
        }
    }
    decoder.reset();
    reference.reset();
    assert!(!decoder.needs_reset());
    let expected = reference.decode_into(&good, &mut output).unwrap();
    let (frame, planes) = decoder.decode_borrowed(&good).unwrap();
    assert_eq!(frame, expected);
    assert_eq!(*planes, output);
}
