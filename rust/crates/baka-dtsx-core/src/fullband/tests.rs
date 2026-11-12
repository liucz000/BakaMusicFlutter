use super::*;

#[derive(Default)]
struct Writer(Vec<bool>);
impl Writer {
    fn bits(&mut self, value: u32, width: u32) {
        self.0
            .extend((0..width).rev().map(|bit| value & (1 << bit) != 0));
    }
    fn text(&mut self, text: &str) {
        self.0.extend(text.bytes().map(|v| match v {
            b'0' => false,
            b'1' => true,
            _ => panic!("invalid test bit"),
        }));
    }
    fn uniform(&mut self, value: u32, alphabet: u32) {
        assert!(value < alphabet);
        if alphabet == 1 {
            return;
        }
        let width = (alphabet - 1).ilog2();
        let short_codes = (2 << width) - alphabet;
        if value < short_codes {
            self.bits(value, width);
        } else {
            self.bits(value + short_codes, width + 1);
        }
    }
    fn unary(&mut self, value: u32, alphabet: u32) {
        assert!(value < alphabet);
        self.0.extend(std::iter::repeat_n(false, value as usize));
        if value != alphabet - 1 {
            self.0.push(true);
        }
    }
    fn golomb(&mut self, value: u32, alphabet: u32, k: u8) {
        if alphabet == 1 {
            return;
        }
        if u32::from(k) >= (alphabet - 1).ilog2() {
            self.uniform(value, alphabet);
        } else {
            self.bits(value & ((1 << k) - 1), u32::from(k));
            self.unary(value >> k, ((alphabet - 1) >> k) + 1);
        }
    }
    fn limited(&mut self, value: u32, alphabet: u32, k: u8, limit: u32) {
        let escape = limit.max(1 << k).min(alphabet - 1);
        self.golomb(value.min(escape), escape + 1, k);
        if value >= escape {
            self.uniform(value - escape, alphabet - escape);
        }
    }
    fn bytes(&self) -> Vec<u8> {
        let mut data = vec![0; self.0.len().div_ceil(8)];
        for (i, &value) in self.0.iter().enumerate() {
            if value {
                data[i / 8] |= 1 << (7 - i % 8);
            }
        }
        data
    }
}

fn bitstring(value: &str) -> Vec<u8> {
    let mut w = Writer::default();
    w.text(value);
    w.bytes()
}

// A prefix syntax fixture, deliberately without a spectral tail. It is valid
// input to this prefix-only parser, never a complete audio frame.
struct Fixture {
    sync: bool,
    channels: u8,
    bandwidth: u8,
    coding: u32,
    lts: String,
    bytes: usize,
    highres: bool,
    short: bool,
    shf: bool,
    thf: bool,
    boost: u8,
    residual: i32,
    tf: String,
}
impl Default for Fixture {
    fn default() -> Self {
        Self {
            sync: true,
            channels: 2,
            bandwidth: 3,
            coding: 0,
            lts: "0".into(),
            bytes: 0,
            highres: false,
            short: false,
            shf: false,
            thf: false,
            boost: 0,
            residual: 0,
            tf: "0".into(),
        }
    }
}
impl Fixture {
    fn info(&self) -> AceFrameInfo {
        AceFrameInfo {
            is_sync: self.sync,
            sample_rate_hz: 48000,
            samples_per_frame: 1024,
            deemphasis: true,
            streamset_id: 0,
        }
    }
    fn stream<'a>(&self, payload: &'a [u8]) -> AceStream<'a> {
        AceStream {
            kind: if self.channels == 2 {
                AceStreamKind::Stereo
            } else {
                AceStreamKind::Mono
            },
            bandwidth_mode: Some(self.bandwidth),
            payload,
        }
    }
    fn payload(&self) -> (Vec<u8>, usize) {
        let mut w = Writer::default();
        w.unary(self.coding, 4);
        if self.coding != 1 {
            w.text(&self.lts);
            let channels = if self.coding >= 2 { 1 } else { self.channels };
            if self.bytes >= 170 * usize::from(channels) {
                w.bits(self.highres.into(), 1);
            }
            w.bits(self.short.into(), 1);
            w.bits(self.shf.into(), 1);
            if self.short {
                w.bits(self.thf.into(), 1);
            }
            w.unary(u32::from(self.boost), 7);
            for band in 0..[17, 19, 21, 22][self.bandwidth as usize] {
                let k = if band == 0 {
                    if self.sync {
                        if self.short { 3 } else { 2 }
                    } else {
                        1
                    }
                } else if self.sync && !self.short && band == 1 {
                    1
                } else {
                    0
                };
                let value = if self.residual > 0 {
                    self.residual * 2 - 1
                } else {
                    -self.residual * 2
                } as u32;
                for _ in 0..channels {
                    w.limited(value, 64, k + self.boost, if k == 0 { 15 } else { 31 });
                }
            }
            w.text(&self.tf);
            w.bits(3, 2);
        }
        let length = w.0.len();
        let mut bytes = w.bytes();
        if self.bytes != 0 {
            assert!(bytes.len() <= self.bytes);
            bytes.resize(self.bytes, 0);
        }
        (bytes, length)
    }
    fn parse(&self, parser: &mut FullBandPrefixParser) -> FullBandPrefix {
        let (bytes, length) = self.payload();
        let result = parser.parse(self.stream(&bytes), self.info()).unwrap();
        assert_eq!(result.prefix_bits, length);
        result
    }
}

