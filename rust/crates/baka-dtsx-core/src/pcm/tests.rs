use super::*;

#[test]
fn decomposed_i24_matches_f64_oracle_at_all_half_steps_and_random_encodings() {
    let oracle = |value: f32| {
        let bias = if value < 0. { -0.5 } else { 0.5 };
        let scaled = f64::from(value * 8_388_608.) + bias;
        (scaled.clamp(-8_388_608., 8_388_607.) as i32) as f32 * (1. / 8_388_608.)
    };
    for integer in -8_388_608..8_388_608 {
        let halfway = (integer as f32 + 0.5) * (1. / 8_388_608.);
        for value in [halfway.next_down(), halfway, halfway.next_up()] {
            assert_eq!(round_i24(value).to_bits(), oracle(value).to_bits());
        }
    }
    let mut seed = 0x1937_5016_u32;
    for _ in 0..1_000_000 {
        seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        let value = f32::from_bits(seed);
        assert_eq!(round_i24(value).to_bits(), oracle(value).to_bits());
    }
}

#[test]
fn signed_24_bit_conversion_preserves_integer_codes_and_rounds_ties() {
    for integer in [
        -8_388_608, -4_194_305, -3, -1, 0, 1, 3, 4_194_305, 8_388_607,
    ] {
        let value = integer as f32 / 8_388_608.;
        assert_eq!(round_i24(value), value);
        assert_eq!(truncate_i24(value), value);
    }
    for integer in -100..100 {
        let value = (integer as f32 + 0.5) / 8_388_608.;
        let rounded = if integer < 0 { integer } else { integer + 1 };
        assert_eq!(round_i24(value), rounded as f32 / 8_388_608.);
        assert_eq!(
            truncate_i24(value),
            (integer as f32 + 0.5).trunc() / 8_388_608.
        );
    }
    assert_eq!(round_i24(-2.), -1.);
    assert_eq!(round_i24(2.), 8_388_607. / 8_388_608.);
}

#[test]
fn speaker_impulses_use_metadata_order_and_288_sample_processing_delay() {
    for mask in [0xf, 0x802f] {
        let layout = SpeakerLayout::new(mask).unwrap();
        let count = layout.channels();
        let order: Vec<_> = (0..count).rev().collect();
        for destination in 0..count {
            let mut mixer = Mixer::new(layout).unwrap();
            let mut planes = [[0.; 1024]; 10];
            planes[order[destination]][0] = 0.125;
            let mut output = [[7.; 1024]; 2];
            let expected =
                mixer.weights[destination].map(|w| truncate_i24((0.125 * w) * mixer.gain));
            mixer.process(&planes, &order, &mut output);
            for c in 0..2 {
                assert_eq!(output[c][288], expected[c]);
                output[c][288] = 0.;
                assert!(output[c].iter().all(|&v| v == 0.));
            }
        }
    }
}

#[test]
fn gain_ramp_finishes_at_target_and_preserves_channel_pairing() {
    let mut block = [[1.; 256]; 2];
    apply_gain(&mut block, 0., 2.);
    assert_eq!(block[0], block[1]);
    for (i, &v) in block[0].iter().enumerate() {
        assert_eq!(v, (i + 1) as f32 / 128.);
    }
}

#[test]
fn limiter_impulse_and_hot_burst_keep_lookahead_and_stereo_link() {
    let mut limiter = limiter::Limiter::default();
    let mut input = [[0.; 256]; 2];
    input[0][250] = 0.5;
    input[1][250] = 0.25;
    let mut output = [[0.; 256]; 2];
    limiter.process(&input, &mut output);
    assert!(output.iter().flatten().all(|&v| v == 0.));
    limiter.process(&[[0.; 256]; 2], &mut output);
    assert_eq!(output[0][26], 0.5);
    assert_eq!(output[1][26], 0.25);
    for _ in 0..10 {
        limiter.process(&[[4.; 256], [1.; 256]], &mut output);
        assert!(output.iter().flatten().all(|v| v.abs() <= 1.));
    }
    assert!(output[1].iter().all(|&v| v < 0.3));
    assert!(output[0].iter().all(|&v| v > 0.8));
}

#[test]
fn alternating_mixers_preserve_independent_delays_and_limiters() {
    let layout = SpeakerLayout::new(0xf).unwrap();
    let mut a = Mixer::new(layout).unwrap();
    let mut b = Mixer::new(layout).unwrap();
    let mut reference = Mixer::new(layout).unwrap();
    let mut input = [[0.; 1024]; 10];
    let mut out = [[0.; 1024]; 2];
    let mut expected = out;
    for block in 0..20 {
        input[1].fill(if block % 2 == 0 { 0.75 } else { 0.1 });
        a.process(&input, &[0, 1, 2, 3, 4, 5], &mut out);
        reference.process(&input, &[0, 1, 2, 3, 4, 5], &mut expected);
        assert_eq!(out, expected);
        b.process(&[[1.; 1024]; 10], &[0, 1, 2, 3, 4, 5], &mut out);
        if block == 10 {
            b = Mixer::new(layout).unwrap();
        }
    }
}

