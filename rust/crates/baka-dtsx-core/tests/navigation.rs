use baka_dtsx_core::{
    Corruption, FrameParser, MetadataError, NavigationParser, ParseError, Unsupported,
};

#[path = "navigation/limits.rs"]
mod limits;
#[path = "navigation/support.rs"]
mod support;
use support::{Audio, Config, List, Metadata, Presentation, Writer, checksum, object_list};

fn corrupt(reason: Corruption) -> ParseError {
    ParseError::Corrupt(reason)
}

#[test]
fn factual_full_mix_headers_match_the_existing_parser_and_borrow_input() {
    for (hex, total) in [
        ("40411bf22a18032fd0c48b", 520),
        ("40411bf22a18033043641c", 593),
        ("40411bf22a18033352335f", 1376),
    ] {
        let mut data: Vec<_> = hex
            .as_bytes()
            .as_chunks::<2>()
            .0
            .iter()
            .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap())
            .collect();
        data.resize(total, 0);
        let ordinary = FrameParser::new().parse(&data).unwrap();
        let mut navigator = NavigationParser::new();
        let frame = navigator.parse(&data).unwrap();
        assert_eq!(frame.consumed, ordinary.consumed);
        assert_eq!(frame.ftoc, ordinary.ftoc);
        assert_eq!(
            frame.parameters.sample_rate_hz,
            ordinary.parameters.sample_rate_hz
        );
        assert_eq!(
            frame.parameters.samples_per_frame,
            ordinary.parameters.samples_per_frame
        );
        assert!(frame.parameters.full_channel_mix);
        assert_eq!(frame.metadata_chunks().len(), 1);
        assert_eq!(
            frame.metadata_chunks().next().unwrap().bytes(),
            ordinary.metadata
        );
        let audio = frame.audio_chunk(0).unwrap();
        assert_eq!(audio.id, ordinary.parameters.audio_chunk_id);
        assert_eq!(audio.bytes.as_ptr(), ordinary.audio.as_ptr());
        assert_eq!(frame.presentations().len(), 1);
        assert!(frame.presentations()[0].selectable);
        navigator.reset();
        assert_eq!(audio.bytes.len(), total - 14);
    }
}

#[test]
fn generic_navigation_preserves_dependencies_mask_payloads_and_timing() {
    let config = Config {
        clock: 1,
        duration: 2,
        duration_multiplier: 1,
        multiplier: 1,
        timestamp: Some((1u64 << 36) - 1),
        reserved: true,
        interactive: true,
        presentations: vec![
            Presentation::default(),
            Presentation {
                selectable: true,
                dependencies: 1,
                lists: vec![List::updated(0, 4, 0)],
            },
            Presentation {
                selectable: true,
                dependencies: 3,
                lists: vec![List::updated(0, 8, 0xa5)],
            },
            Presentation {
                selectable: true,
                dependencies: 1,
                lists: vec![List::updated(0, 16, 0x8001)],
            },
            Presentation {
                selectable: true,
                dependencies: 1,
                lists: vec![List::updated(0, 32, u32::MAX)],
            },
        ],
        audio: vec![Audio::new(255, 4, &[7, 8, 9])],
        ..Config::default()
    };
    let data = config.encode();
    let frame = NavigationParser::new().parse(&data).unwrap();
    assert_eq!(frame.timestamp, config.timestamp);
    assert_eq!(frame.parameters.frame_duration_ticks, 768);
    assert_eq!(frame.parameters.clock_rate_hz, 44100);
    assert_eq!(frame.parameters.sample_rate_hz, 88200);
    assert_eq!(frame.parameters.samples_per_frame, 1536);
    assert!(frame.parameters.interactivity_limits_present);
    assert!(frame.parameters.reserved_stream);
    assert!(!frame.presentations()[0].selectable);
    for (index, width, raw, offset) in [
        (1, 4, 0, 0),
        (2, 8, 0xa5, 16),
        (3, 16, 0x8001, 272),
        (4, 32, u32::MAX, 65808),
    ] {
        let mask = frame.presentations()[index]
            .explicit_object_list(0)
            .unwrap();
        assert_eq!(
            (mask.bit_width(), mask.payload(), mask.prefix_offset()),
            (width, raw, offset)
        );
    }
    assert_eq!(frame.presentations()[2].dependency_mask, 3);
    assert!(frame.presentations()[2].explicit_object_list(1).is_none());
    assert!(frame.presentations()[2].explicit_object_list(255).is_none());
    assert_eq!(frame.audio_chunk(255).unwrap().bytes, [7, 8, 9]);
    // Navigation support must not implicitly enable the PCM parser's scope.
    assert_eq!(
        FrameParser::new().parse(&data),
        Err(ParseError::Unsupported(Unsupported::NonFullChannelMix))
    );
}