#[test]
fn entropy_golden_codes_and_bit_consumption() {
    for (code, alphabet, expected) in [
        ("00", 5, 0),
        ("01", 5, 1),
        ("10", 5, 2),
        ("110", 5, 3),
        ("111", 5, 4),
        ("0000", 29, 0),
        ("00110", 29, 3),
        ("11111", 29, 28),
        ("000000011", 1020, 3),
        ("1111111111", 1020, 1019),
    ] {
        let data = bitstring(code);
        let mut bits = Bits::new(&data, 0);
        assert_eq!(uniform(&mut bits, alphabet), Ok(expected));
        assert_eq!(bits.position, code.len());
    }
    for (code, expected) in [("1", 0), ("01", 1), ("001", 2), ("000", 3)] {
        let data = bitstring(code);
        let mut bits = Bits::new(&data, 0);
        assert_eq!(unary(&mut bits, 4), Ok(expected));
        assert_eq!(bits.position, code.len());
    }
    for (code, expected) in [
        ("1", 0),
        ("000000000000001", 14),
        ("00000000000000000000", 15),
        ("000000000000000111111", 63),
    ] {
        let data = bitstring(code);
        let mut bits = Bits::new(&data, 0);
        assert_eq!(limited(&mut bits, 64, 0, 15), Ok(expected));
        assert_eq!(bits.position, code.len());
    }
    assert_eq!(
        golomb(&mut Bits::new(&bitstring("1100"), 0), 11, 2),
        Err(FullBandError::Invalid("Golomb symbol"))
    );
    assert_eq!(uniform(&mut Bits::new(&[], 0), 1), Ok(0));
    assert_eq!(golomb(&mut Bits::new(&[], 0), 1, 0), Ok(0));
    assert!(matches!(
        limited(&mut Bits::new(&[0], 0), 64, 0, 15),
        Err(FullBandError::NeedMoreData { minimum_bytes: 2 })
    ));
}

#[test]
fn entropy_exhausts_supported_alphabets_and_escape_boundaries() {
    for (alphabet, k, limit) in [
        (64, 0, 15),
        (64, 1, 31),
        (64, 2, 31),
        (64, 3, 31),
        (64, 4, 15),
        (64, 5, 15),
        (64, 6, 31),
        (64, 9, 31),
        (1020, 4, 127),
    ] {
        for expected in 0..alphabet {
            let mut w = Writer::default();
            w.limited(expected, alphabet, k, limit);
            let data = w.bytes();
            let mut bits = Bits::new(&data, 0);
            assert_eq!(limited(&mut bits, alphabet, k, limit), Ok(expected));
            assert_eq!(bits.position, w.0.len());
        }
    }
    assert_eq!(
        (positive_map(63), positive_map(62), negative_map(1019)),
        (32, -31, -510)
    );
}