// Minimal synthetic UHD/ACE grammar; no sample audio is embedded in tests.
struct Bits(Vec<bool>);
impl Bits {
    fn put(&mut self, value: u32, width: u32) {
        self.0
            .extend((0..width).rev().map(|i| value & (1 << i) != 0));
    }
    fn variable(&mut self, mut value: u32, widths: &[u32]) {
        for (i, &width) in widths.iter().enumerate() {
            if value < 1 << width || i == widths.len() - 1 {
                if i < widths.len() - 1 {
                    self.put(0, 1);
                }
                self.put(value, width);
                return;
            }
            self.put(1, 1);
            value -= 1 << width;
        }
    }
    fn bytes(self) -> Vec<u8> {
        let mut result = vec![0; self.0.len().div_ceil(8)];
        for (i, v) in self.0.iter().enumerate() {
            result[i / 8] |= u8::from(*v) << (7 - i % 8);
        }
        result
    }
}
pub(crate) fn synthetic(sync: bool) -> Vec<u8> {
    synthetic_layout(sync, false)
}
pub(crate) fn synthetic_layout(sync: bool, heights: bool) -> Vec<u8> {
    let mut ace = Bits(Vec::new());
    ace.put(u32::from(sync), 1);
    if sync {
        ace.put(0, 1);
        ace.put(1, 1);
        ace.put(1, 1);
    }
    ace.put(1, 1); // one streamset, unary-zero terminator
    ace.put(0, 1); // no padding
    ace.put(1, 1); // streamset zero
    if sync {
        ace.put(1, 1);
        ace.put(1, 1);
        if heights {
            ace.put(3, 2);
            ace.put(2, 2); // composition 7: one LFE, one mono, four pairs
        } else {
            ace.put(0, 2); // composition 2
        }
        ace.put(0, 1);
        ace.put(2, 2);
        ace.put(2, 2); // same fullband bandwidth
    }
    ace.put(2, 5); // LFE payload
    for _ in 0..if heights { 5 } else { 3 } {
        ace.put(1, 1);
        ace.put(1, 2);
    } // 1-byte silent mono/stereo payloads
    let mut audio = ace.bytes();
    audio.extend([0x1e, 0x80]); // resolution 8, no predictor, level 61
    audio.extend(std::iter::repeat_n(0x40, if heights { 5 } else { 3 }));
    let mut frame = Bits(Vec::new());
    frame.put(if sync { 0x40411bf2 } else { 0x71c442e8 }, 32);
    frame.variable(if sync { 19 } else { 6 }, &[5, 8, 10, 12]);
    if sync {
        frame.put(1, 1);
        frame.put(0, 2);
        frame.put(1, 3);
        frame.put(2, 2);
        frame.put(0, 1);
        frame.put(0, 2);
        frame.variable(3, &[6, 9, 12, 15]);
        frame.variable(1, &[2, 4, 6, 8]);
    }
    frame.variable(audio.len() as u32, &[9, 11, 13, 16]);
    let mut result = frame.bytes();
    result.resize(if sync { 20 } else { 7 }, 0);
    if sync {
        let mut crc = 0xffff_u16;
        for &byte in &result[..18] {
            crc ^= u16::from(byte) << 8;
            for _ in 0..8 {
                crc = (crc << 1) ^ if crc & 0x8000 != 0 { 0x1021 } else { 0 };
            }
        }
        result[18..20].copy_from_slice(&crc.to_be_bytes());
        result.extend([1, 0, if heights { 0x38 } else { 0x18 }]);
    }
    result.extend(audio);
    result
}

#[test]
fn synthetic_uhd_is_decoded_across_sync_and_reset() {
    let mut decoder = Box::new(PcmDecoder::new());
    let mut output = [[9.; 1024]; 2];
    for i in 0..8 {
        let info = decoder
            .decode_into(&synthetic(i % 3 == 0), &mut output)
            .unwrap();
        assert_eq!(info.index, i);
        assert_eq!(info.source_layout.mask(), 0xf);
        assert!(output.iter().flatten().all(|&v| v == 0.));
    }
    decoder.reset();
    assert_eq!(
        decoder
            .decode_into(&synthetic(true), &mut output)
            .unwrap()
            .index,
        0
    );
}

#[test]
fn truncated_and_trailing_packets_poison_without_partial_pcm() {
    let packet = synthetic(true);
    let sentinel = [[19.; 1024]; 2];
    let mut decoder = Box::new(PcmDecoder::new());
    for length in 0..packet.len() {
        let mut output = sentinel;
        assert!(decoder.decode_into(&packet[..length], &mut output).is_err());
        assert_eq!(output, sentinel);
        assert!(decoder.needs_reset());
        assert_eq!(
            decoder.decode_into(&packet, &mut output),
            Err(PcmError::NeedReset)
        );
        decoder.reset();
    }
    let mut trailing = packet.clone();
    trailing.push(0);
    assert_eq!(
        decoder.decode_into(&trailing, &mut sentinel.clone()),
        Err(PcmError::IncompletePacket)
    );
    decoder.reset();
    assert!(decoder.decode_into(&packet, &mut sentinel.clone()).is_ok());
}

#[test]
fn unsupported_metadata_and_layouts_are_explicit() {
    let plain = FullChannelMixMetadata::parse(&[1, 0, 0x18]).unwrap();
    for change in 0..5 {
        let mut m = plain.clone();
        match change {
            0 => m.scales.0[3] = Some(0),
            1 => m.representation = Representation::Matrix2d,
            2 => m.gain.present = true,
            3 => m.smoothing_present = true,
            _ => {
                m.loudness = Some(crate::StaticLoudness {
                    measurement_code: 0,
                    measurement_type: 0,
                    profiles: [crate::DrcProfile::default(); 3],
                })
            }
        }
        assert_eq!(validate_metadata(&m), Err(PcmError::UnsupportedMetadata));
    }
    assert!(matches!(
        Mixer::new(SpeakerLayout::new(2).unwrap()),
        Err(PcmError::UnsupportedConfiguration)
    ));
}
