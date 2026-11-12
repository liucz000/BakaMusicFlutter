use baka_dtsx_core::{AceError, AceFrameParser, AceStreamKind};

struct Writer(Vec<bool>);
impl Writer {
    fn field(&mut self, value: u32, width: u8) {
        self.0
            .extend((0..width).rev().map(|bit| (value >> bit) & 1 != 0));
    }
    fn unary(&mut self, value: u32, alphabet: u32, counted: u32) {
        for _ in 0..value {
            self.field(counted, 1);
        }
        if value + 1 < alphabet {
            self.field(counted ^ 1, 1);
        }
    }
    fn vlc(&mut self, mut value: u32, widths: &[u8]) {
        for (i, &width) in widths.iter().enumerate() {
            if value < 1 << width {
                self.unary(i as u32, widths.len() as u32, 0);
                self.field(value, width);
                return;
            }
            value -= 1 << width;
        }
        panic!("test value outside primary table");
    }
    fn limits(&mut self, mut value: u32) {
        for width in [1, 1, 2, 2, 2, 4, 4, 16] {
            let partial = value.min((1 << width) - 1);
            self.field(partial, width);
            value -= partial;
            if partial < (1 << width) - 1 {
                return;
            }
        }
    }
    fn bytes(self) -> Vec<u8> {
        let mut result = vec![0; self.0.len().div_ceil(8)];
        for (i, value) in self.0.into_iter().enumerate() {
            if value {
                result[i / 8] |= 0x80 >> (i % 8);
            }
        }
        result
    }
}

fn header(
    rate: u32,
    duration: u32,
    emphasis: u32,
    sets: u32,
    id: u32,
    composition: u32,
    size: u32,
) -> Vec<u8> {
    let mut w = Writer(Vec::new());
    w.field(1, 1);
    w.unary(emphasis, 4, 1);
    w.unary(duration, 3, 0);
    w.unary(rate, 3, 0);
    w.vlc(sets - 1, &[0, 4, 10]);
    w.field(0, 1); // no padding
    w.vlc(id, &[0, 2, 4]);
    w.limits(composition);
    w.field(2, 2); // mono bandwidth mode
    w.vlc(size, &[2, 7, 9, 13]);
    w.bytes()
}

fn mono_sync(rate: u32, id: u32, size: u32) -> Vec<u8> {
    let mut result = header(rate, 0, 0, 1, id, 0, size);
    result.resize(result.len() + size as usize, 0);
    result
}

fn mono_non_sync(id: u32, new_id: bool, size: u32) -> Vec<u8> {
    let mut w = Writer(Vec::new());
    w.field(0, 1);
    w.vlc(0, &[0, 4, 10]);
    w.field(0, 1);
    w.vlc(id, &[0, 2, 4]);
    if new_id {
        w.limits(0);
        w.field(1, 2);
    }
    w.vlc(size, &[2, 7, 9, 13]);
    let mut data = w.bytes();
    data.resize(data.len() + size as usize, 0);
    data
}

#[test]
fn observed_ace_header_extracts_four_borrowed_streams() {
    // Only seven factual header bytes; all compressed payloads are synthetic.
    let mut data = vec![0xbf, 0x8a, 0x82, 0xd8, 0x81, 0x8a, 0x68];
    data.resize(506, 0);
    let frame = AceFrameParser::new().parse(&data).unwrap();
    assert_eq!(frame.header_bits, 54);
    assert_eq!(frame.info.sample_rate_hz, 48000);
    assert_eq!(frame.info.samples_per_frame, 1024);
    assert!(frame.info.deemphasis);
    assert_eq!(frame.channels(), 6);
    assert_eq!(frame.padding.len(), 1);
    let mut offset = 7;
    for (stream, (kind, size, mode)) in frame.streams().iter().zip([
        (AceStreamKind::Lfe, 16, None),
        (AceStreamKind::Mono, 58, Some(2)),
        (AceStreamKind::Stereo, 138, Some(2)),
        (AceStreamKind::Stereo, 286, Some(2)),
    ]) {
        assert_eq!(stream.kind, kind);
        assert_eq!(stream.bandwidth_mode, mode);
        assert_eq!(stream.payload.len(), size);
        assert_eq!(stream.payload.as_ptr(), data[offset..].as_ptr());
        offset += size;
    }
}

#[test]
fn whole_access_unit_boundary_controls_padding() {
    let mut data = mono_sync(0, 0, 1);
    let mut parser = AceFrameParser::new();
    assert!(parser.parse(&data).unwrap().padding.is_empty());
    data.push(0);
    assert_eq!(
        parser.parse(&data),
        Err(AceError::InvalidField("unflagged_trailer"))
    );
    assert_eq!(
        parser.parse(&mono_non_sync(0, false, 1)),
        Err(AceError::NeedRandomAccess)
    );
    assert_eq!(
        parser.parse(&vec![0; 65536]),
        Err(AceError::InvalidField("frame_size"))
    );
}