#[test]
fn coding_modes_bandwidths_and_silent_prefix() {
    for channels in [1, 2] {
        for bandwidth in 0..4 {
            for coding in 0..4 {
                let f = Fixture {
                    channels,
                    bandwidth,
                    coding,
                    ..Fixture::default()
                };
                let p = f.parse(&mut FullBandPrefixParser::new());
                assert_eq!(p.channels, channels);
                assert_eq!(p.effective_bands, [17, 19, 21, 22][bandwidth as usize]);
                assert_eq!(
                    p.first_effective_channel,
                    u8::from(channels == 2 && coding == 3)
                );
                assert_eq!(p.effective_channels, if coding >= 2 { 1 } else { channels });
                if coding == 1 {
                    assert_eq!(p.prefix_bits, 2);
                    assert_eq!(p.long_term, LongTermParameters::default());
                    assert!(
                        p.coarse_residuals[..channels as usize]
                            .iter()
                            .all(|v| v[..p.effective_bands as usize].iter().all(|&v| v == -1))
                    );
                } else {
                    assert_eq!(p.reconditioning, 3);
                }
            }
        }
    }
}

#[test]
fn high_resolution_threshold_uses_effective_channel_count() {
    for (channels, coding, threshold) in [(1, 0, 170), (2, 0, 340), (2, 2, 170), (2, 3, 170)] {
        for bytes in [threshold - 1, threshold, threshold + 1] {
            for short in [false, true] {
                let f = Fixture {
                    channels,
                    coding,
                    bytes,
                    short,
                    shf: true,
                    thf: true,
                    highres: true,
                    ..Fixture::default()
                };
                let p = f.parse(&mut FullBandPrefixParser::new());
                assert_eq!(p.high_resolution, bytes >= threshold);
                assert!(p.spectral_hole_fill);
                assert_eq!(p.short_mdct, short);
                assert_eq!(p.temporal_hole_fill, short);
            }
        }
    }
}

fn absolute(lag: u32, filter: u32) -> String {
    let mut w = Writer::default();
    w.text("1");
    w.uniform(lag - 3, 1020);
    w.uniform(filter, 29);
    w.0.iter().map(|&b| if b { '1' } else { '0' }).collect()
}
fn delta(value: u32, new_filter: Option<u32>) -> String {
    let mut w = Writer::default();
    w.text("1");
    w.limited(value, 1020, 4, 127);
    if let Some(index) = new_filter {
        w.text("0");
        w.uniform(index, 29);
    } else {
        w.text("1");
    }
    w.0.iter().map(|&b| if b { '1' } else { '0' }).collect()
}

#[test]
fn long_term_lag_wrap_filter_reuse_and_silence_reset() {
    let mut parser = FullBandPrefixParser::new();
    let mut f = Fixture {
        lts: absolute(3, 28),
        ..Fixture::default()
    };
    assert_eq!(
        f.parse(&mut parser).long_term,
        LongTermParameters {
            lag: 3,
            filter_index: 28
        }
    );
    f.sync = false;
    for (code, new_filter, lag, filter) in [
        (1, None, 1022, 28),
        (2, Some(0), 3, 0),
        (1019, Some(17), 513, 17),
        (1018, None, 1022, 17),
    ] {
        f.lts = delta(code, new_filter);
        assert_eq!(
            f.parse(&mut parser).long_term,
            LongTermParameters {
                lag,
                filter_index: filter
            }
        );
    }
    f.lts = "0".into();
    assert_eq!(f.parse(&mut parser).long_term.lag, 0);
    f.lts = absolute(700, 12);
    assert_eq!(f.parse(&mut parser).long_term.lag, 700);
    f.coding = 1;
    assert_eq!(
        f.parse(&mut parser).long_term,
        LongTermParameters::default()
    );
    f.coding = 0;
    f.lts = absolute(111, 2);
    assert_eq!(f.parse(&mut parser).long_term.lag, 111);
    f.sync = true;
    f.lts = absolute(1022, 28);
    assert_eq!(f.parse(&mut parser).long_term.lag, 1022);
}