#[test]
fn non_sync_inherits_by_chunk_index_and_preserves_packing_order() {
    let mut parser = NavigationParser::new();
    let initial = Config {
        audio: vec![Audio::new(9, 1, &[9]), Audio::new(255, 3, &[2])],
        ..Config::default()
    };
    parser.parse(&initial.encode()).unwrap();
    let next = Config {
        is_sync: false,
        audio: vec![
            Audio::inherited(255, &[3, 4]),
            Audio::inherited(9, &[5]),
            Audio::new(7, 0, &[]),
        ],
        ..initial.clone()
    };
    let data = next.encode();
    let frame = parser.parse(&data).unwrap();
    assert!(frame.timestamp.is_none());
    assert!(!frame.is_sync);
    let chunks: Vec<_> = frame.audio_chunks().collect();
    assert_eq!(
        chunks
            .iter()
            .map(|c| (c.packing_index, c.index, c.id))
            .collect::<Vec<_>>(),
        [(0, 255, 3), (1, 9, 1), (2, 7, 0)]
    );
    assert_eq!(chunks[0].bytes, [3, 4]);
    assert_eq!(chunks[1].bytes, [5]);
    assert!(chunks[2].bytes.is_empty());
    let update = Config {
        audio: vec![Audio::new(9, 4, &[6])],
        ..next.clone()
    }
    .encode();
    parser.parse(&update).unwrap();
    let inherited = Config {
        audio: vec![Audio::inherited(9, &[7])],
        ..next
    }
    .encode();
    assert_eq!(
        parser.parse(&inherited).unwrap().audio_chunk(9).unwrap().id,
        4
    );
}

#[test]
fn explicit_list_updates_inherit_and_distinguish_zero_from_absent() {
    let initial = Config {
        presentations: vec![
            Presentation::default(),
            Presentation {
                selectable: true,
                dependencies: 1,
                lists: vec![List::updated(0, 8, 0x83)],
            },
        ],
        ..Config::default()
    };
    let mut parser = NavigationParser::new();
    parser.parse(&initial.encode()).unwrap();
    let mut next = Config {
        is_sync: false,
        audio: vec![Audio::inherited(0, &[1])],
        ..initial
    };
    next.presentations[1].lists[0].update = None;
    let data = next.encode();
    assert_eq!(
        parser.parse(&data).unwrap().presentations()[1]
            .explicit_object_list(0)
            .unwrap()
            .payload(),
        0x83
    );
    next.presentations[1].lists[0].update = Some((4, 0));
    let data = next.encode();
    let frame = parser.parse(&data).unwrap();
    assert_eq!(
        frame.presentations()[1]
            .explicit_object_list(0)
            .unwrap()
            .payload(),
        0
    );
    assert!(frame.presentations()[0].explicit_object_list(0).is_none());
}

#[test]
fn every_byte_truncation_keeps_prior_parameters_and_chunk_id_history() {
    let mut parser = NavigationParser::new();
    parser.parse(&Config::default().encode()).unwrap();
    let old = parser.parameters();
    let changed = Config {
        is_sync: false,
        metadata: vec![Metadata::new(object_list(0, &[7, 255]), true)],
        audio: vec![Audio::new(0, 4, &[1, 2, 3, 4])],
        ..Config::default()
    }
    .encode();
    let inherited = Config {
        is_sync: false,
        audio: vec![Audio::inherited(0, &[1])],
        ..Config::default()
    }
    .encode();
    for end in 0..changed.len() {
        assert!(
            matches!(parser.parse(&changed[..end]), Err(ParseError::NeedMoreData { minimum_bytes }) if minimum_bytes > end)
        );
        assert_eq!(parser.parameters(), old);
        let mut checkpoint = parser.clone();
        assert_eq!(
            checkpoint
                .parse(&inherited)
                .unwrap()
                .audio_chunk(0)
                .unwrap()
                .id,
            1
        );
    }
    assert_eq!(
        parser.parse(&changed).unwrap().audio_chunk(0).unwrap().id,
        4
    );
    assert_eq!(
        parser.parse(&inherited).unwrap().audio_chunk(0).unwrap().id,
        4
    );
}

