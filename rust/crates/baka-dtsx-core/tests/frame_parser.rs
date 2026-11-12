use baka_dtsx_core::{Corruption, FrameParser, ParseError, Unsupported};

// Tiny factual transport headers only. Payload bytes below are synthetic zeroes.
const FIRST: [u8; 11] = [
    0x40, 0x41, 0x1b, 0xf2, 0x2a, 0x18, 0x03, 0x2f, 0xd0, 0xc4, 0x8b,
];
const SYNC47: [u8; 11] = [
    0x40, 0x41, 0x1b, 0xf2, 0x2a, 0x18, 0x03, 0x30, 0x43, 0x64, 0x1c,
];
const CAR: [u8; 11] = [
    0x40, 0x41, 0x1b, 0xf2, 0x2a, 0x18, 0x03, 0x33, 0x52, 0x33, 0x5f,
];

fn padded(header: &[u8], bytes: usize) -> Vec<u8> {
    let mut data = header.to_vec();
    data.resize(bytes, 0);
    data
}

struct Writer(Vec<bool>);
impl Writer {
    fn field(&mut self, value: u64, width: u8) {
        self.0
            .extend((0..width).rev().map(|i| (value >> i) & 1 != 0));
    }
    fn variable(&mut self, mut value: u32, widths: [u8; 4]) {
        for (index, width) in widths.into_iter().enumerate() {
            if index == 3 || value < 1 << width {
                if index < 3 {
                    self.field(0, 1);
                }
                self.field(u64::from(value), width);
                return;
            }
            self.field(1, 1);
            value -= 1 << width;
        }
    }
    fn bytes(self, length: usize) -> Vec<u8> {
        let mut result = vec![0; length];
        for (i, bit) in self.0.into_iter().enumerate().take(length * 8) {
            if bit {
                result[i / 8] |= 0x80 >> (i % 8);
            }
        }
        result
    }
}

fn checksum(data: &mut [u8]) {
    let n = data.len() - 2;
    let mut reg = 0xffff_u32;
    for byte in &data[..n] {
        reg ^= u32::from(*byte) << 8;
        for _ in 0..8 {
            reg *= 2;
            if reg & 0x10000 != 0 {
                reg ^= 0x11021;
            }
        }
    }
    data[n..].copy_from_slice(&(reg as u16).to_be_bytes());
}

struct Config {
    full_mix: bool,
    duration: u64,
    clock: u64,
    multiplier: u64,
    timestamp: Option<u64>,
    id: u32,
    metadata: u32,
    audio: u32,
    ftoc: usize,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            full_mix: true,
            duration: 0,
            clock: 2,
            multiplier: 0,
            timestamp: None,
            id: 1,
            metadata: 3,
            audio: 17,
            ftoc: 20,
        }
    }
}

fn sync(config: Config) -> Vec<u8> {
    let mut w = Writer(Vec::new());
    w.field(0x40411bf2, 32);
    w.variable((config.ftoc - 1) as u32, [5, 8, 10, 12]);
    w.field(u64::from(config.full_mix), 1);
    w.field(config.duration, 2);
    w.field(1, 3); // two base durations
    w.field(config.clock, 2);
    w.field(u64::from(config.timestamp.is_some()), 1);
    if let Some(timestamp) = config.timestamp {
        w.field(timestamp, 36);
    }
    w.field(config.multiplier, 2);
    w.variable(config.metadata, [6, 9, 12, 15]);
    w.variable(config.id, [2, 4, 6, 8]);
    if config.id != 0 {
        w.variable(config.audio, [9, 11, 13, 16]);
    }
    let mut result = w.bytes(config.ftoc);
    checksum(&mut result);
    result.resize(
        config.ftoc + config.metadata as usize + config.audio as usize,
        0,
    );
    result
}

fn non_sync(size: u32) -> Vec<u8> {
    let mut w = Writer(Vec::new());
    w.field(0x71c442e8, 32);
    w.variable(7 - 1, [5, 8, 10, 12]);
    w.variable(size, [9, 11, 13, 16]);
    let mut data = w.bytes(7);
    data.resize(7 + size as usize, 0);
    data
}