#[test]
fn coarse_residual_extremes_boost_and_short_long_tables() {
    for sync in [true, false] {
        for short in [true, false] {
            for boost in 0..=6 {
                for residual in [-31, -1, 0, 1, 32] {
                    let mut parser = FullBandPrefixParser::new();
                    Fixture::default().parse(&mut parser);
                    let f = Fixture {
                        sync,
                        short,
                        boost,
                        residual,
                        bytes: 512,
                        highres: true,
                        ..Fixture::default()
                    };
                    let p = f.parse(&mut parser);
                    assert_eq!(p.lognorm_boost, boost);
                    assert_eq!(p.coarse_residuals, [[residual; 22]; 2]);
                }
            }
        }
    }
}

#[test]
fn tf_direct_narrow_wide_and_differential_wrap() {
    for short in [false, true] {
        for pair_code in 0..4 {
            let uniform_coding = pair_code % 2 == 1;
            let differential = pair_code < 2;
            let mut w = Writer::default();
            w.text("1");
            w.unary(pair_code, 4);
            w.uniform(8, 22); // nine explicit bands
            for band in 0..9 {
                let alphabet = if band < 8 { 4 } else { 5 };
                let value = if band < 8 { 3 } else { 4 };
                if uniform_coding {
                    w.uniform(value, alphabet);
                } else {
                    w.unary(value, alphabet);
                }
            }
            let data = w.bytes();
            let mut bits = Bits::new(&data, 0);
            let actual = time_frequency(&mut bits, 22, short).unwrap();
            assert_eq!(bits.position, w.0.len());
            let mut expected = [0; 22];
            match (short, differential) {
                (false, false) => {
                    expected[..8].fill(3);
                    expected[8] = 4;
                }
                (true, false) => expected[..9].fill(-3),
                (false, true) => {
                    expected[..8].copy_from_slice(&[2, 0, 2, 0, 2, 0, 2, 0]);
                    expected[8..].fill(3);
                }
                (true, true) => {
                    expected[..8].copy_from_slice(&[-2, 0, -2, 0, -2, 0, -2, 0]);
                    expected[8..].fill(-2);
                }
            }
            assert_eq!(actual, expected);
        }
    }
    let mut bits = Bits::new(&[0], 0);
    assert_eq!(time_frequency(&mut bits, 22, true).unwrap(), [0; 22]);
    assert_eq!(bits.position, 1);
}

#[test]
fn primary_q10_golden_vector_floor_and_signed_narrowing() {
    let mut p = Fixture::default().parse(&mut FullBandPrefixParser::new());
    p.coarse_residuals[0][..4].copy_from_slice(&[1, -1, 32, 2]);
    let out = p.reconstruct_primary(&[[i32::MAX; 22]; 2]).unwrap();
    assert_eq!(&out[0][..5], &[1024, -77, 32742, -20922, -21536]);
    assert_eq!(out[1], [0; 22]);
    p.is_sync = false;
    p.coarse_residuals = [[0; 22]; 2];
    let mut history = [[0; 22]; 2];
    history[0][..6].copy_from_slice(&[i32::MIN, -16385, -1, 32768, 65535, i32::MAX]);
    let saved = history;
    let out = p.reconstruct_primary(&history).unwrap();
    assert_eq!(&out[0][..6], &[-9824, -9504, -1, -18016, -1, -1]);
    assert_eq!(history, saved);
}

#[test]
fn primary_clears_inactive_planes_and_preserves_silent_history() {
    for sync in [true, false] {
        for channels in [1, 2] {
            for coding in [1, 2, 3] {
                let mut parser = FullBandPrefixParser::new();
                Fixture {
                    channels,
                    ..Fixture::default()
                }
                .parse(&mut parser);
                let p = Fixture {
                    sync,
                    channels,
                    coding,
                    ..Fixture::default()
                }
                .parse(&mut parser);
                let output = p.reconstruct_primary(&[[123; 22]; 2]).unwrap();
                if channels == 1 {
                    assert_eq!(output[1], [0; 22]);
                }
                if channels == 2 && coding >= 2 {
                    assert_eq!(output[1 - p.first_effective_channel as usize], [-32768; 22]);
                }
                if coding == 1 {
                    assert_eq!(output[0], [if sync { 0 } else { 123 }; 22]);
                }
            }
        }
    }
}

