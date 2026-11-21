use super::*;

#[test]
fn version_and_smoothing_are_explicit_capability_errors() {
    for (config, reason) in [
        (
            Config {
                major: 3,
                ..Config::default()
            },
            Unsupported::StreamVersion { major: 3, minor: 0 },
        ),
        (
            Config {
                pbr: true,
                ..Config::default()
            },
            Unsupported::PeakBitRateSmoothing,
        ),
    ] {
        let mut parser = NavigationParser::new();
        parser.parse(&Config::default().encode()).unwrap();
        assert_eq!(
            parser.parse(&config.encode()),
            Err(ParseError::Unsupported(reason))
        );
        assert!(parser.parameters().is_none());
    }
    let data = Config {
        short_version: false,
        minor: 63,
        ..Config::default()
    }
    .encode();
    assert_eq!(
        NavigationParser::new()
            .parse(&data)
            .unwrap()
            .parameters
            .version
            .minor,
        63
    );
}

#[test]
fn all_navigation_field_limits_are_enforced_before_payload_access() {
    let cases = [
        (
            Config {
                presentation_count: Some(33),
                ..Config::default()
            },
            Corruption::PresentationCount,
        ),
        (
            Config {
                metadata_count: Some(256),
                ..Config::default()
            },
            Corruption::ChunkCount,
        ),
        (
            Config {
                audio_count: Some(256),
                ..Config::default()
            },
            Corruption::ChunkCount,
        ),
        (
            Config {
                audio: vec![Audio::new(256, 1, &[])],
                ..Config::default()
            },
            Corruption::ChunkIndex,
        ),
        (
            Config {
                audio: vec![Audio::new(0, 256, &[])],
                ..Config::default()
            },
            Corruption::ChunkId,
        ),
        (
            Config {
                audio: vec![Audio {
                    size: Some(65536),
                    ..Audio::new(0, 1, &[])
                }],
                ..Config::default()
            },
            Corruption::ChunkSize,
        ),
        (
            Config {
                metadata: vec![Metadata {
                    size: Some(32768),
                    ..Metadata::new(vec![], false)
                }],
                ..Config::default()
            },
            Corruption::ChunkSize,
        ),
        (
            Config {
                metadata: vec![Metadata {
                    size: Some(1),
                    ..Metadata::new(vec![], true)
                }],
                ..Config::default()
            },
            Corruption::ChunkSize,
        ),
        (
            Config {
                duration: 3,
                ..Config::default()
            },
            Corruption::DurationIndex,
        ),
        (
            Config {
                clock: 3,
                ..Config::default()
            },
            Corruption::ClockIndex,
        ),
    ];
    for (config, reason) in cases {
        assert_eq!(
            NavigationParser::new().parse(&config.encode()),
            Err(corrupt(reason))
        );
    }
    let oversized = Config {
        ftoc: 512,
        audio: (0..17)
            .map(|index| Audio {
                size: Some(65535),
                ..Audio::new(index, 1, &[])
            })
            .collect(),
        ..Config::default()
    }
    .encode();
    assert_eq!(
        NavigationParser::new().parse(&oversized),
        Err(corrupt(Corruption::FrameSize))
    );
}

#[test]
fn maximum_chunk_counts_and_indices_fit_fixed_storage() {
    let config = Config {
        ftoc: 5408,
        presentations: vec![Presentation::default(); 32],
        metadata: (0..255).map(|_| Metadata::new(vec![7], false)).collect(),
        audio: (1..=255).map(|index| Audio::new(index, 0, &[])).collect(),
        ..Config::default()
    };
    let data = config.encode();
    let frame = NavigationParser::new().parse(&data).unwrap();
    assert_eq!(frame.ftoc.len(), 5408);
    assert_eq!(frame.metadata_chunks().len(), 255);
    assert_eq!(frame.audio_chunks().len(), 255);
    assert_eq!(frame.presentations().len(), 32);
    assert_eq!(frame.audio_chunk(255).unwrap().index, 255);
    assert!(frame.audio_chunk(0).is_none());
    assert!(std::mem::size_of::<NavigationParser>() < 16 * 1024);
    assert!(std::mem::size_of_val(&frame) < 16 * 1024);
}