#[test]
fn real_headers_split_exact_payload_ranges() {
    for (header, length) in [(FIRST, 520), (SYNC47, 593), (CAR, 1376)] {
        let data = padded(&header, length);
        let mut parser = FrameParser::new();
        let frame = parser.parse(&data).unwrap();
        assert!(frame.is_sync);
        assert_eq!(frame.parameters.clock_rate_hz, 48000);
        assert_eq!(frame.parameters.sample_rate_hz, 48000);
        assert_eq!(frame.parameters.samples_per_frame, 1024);
        assert_eq!(frame.parameters.audio_chunk_id, 1);
        assert_eq!(frame.ftoc, header);
        assert_eq!(frame.metadata.len(), 3);
        assert_eq!(frame.audio.len(), length - 14);
        assert_eq!(frame.audio.as_ptr(), data[14..].as_ptr());
        assert_eq!(frame.consumed, length);
    }
}

#[test]
fn every_truncated_byte_preserves_old_parameters_until_complete() {
    let first = padded(&FIRST, 520);
    let changed = sync(Config {
        clock: 1,
        multiplier: 1,
        timestamp: Some(0xf12345678),
        ..Config::default()
    });
    let mut parser = FrameParser::new();
    for n in 0..first.len() {
        assert!(matches!(
            parser.parse(&first[..n]),
            Err(ParseError::NeedMoreData { .. })
        ));
        assert_eq!(parser.parameters(), None);
    }
    parser.parse(&first).unwrap();
    let previous = parser.parameters();
    for n in 0..changed.len() {
        let error = parser.parse(&changed[..n]).unwrap_err();
        match error {
            ParseError::NeedMoreData { minimum_bytes } => {
                assert!(minimum_bytes > n && minimum_bytes <= changed.len())
            }
            other => panic!("unexpected {other:?} at byte {n}"),
        }
        assert_eq!(parser.parameters(), previous);
    }
    let frame = parser.parse(&changed).unwrap();
    assert_eq!(frame.parameters.sample_rate_hz, 88200);
    assert_eq!(frame.parameters.frame_duration_ticks, 1024);
    assert_eq!(frame.parameters.samples_per_frame, 2048);
    assert_eq!(frame.timestamp, Some(0xf12345678));
    let nonsync = non_sync(516);
    let parameters = parser.parameters();
    for n in 0..nonsync.len() {
        assert!(matches!(
            parser.parse(&nonsync[..n]),
            Err(ParseError::NeedMoreData { .. })
        ));
        assert_eq!(parser.parameters(), parameters);
    }
    let frame = parser.parse(&nonsync).unwrap();
    assert_eq!(frame.parameters.sample_rate_hz, 88200);
    assert_eq!(frame.timestamp, None);
    assert!(frame.metadata.is_empty());
}

#[test]
fn invalid_crc_clears_inheritance_and_reset_requires_sync() {
    let data = padded(&FIRST, 520);
    let mut parser = FrameParser::new();
    let nonsync = non_sync(516);
    assert_eq!(parser.parse(&nonsync), Err(ParseError::NeedRandomAccess));
    parser.parse(&data).unwrap();
    let mut corrupt = data.clone();
    corrupt[9] ^= 1;
    assert_eq!(
        parser.parse(&corrupt),
        Err(ParseError::Corrupt(Corruption::Crc))
    );
    assert_eq!(parser.parameters(), None);
    assert_eq!(parser.parse(&nonsync), Err(ParseError::NeedRandomAccess));
    parser.parse(&data).unwrap();
    parser.reset();
    assert_eq!(parser.parse(&nonsync), Err(ParseError::NeedRandomAccess));
}

#[test]
fn malformed_and_unsupported_fields_are_distinct() {
    let cases = [
        (
            Config {
                duration: 3,
                ..Config::default()
            },
            ParseError::Corrupt(Corruption::DurationIndex),
        ),
        (
            Config {
                clock: 3,
                ..Config::default()
            },
            ParseError::Corrupt(Corruption::ClockIndex),
        ),
        (
            Config {
                ftoc: 8,
                ..Config::default()
            },
            ParseError::Corrupt(Corruption::HeaderBounds),
        ),
        (
            Config {
                metadata: 32768,
                ..Config::default()
            },
            ParseError::Corrupt(Corruption::ChunkSize),
        ),
        (
            Config {
                audio: 65536,
                ..Config::default()
            },
            ParseError::Corrupt(Corruption::ChunkSize),
        ),
        (
            Config {
                id: 256,
                ..Config::default()
            },
            ParseError::Corrupt(Corruption::ChunkId),
        ),
        (
            Config {
                id: 0,
                ..Config::default()
            },
            ParseError::Unsupported(Unsupported::AudioChunkType(0)),
        ),
        (
            Config {
                id: 0x10,
                ..Config::default()
            },
            ParseError::Unsupported(Unsupported::AudioChunkType(0x10)),
        ),
        (
            Config {
                full_mix: false,
                ..Config::default()
            },
            ParseError::Unsupported(Unsupported::NonFullChannelMix),
        ),
    ];
    for (config, expected) in cases {
        let mut parser = FrameParser::new();
        parser.parse(&padded(&FIRST, 520)).unwrap();
        assert_eq!(parser.parse(&sync(config)), Err(expected));
        assert_eq!(parser.parameters(), None);
    }
}