#[test]
fn every_required_byte_truncation_rolls_back_rate_and_layout() {
    let a = mono_sync(0, 0, 50);
    let b = mono_sync(1, 1, 75);
    let mut parser = AceFrameParser::new();
    for n in 0..a.len() {
        assert!(
            matches!(parser.parse(&a[..n]),Err(AceError::NeedMoreData { minimum_bytes }) if minimum_bytes>n)
        );
    }
    parser.parse(&a).unwrap();
    for n in 0..b.len() {
        assert!(
            matches!(parser.parse(&b[..n]),Err(AceError::NeedMoreData { minimum_bytes }) if minimum_bytes>n)
        );
        let inherited = parser.parse(&mono_non_sync(0, false, 1)).unwrap().info;
        assert_eq!(inherited.sample_rate_hz, 48000);
        assert_eq!(inherited.streamset_id, 0);
    }
    assert_eq!(parser.parse(&b).unwrap().info.sample_rate_hz, 44100);
    assert_eq!(
        parser
            .parse(&mono_non_sync(1, false, 1))
            .unwrap()
            .info
            .sample_rate_hz,
        44100
    );
}

#[test]
fn unsupported_syntax_does_not_preserve_old_session_state() {
    let cases = [
        (header(2, 0, 0, 1, 0, 0, 1), "rate_index", 2),
        (header(0, 1, 0, 1, 0, 0, 1), "duration_index", 1),
        (header(0, 0, 2, 1, 0, 0, 1), "deemphasis", 2),
        (header(0, 0, 0, 2, 0, 0, 1), "streamset_count", 2),
        (header(0, 0, 0, 1, 0, 10, 1), "explicit_composition", 10),
        (header(0, 0, 0, 1, 0, 0, 8834), "payload_size_escape", 8834),
    ];
    for (data, field, value) in cases {
        let mut parser = AceFrameParser::new();
        parser.parse(&mono_sync(0, 0, 1)).unwrap();
        assert_eq!(
            parser.parse(&data),
            Err(AceError::UnsupportedField { field, value })
        );
        assert_eq!(
            parser.parse(&mono_non_sync(0, false, 1)),
            Err(AceError::NeedRandomAccess)
        );
    }
    assert_eq!(
        AceFrameParser::new().parse(&header(0, 0, 0, 1, 0, 11, 1)),
        Err(AceError::InvalidField("composition"))
    );
}

#[test]
fn frame_switch_and_two_sessions_inherit_only_matching_ids() {
    let mut a = AceFrameParser::new();
    let mut b = AceFrameParser::new();
    a.parse(&mono_sync(0, 0, 1)).unwrap();
    b.parse(&mono_sync(1, 0, 1)).unwrap();
    let next = mono_non_sync(1, true, 1);
    let frame = a.parse(&next).unwrap();
    assert_eq!(frame.info.streamset_id, 1);
    assert_eq!(frame.streams()[0].bandwidth_mode, Some(1));
    assert_eq!(
        b.parse(&mono_non_sync(0, false, 1))
            .unwrap()
            .info
            .sample_rate_hz,
        44100
    );
    b.reset();
    assert_eq!(
        a.parse(&mono_non_sync(1, false, 1))
            .unwrap()
            .info
            .sample_rate_hz,
        48000
    );
    assert_eq!(
        b.parse(&mono_non_sync(0, false, 1)),
        Err(AceError::NeedRandomAccess)
    );
}

#[test]
fn primary_payload_length_code_boundaries() {
    for size in [0, 1, 3, 4, 131, 132, 643, 644, 8833] {
        let data = mono_sync(0, 0, size);
        let frame = AceFrameParser::new().parse(&data).unwrap();
        assert_eq!(frame.streams()[0].payload.len(), size as usize);
        assert_eq!(frame.header_bits.div_ceil(8) + size as usize, data.len());
    }
}

#[test]
fn mutated_access_units_are_bounded() {
    let original = mono_sync(0, 0, 50);
    let mut seed = 0x15eada45_u64;
    let mut parser = AceFrameParser::new();
    for i in 0..5000 {
        let mut data = original.clone();
        for byte in &mut data {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            if seed & 3 == 0 {
                *byte ^= seed as u8;
            }
        }
        data.truncate(i % (data.len() + 1));
        if let Ok(frame) = parser.parse(&data) {
            assert!(frame.channels() <= 10);
            assert_eq!(
                frame.header_bits.div_ceil(8)
                    + frame.padding.len()
                    + frame
                        .streams()
                        .iter()
                        .map(|s| s.payload.len())
                        .sum::<usize>(),
                data.len()
            );
        }
    }
}