#[test]
fn primary_rejects_invalid_public_dimensions_and_residuals() {
    let p = Fixture::default().parse(&mut FullBandPrefixParser::new());
    for case in 0..11 {
        let mut bad = p.clone();
        match case {
            0 => bad.channels = 0,
            1 => bad.channels = 3,
            2 => bad.effective_channels = 0,
            3 => bad.effective_channels = 3,
            4 => bad.first_effective_channel = 255,
            5 => bad.effective_bands = 0,
            6 => bad.effective_bands = 23,
            7 => bad.coarse_residuals[0][0] = 33,
            8 => bad.coarse_residuals[1][21] = i32::MIN,
            9 => bad.coding_mode = CodingMode::RightOnly,
            _ => bad.effective_channels = 1,
        }
        assert!(matches!(
            bad.reconstruct_primary(&[[0; 22]; 2]),
            Err(FullBandError::Invalid(_))
        ));
    }
}

#[test]
fn truncation_preserves_lts_and_reset_requires_random_access() {
    let mut parser = FullBandPrefixParser::new();
    let mut f = Fixture {
        lts: absolute(100, 5),
        ..Fixture::default()
    };
    f.parse(&mut parser);
    f.sync = false;
    f.lts = delta(2, None);
    let (data, prefix_bits) = f.payload();
    // Below the highres threshold, every byte cut is an unambiguous truncation.
    assert!(data.len() < 170);
    let snapshot = parser.previous;
    for length in 0..prefix_bits.div_ceil(8) {
        assert!(
            matches!(parser.parse(f.stream(&data[..length]), f.info()), Err(FullBandError::NeedMoreData { minimum_bytes }) if minimum_bytes > length)
        );
        assert_eq!(parser.previous, snapshot);
    }
    assert_eq!(f.parse(&mut parser).long_term.lag, 101);
    parser.reset();
    assert_eq!(
        parser.parse(f.stream(&data), f.info()),
        Err(FullBandError::NeedRandomAccess)
    );
}

#[test]
fn configuration_changes_and_invalid_frames_invalidate_state() {
    let f = Fixture::default();
    let (data, _) = f.payload();
    for case in 0..8 {
        let mut parser = FullBandPrefixParser::new();
        f.parse(&mut parser);
        let mut stream = f.stream(&data);
        let mut info = f.info();
        info.is_sync = false;
        match case {
            0 => stream.kind = AceStreamKind::Mono,
            1 => stream.bandwidth_mode = Some(2),
            2 => info.streamset_id = 1,
            3 => stream.bandwidth_mode = None,
            4 => stream.bandwidth_mode = Some(4),
            5 => stream.kind = AceStreamKind::Lfe,
            6 => info.samples_per_frame = 512,
            _ => info.sample_rate_hz = 96000,
        }
        assert!(parser.parse(stream, info).is_err());
        assert!(parser.previous.is_none());
        f.parse(&mut parser);
    }
    let oversized = vec![0; 65536];
    let mut parser = FullBandPrefixParser::new();
    assert_eq!(
        parser.parse(f.stream(&oversized), f.info()),
        Err(FullBandError::Invalid("payload size"))
    );
    let changed = Fixture {
        bandwidth: 0,
        channels: 1,
        ..Fixture::default()
    };
    assert_eq!(changed.parse(&mut parser).effective_bands, 17);
}

#[test]
fn malformed_payloads_stay_bounded_and_deterministic() {
    let mut seed = 0x8147_63a2_u32;
    let mut a = FullBandPrefixParser::new();
    let mut b = FullBandPrefixParser::new();
    for i in 0..5000 {
        let length = i % 513;
        let mut data = vec![0; length];
        for byte in &mut data {
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            *byte = (seed >> 24) as u8;
        }
        let f = Fixture {
            sync: i % 3 == 0,
            channels: 1 + (i % 2) as u8,
            bandwidth: (i % 4) as u8,
            ..Fixture::default()
        };
        let result = a.parse(f.stream(&data), f.info());
        assert_eq!(result, b.parse(f.stream(&data), f.info()));
        if let Ok(p) = result {
            assert!(p.prefix_bits <= data.len() * 8);
            p.reconstruct_primary(&[[i32::MAX; 22]; 2]).unwrap();
        }
        assert_eq!(a.previous, b.previous);
    }
}