#[test]
fn markers_do_not_claim_other_dts_variants() {
    for (marker, error) in [
        (
            [0xf2, 0x1b, 0x41, 0x40],
            ParseError::Unsupported(Unsupported::LittleEndianUhd),
        ),
        (
            [0x7f, 0xfe, 0x80, 0x01],
            ParseError::Unsupported(Unsupported::DtsCore),
        ),
        (
            [0x64, 0x58, 0x20, 0x25],
            ParseError::Unsupported(Unsupported::DtsHd),
        ),
        ([0; 4], ParseError::Corrupt(Corruption::Marker)),
    ] {
        assert_eq!(FrameParser::new().parse(&marker), Err(error));
    }
    // FTOC cannot be shorter than its marker and length field.
    assert_eq!(
        FrameParser::new().parse(&[0x40, 0x41, 0x1b, 0xf2, 0]),
        Err(ParseError::Corrupt(Corruption::HeaderBounds))
    );
}

#[test]
fn table_maximums_are_bounded_and_duration_is_not_assumed_1024() {
    for (ftoc, metadata, audio) in [
        (32, 63, 511),
        (288, 575, 2559),
        (1312, 4671, 10751),
        (5408, 32767, 65535),
    ] {
        let data = sync(Config {
            ftoc,
            metadata,
            audio,
            duration: 2,
            multiplier: 3,
            clock: 0,
            ..Config::default()
        });
        let frame = FrameParser::new().parse(&data).unwrap();
        assert_eq!(frame.ftoc.len(), ftoc);
        assert_eq!(frame.metadata.len(), metadata as usize);
        assert_eq!(frame.audio.len(), audio as usize);
        assert_eq!(frame.parameters.frame_duration_ticks, 768);
        assert_eq!(frame.parameters.sample_rate_hz, 256000);
        assert_eq!(frame.parameters.samples_per_frame, 6144);
    }
}

#[test]
fn concatenated_frames_and_two_instances_keep_boundaries() {
    let first = padded(&FIRST, 520);
    let second = non_sync(516);
    let concatenated = [first.as_slice(), second.as_slice()].concat();
    let mut a = FrameParser::new();
    let mut b = FrameParser::new();
    let consumed = a.parse(&concatenated).unwrap().consumed;
    assert_eq!(consumed, first.len());
    b.parse(&sync(Config {
        clock: 1,
        ..Config::default()
    }))
    .unwrap();
    assert_eq!(
        a.parse(&concatenated[consumed..])
            .unwrap()
            .parameters
            .sample_rate_hz,
        48000
    );
    assert_eq!(b.parse(&second).unwrap().parameters.sample_rate_hz, 44100);
    b.reset();
    assert_eq!(a.parse(&second).unwrap().parameters.sample_rate_hz, 48000);
}

#[test]
fn deterministic_corrupt_inputs_do_not_panic_or_escape_input_ranges() {
    let mut seed = 0xd754112ac9930b47_u64;
    let mut parser = FrameParser::new();
    for i in 0..4000 {
        let mut data = sync(Config::default());
        for byte in &mut data {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            if seed & 3 == 0 {
                *byte ^= seed as u8;
            }
        }
        if i % 2 == 0 {
            checksum(&mut data[..20]);
        }
        data.truncate(i % (data.len() + 1));
        match parser.parse(&data) {
            Ok(frame) => {
                assert!(frame.consumed <= data.len());
                assert_eq!(
                    frame.consumed,
                    frame.ftoc.len() + frame.metadata.len() + frame.audio.len()
                );
            }
            Err(ParseError::NeedMoreData { minimum_bytes }) => assert!(minimum_bytes > data.len()),
            Err(_) => assert_eq!(parser.parameters(), None),
        }
    }
}