#[test]
fn incomplete_new_sync_does_not_replace_presentation_or_registry_state() {
    let initial = Config {
        presentations: vec![
            Presentation::default(),
            Presentation {
                selectable: true,
                dependencies: 1,
                lists: vec![List::updated(0, 4, 5)],
            },
        ],
        ..Config::default()
    };
    let mut parser = NavigationParser::new();
    parser.parse(&initial.encode()).unwrap();
    let changed = Config {
        clock: 1,
        audio: vec![Audio::new(0, 3, &[1, 2, 3])],
        ..Config::default()
    }
    .encode();
    for end in 0..changed.len() {
        assert!(matches!(
            parser.parse(&changed[..end]),
            Err(ParseError::NeedMoreData { .. })
        ));
        let mut clone = parser.clone();
        let next = Config {
            is_sync: false,
            presentations: vec![
                Presentation::default(),
                Presentation {
                    selectable: true,
                    dependencies: 1,
                    lists: vec![List {
                        dependent: 0,
                        update: None,
                    }],
                },
            ],
            audio: vec![Audio::inherited(0, &[4])],
            ..Config::default()
        }
        .encode();
        let frame = clone.parse(&next).unwrap();
        assert_eq!(frame.presentations().len(), 2);
        assert_eq!(
            frame.presentations()[1]
                .explicit_object_list(0)
                .unwrap()
                .payload(),
            5
        );
        assert_eq!(frame.parameters.clock_rate_hz, 48000);
        assert_eq!(frame.audio_chunk(0).unwrap().id, 1);
    }
}

#[test]
fn crc_is_checked_on_every_generic_frame_and_failure_requires_sync() {
    let mut parser = NavigationParser::new();
    parser.parse(&Config::default().encode()).unwrap();
    let mut next = Config {
        is_sync: false,
        audio: vec![Audio::inherited(0, &[1])],
        ..Config::default()
    }
    .encode();
    next[95] ^= 1;
    assert_eq!(parser.parse(&next), Err(corrupt(Corruption::Crc)));
    assert!(parser.parameters().is_none());
    next[95] ^= 1;
    assert_eq!(parser.parse(&next), Err(ParseError::NeedRandomAccess));
    parser.parse(&Config::default().encode()).unwrap();
    assert!(parser.parse(&next).is_ok());
}

#[test]
fn metadata_crc_covers_id_and_body_and_is_excluded_from_object_prefix() {
    let config = Config {
        metadata: vec![Metadata::new(object_list(0, &[15, 224, 255]), true)],
        ..Config::default()
    };
    let mut data = config.encode();
    let mut parser = NavigationParser::new();
    let frame = parser.parse(&data).unwrap();
    let chunk = frame.metadata_chunks().next().unwrap();
    assert!(chunk.crc_present());
    assert_eq!(chunk.bytes().len(), chunk.payload().len() + 2);
    assert_eq!(
        frame.metadata_object_ids(0).unwrap().object_ids(),
        [15, 224, 255]
    );
    data[config.ftoc + 1] ^= 1;
    assert_eq!(parser.parse(&data), Err(corrupt(Corruption::MetadataCrc)));
    assert!(parser.parameters().is_none());
    // A valid CRC cannot serve as the missing object ID bits.
    let mut w = Writer::default();
    w.field(1, 8);
    w.variable(0, [0, 2, 4, 4]);
    w.variable(0, [3, 4, 6, 8]);
    w.field(1, 1);
    let short = Config {
        metadata: vec![Metadata::new(w.bytes(), true)],
        ..Config::default()
    }
    .encode();
    let frame = parser.parse(&short).unwrap();
    assert!(matches!(
        frame.metadata_object_ids(0),
        Err(MetadataError::NeedMoreData { .. })
    ));
}