#[test]
fn object_prefix_retains_packing_order_and_supports_all_256_ids() {
    for ids in [
        vec![0, 15, 16, 223, 224, 255],
        (0..=255).collect::<Vec<_>>(),
    ] {
        let data = Config {
            metadata: vec![Metadata::new(object_list(0, &ids), false)],
            ..Config::default()
        }
        .encode();
        let frame = NavigationParser::new().parse(&data).unwrap();
        let objects = frame.metadata_object_ids(0).unwrap();
        assert_eq!(
            objects.object_ids(),
            ids.iter().map(|&id| id as u16).collect::<Vec<_>>()
        );
        assert_eq!(objects.presentation_index, 0);
        assert!(objects.syntax_bits > 9);
    }
    let full = Config {
        full_mix: true,
        metadata: vec![Metadata::new(vec![1, 0], false)],
        ..Config::default()
    }
    .encode();
    let frame = NavigationParser::new().parse(&full).unwrap();
    let objects = frame.metadata_object_ids(0).unwrap();
    assert_eq!(objects.object_ids(), [256]);
    assert_eq!(objects.syntax_bits, 9);
}

#[test]
fn malformed_object_prefixes_do_not_publish_partial_lists() {
    let mut too_many = Writer::default();
    too_many.field(1, 8);
    too_many.variable(0, [0, 2, 4, 4]);
    too_many.variable(256, [3, 4, 6, 8]);
    let cases = [
        (
            object_list(0, &[7, 7]),
            MetadataError::InvalidField("duplicate object ID"),
        ),
        (
            object_list(1, &[7]),
            MetadataError::InvalidField("presentation index"),
        ),
        (
            too_many.bytes(),
            MetadataError::InvalidField("object count"),
        ),
        (
            vec![7],
            MetadataError::UnsupportedField {
                field: "chunk ID",
                value: 7,
            },
        ),
    ];
    for (metadata, error) in cases {
        let data = Config {
            metadata: vec![Metadata::new(metadata, false)],
            ..Config::default()
        }
        .encode();
        let frame = NavigationParser::new().parse(&data).unwrap();
        assert_eq!(frame.metadata_object_ids(0), Err(error));
        assert_eq!(
            frame.metadata_object_ids(1),
            Err(MetadataError::InvalidField("metadata chunk index"))
        );
    }
}

#[test]
fn metadata_chunks_can_belong_to_distinct_declared_presentations() {
    let config = Config {
        presentations: vec![
            Presentation::default(),
            Presentation {
                selectable: true,
                ..Presentation::default()
            },
        ],
        metadata: vec![
            Metadata::new(object_list(1, &[9]), true),
            Metadata::new(object_list(0, &[7, 8]), false),
        ],
        ..Config::default()
    };
    let data = config.encode();
    let frame = NavigationParser::new().parse(&data).unwrap();
    assert_eq!(frame.metadata_object_ids(0).unwrap().presentation_index, 1);
    assert_eq!(frame.metadata_object_ids(1).unwrap().presentation_index, 0);
    assert_eq!(frame.metadata_object_ids(1).unwrap().object_ids(), [7, 8]);
}

#[test]
fn fields_cannot_read_into_crc_or_payload_bytes() {
    let valid = Config::default().encode();
    let mut short = valid[..7].to_vec();
    // Declared seven-byte sync FTOC, only five bytes before its CRC. After the
    // length selector this leaves too few bits even for the version field.
    short[4] = 6 << 2;
    checksum(&mut short);
    short.extend_from_slice(&valid[7..]);
    assert_eq!(
        NavigationParser::new().parse(&short),
        Err(corrupt(Corruption::HeaderBounds))
    );
}

#[test]
fn deterministic_crc_valid_mutations_remain_bounded_and_do_not_panic() {
    let original = Config {
        metadata: vec![Metadata::new(object_list(0, &[1, 2, 255]), true)],
        ..Config::default()
    }
    .encode();
    let mut seed = 0x4d53_4246u32;
    for _ in 0..4000 {
        seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
        let mut data = original.clone();
        let byte = 5 + (seed as usize % (data.len() - 5));
        data[byte] ^= 1 << ((seed >> 24) & 7);
        checksum(&mut data[..96]);
        let mut parser = NavigationParser::new();
        parser.parse(&Config::default().encode()).unwrap();
        let old = parser.parameters();
        match parser.parse(&data) {
            Ok(frame) => {
                assert!(frame.consumed <= data.len());
                assert!(frame.metadata_chunks().len() <= 255);
                assert!(frame.audio_chunks().len() <= 255);
                for index in 0..frame.metadata_chunks().len() {
                    let _ = frame.metadata_object_ids(index);
                }
            }
            Err(ParseError::NeedMoreData { minimum_bytes }) => {
                assert!(minimum_bytes > data.len() && minimum_bytes <= 1024 * 1024);
                assert_eq!(parser.parameters(), old);
            }
            Err(_) => assert!(parser.parameters().is_none()),
        }
    }
}