#[test]
fn disappeared_chunk_ids_survive_only_while_the_registry_slot_is_retained() {
    let mut parser = NavigationParser::new();
    parser
        .parse(
            &Config {
                audio: vec![Audio::new(7, 1, &[7])],
                ..Config::default()
            }
            .encode(),
        )
        .unwrap();
    let empty = Config {
        is_sync: false,
        audio: vec![],
        ..Config::default()
    }
    .encode();
    parser.parse(&empty).unwrap();
    let restore = Config {
        is_sync: false,
        audio: vec![Audio::inherited(7, &[8])],
        ..Config::default()
    }
    .encode();
    assert_eq!(
        parser
            .clone()
            .parse(&restore)
            .unwrap()
            .audio_chunk(7)
            .unwrap()
            .id,
        1
    );
    let reuse = Config {
        is_sync: false,
        audio: vec![Audio::new(9, 4, &[9])],
        ..Config::default()
    }
    .encode();
    parser.parse(&reuse).unwrap();
    assert_eq!(
        parser.parse(&restore),
        Err(corrupt(Corruption::UnknownChunkId))
    );
    assert!(parser.parameters().is_none());
}

#[test]
fn zero_id_chunks_consume_no_size_field_and_can_be_inherited() {
    let initial = Config {
        audio: vec![Audio::new(7, 0, &[]), Audio::new(9, 1, &[9])],
        ..Config::default()
    };
    let mut parser = NavigationParser::new();
    let data = initial.encode();
    assert!(
        parser
            .parse(&data)
            .unwrap()
            .audio_chunk(7)
            .unwrap()
            .bytes
            .is_empty()
    );
    let next = Config {
        is_sync: false,
        audio: vec![Audio::inherited_empty(7), Audio::inherited(9, &[4])],
        ..initial
    }
    .encode();
    let frame = parser.parse(&next).unwrap();
    assert_eq!(frame.audio_chunk(7).unwrap().id, 0);
    assert_eq!(frame.audio_chunk(9).unwrap().bytes, [4]);
}

#[test]
fn duplicate_indices_and_new_indices_without_ids_are_corrupt() {
    let duplicate = Config {
        audio: vec![Audio::new(9, 1, &[1]), Audio::new(9, 3, &[2])],
        ..Config::default()
    }
    .encode();
    assert_eq!(
        NavigationParser::new().parse(&duplicate),
        Err(corrupt(Corruption::DuplicateChunkIndex))
    );
    let mut parser = NavigationParser::new();
    parser.parse(&Config::default().encode()).unwrap();
    let unknown = Config {
        is_sync: false,
        audio: vec![Audio::inherited(9, &[1])],
        ..Config::default()
    }
    .encode();
    assert_eq!(
        parser.parse(&unknown),
        Err(corrupt(Corruption::UnknownChunkId))
    );
}

#[test]
fn sync_reset_clone_instances_and_concatenated_frames_are_isolated() {
    let first = Config {
        audio: vec![Audio::new(9, 1, &[2])],
        ..Config::default()
    }
    .encode();
    let second = Config {
        clock: 1,
        audio: vec![Audio::new(9, 3, &[4])],
        ..Config::default()
    }
    .encode();
    let follow = Config {
        is_sync: false,
        audio: vec![Audio::inherited(9, &[5])],
        ..Config::default()
    }
    .encode();
    let mut a = NavigationParser::new();
    a.parse(&first).unwrap();
    let mut clone = a.clone();
    let mut b = NavigationParser::new();
    b.parse(&second).unwrap();
    assert_eq!(a.parse(&follow).unwrap().audio_chunk(9).unwrap().id, 1);
    assert_eq!(clone.parse(&follow).unwrap().audio_chunk(9).unwrap().id, 1);
    assert_eq!(b.parse(&follow).unwrap().audio_chunk(9).unwrap().id, 3);
    let mut both = first.clone();
    both.extend_from_slice(&second);
    assert_eq!(a.parse(&both).unwrap().consumed, first.len());
    assert_eq!(
        a.parse(&both[first.len()..])
            .unwrap()
            .parameters
            .clock_rate_hz,
        44100
    );
    a.reset();
    assert_eq!(a.parse(&follow), Err(ParseError::NeedRandomAccess));
    assert!(clone.parse(&follow).is_ok());
}
