use super::*;
use crate::AceFrameParser;

#[derive(Clone, Default)]
struct Writer(Vec<bool>);
impl Writer {
    fn put(&mut self, value: u32, width: u8) {
        self.0
            .extend((0..width).rev().map(|i| (value >> i) & 1 != 0));
    }
    fn bytes(&self) -> Vec<u8> {
        let mut bytes = vec![0; self.0.len().div_ceil(8)];
        for (i, &bit) in self.0.iter().enumerate() {
            bytes[i / 8] |= u8::from(bit) << (7 - i % 8);
        }
        bytes
    }
}
fn prefix() -> Writer {
    let mut w = Writer::default();
    w.put(1, 8);
    w.put(0, 1); // presentation 0
    w
}
fn layout(index: u8, mask: u32, exceptions: bool) -> Writer {
    let mut w = prefix();
    w.put(0, 5); // scales + static loudness
    w.put(0, 3); // channel representation
    w.put(index.into(), 4);
    if index >= 14 {
        w.put(mask, if index == 14 { 16 } else { 32 });
    }
    if index > 1 {
        w.put(exceptions.into(), 1);
    }
    w
}
fn metadata(index: u8, mask: u32) -> FullChannelMixMetadata {
    let mut w = layout(index, mask, false);
    w.put(0, 1); // absent gain
    FullChannelMixMetadata::parse(&w.bytes()).unwrap()
}
fn six_channel_ace() -> Vec<u8> {
    // Factual header only. Compressed payload is zero, never decoded here.
    let mut data = vec![0xbf, 0x8a, 0x82, 0xd8, 0x81, 0x8a, 0x68];
    data.resize(506, 0);
    data
}

#[test]
fn observed_sync_metadata_and_symbolic_speakers() {
    use Speaker::*;
    for (data, index, mask, expected) in [
        ([1, 0, 0x18], 3, 15, vec![C, L, R, Ls, Rs, Lfe1]),
        (
            [1, 0, 0x38],
            7,
            0x802f,
            vec![C, L, R, Ls, Rs, Lfe1, Lh, Rh, Lhr, Rhr],
        ),
    ] {
        let m = FullChannelMixMetadata::parse(&data).unwrap();
        assert_eq!(m.layout_index, index);
        assert_eq!(m.layout.mask(), mask);
        assert_eq!(m.layout.speakers().collect::<Vec<_>>(), expected);
        assert_eq!(m.syntax_bits, 23);
        assert_eq!(m.scales.inherited_db(), [None; 4]);
        assert!(m.loudness.is_none());
        assert!(!m.gain.present);
        assert_eq!(m.exceptions().len(), 0);
    }
}

#[test]
fn derived_routing_uses_groups_instead_of_channel_count() {
    use Speaker::*;
    let bytes = six_channel_ace();
    let ace = AceFrameParser::new().parse(&bytes).unwrap();
    for (mask, expected, slots) in [
        (15, vec![Lfe1, C, L, R, Ls, Rs], vec![5, 0, 1, 2, 3, 4]),
        (
            0x1882,
            vec![Lfe2, Ch, L, R, Lss, Rss],
            vec![5, 2, 0, 1, 3, 4],
        ),
    ] {
        let m = metadata(14, mask);
        let r = SpeakerRouting::new(&m, &ace).unwrap();
        assert_eq!(
            r.routes().iter().map(|r| r.speaker).collect::<Vec<_>>(),
            expected
        );
        assert_eq!(
            r.routes().iter().map(|r| r.destination).collect::<Vec<_>>(),
            slots
        );
        assert_eq!(
            r.routes()
                .iter()
                .map(|r| r.source.stream_index)
                .collect::<Vec<_>>(),
            [0, 1, 2, 2, 3, 3]
        );
    }
    // Six channels, but no LFE and the wrong mono/stereo grouping.
    assert_eq!(
        SpeakerRouting::new(&metadata(14, 0x193), &ace),
        Err(MetadataError::ChannelMismatch)
    );
    assert_eq!(
        SpeakerRouting::new(&metadata(1, 0), &ace),
        Err(MetadataError::ChannelMismatch)
    );
}

#[test]
fn explicit_masks_and_reserved_layout_are_distinct() {
    for index in [14, 15] {
        assert_eq!(metadata(index, 15).layout, metadata(3, 0).layout);
    }
    for index in [8, 14, 15, 255] {
        assert!(SpeakerLayout::from_index(index).is_err());
    }
    for index in [0, 1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13] {
        assert!(SpeakerLayout::from_index(index).is_ok());
    }
    assert_eq!(SpeakerLayout::new(0xfffff).unwrap().channels(), 32);
    assert!(SpeakerLayout::new(0).is_err());
    assert!(SpeakerLayout::new(1 << 20).is_err());
    for mask in [0, 0x1008, 0xfffff, 1 << 31] {
        let mut w = layout(15, mask, false);
        w.put(0, 1);
        assert!(FullChannelMixMetadata::parse(&w.bytes()).is_err());
    }
}

#[test]
fn scales_preserve_presence_and_inherit_from_larger_layout() {
    let mut w = prefix();
    for field in [Some(31), None, Some(0), None] {
        w.put(field.is_some().into(), 1);
        if let Some(code) = field {
            w.put(code, 5);
        }
    }
    w.put(0, 1);
    w.put(0, 3);
    w.put(0, 4);
    w.put(0, 1);
    let m = FullChannelMixMetadata::parse(&w.bytes()).unwrap();
    assert_eq!(m.scales.0, [None, Some(-25), None, Some(6)]);
    assert_eq!(
        m.scales.inherited_db(),
        [Some(-25), Some(-25), Some(6), Some(6)]
    );
    assert_eq!(
        PresentationScales([Some(0), None, None, None]).inherited_db(),
        [Some(0), None, None, None]
    );
}

#[test]
fn static_loudness_retains_each_profile_and_raw_curve() {
    let mut w = prefix();
    w.put(0, 4);
    w.put(1, 1);
    w.put(37, 6);
    w.put(2, 2);
    w.put(1, 1);
    w.put(15, 4);
    w.put(32767, 15);
    w.put(1, 1);
    for code in [0, 1, 2, 31, 62, 63] {
        w.put(code, 6);
    }
    w.put(1, 1);
    w.put(5, 4);
    w.put(0, 1);
    w.put(0, 1);
    w.put(0, 1);
    w.put(0, 3);
    w.put(1, 4);
    w.put(0, 1);
    let m = FullChannelMixMetadata::parse(&w.bytes()).unwrap();
    let loud = m.loudness.unwrap();
    assert_eq!((loud.measurement_code, loud.measurement_type), (37, 2));
    assert_eq!(loud.profiles[0].curve, Some(DrcCurve::Custom(32767)));
    assert_eq!(loud.profiles[0].smoothing, Some([0, 1, 2, 31, 62, 63]));
    assert_eq!(loud.profiles[1].curve, Some(DrcCurve::Preset(5)));
    assert_eq!(loud.profiles[2], DrcProfile::default());
    for end in 0..w.bytes().len() - 1 {
        assert!(FullChannelMixMetadata::parse(&w.bytes()[..end]).is_err());
    }
}

#[test]
fn representation_is_preserved_and_not_mislabeled_as_discrete_channels() {
    let bytes = six_channel_ace();
    let ace = AceFrameParser::new().parse(&bytes).unwrap();
    for representation in 0..8 {
        let mut w = prefix();
        w.put(0, 5);
        w.put(representation, 3);
        if representation != 3 {
            w.put(3, 4);
            w.put(0, 1);
        }
        w.put(0, 1);
        let parsed = FullChannelMixMetadata::parse(&w.bytes());
        if representation < 4 {
            let m = parsed.unwrap();
            assert_eq!(SpeakerRouting::new(&m, &ace).is_ok(), representation == 0);
            if representation == 3 {
                assert_eq!(m.layout.mask(), 2);
            }
        } else {
            assert!(parsed.is_err());
        }
    }
}

#[test]
fn gain_absent_no_update_zero_and_invalid_codes() {
    for code in 0..64 {
        let mut w = layout(0, 0, false);
        w.put(1, 1);
        w.put(1, 1);
        w.put(code, 6);
        let parsed = FullChannelMixMetadata::parse(&w.bytes());
        if code <= 60 {
            assert_eq!(
                parsed.unwrap().gain,
                ObjectGain {
                    present: true,
                    update: Some(code as u8)
                }
            );
        } else {
            assert!(parsed.is_err());
        }
    }
    let mut w = layout(0, 0, false);
    w.put(1, 1);
    w.put(0, 1);
    assert_eq!(
        FullChannelMixMetadata::parse(&w.bytes()).unwrap().gain,
        ObjectGain {
            present: true,
            update: None
        }
    );
}

fn exceptions() -> Writer {
    let mut w = layout(3, 0, true);
    w.put(0, 1); // no gain
    w.put(1, 1);
    w.put(3, 2); // reuse, four sets
    for selector in 0..4 {
        w.put(1, 1); // signed
        for _ in 0..selector {
            w.put(1, 1);
        }
        if selector < 3 {
            w.put(0, 1);
        }
        w.put(2, [12, 16, 20, 32][selector]); // LR, no cumulative offset
        w.put((selector % 2) as u32, 1);
        for source in 0..5 {
            // C L R Ls Rs (no LFE)
            w.put(if source == 0 { 3 } else { 1 }, 2);
            w.put(1, 1);
            w.put(60, 6);
            if source == 0 {
                w.put(0, 1);
                w.put(1, 6);
            }
        }
    }
    w.put(1, 1);
    w.put(1, 1);
    w.put(31, 5);
    w
}

#[test]
fn all_exception_selector_widths_signed_contributions_and_smoothing() {
    let w = exceptions();
    let m = FullChannelMixMetadata::parse(&w.bytes()).unwrap();
    assert_eq!(m.exceptions().len(), 4);
    assert!(m.reuse_exceptions_for_same_mask);
    assert!(m.smoothing_present);
    assert_eq!(m.smoothing_update, Some(31));
    for (i, exception) in m.exceptions().enumerate() {
        assert_eq!(exception.destination.mask(), 2);
        assert_eq!(exception.extend_to_superset, i % 2 == 1);
        assert_eq!(exception.source_channels(), 5);
        assert_eq!(exception.coefficients(0), Some([-60, 1].as_slice()));
        assert_eq!(exception.coefficients(4), Some([-60, 0].as_slice()));
        assert!(exception.coefficients(5).is_none());
    }
    assert_eq!(m.syntax_bits, w.0.len());
    for end in 0..w.bytes().len() {
        assert!(FullChannelMixMetadata::parse(&w.bytes()[..end]).is_err());
    }
}

#[test]
fn tails_are_bounded_but_not_assumed_zero_and_stateless_errors_do_not_poison() {
    let mut data = vec![1, 0, 0x19]; // nonzero alignment bit
    assert!(FullChannelMixMetadata::parse(&data).is_ok());
    data.extend([0xff; 31]);
    assert!(FullChannelMixMetadata::parse(&data).is_ok());
    data.push(0);
    assert!(FullChannelMixMetadata::parse(&data).is_err());
    assert!(FullChannelMixMetadata::parse(&[2, 0, 0x18]).is_err());
    assert!(FullChannelMixMetadata::parse(&[1, 0x80, 0x18]).is_err());
    assert!(FullChannelMixMetadata::parse(&vec![0; 32768]).is_err());
    assert!(FullChannelMixMetadata::parse(&[1, 0, 0x18]).is_ok());
}

#[test]
fn deterministic_malformed_inputs_never_panic() {
    let mut seed = 13u32;
    for size in 0..512 {
        let bytes: Vec<_> = (0..size)
            .map(|_| {
                seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                (seed >> 24) as u8
            })
            .collect();
        let _ = FullChannelMixMetadata::parse(&bytes);
    }
    let valid = exceptions().bytes();
    for bit in 0..valid.len() * 8 {
        let mut changed = valid.clone();
        changed[bit / 8] ^= 1 << (bit % 8);
        let _ = FullChannelMixMetadata::parse(&changed);
    }
}

#[test]
fn unsigned_exception_indices_and_destinations_are_checked() {
    for code in [0, 60, 61, 63] {
        let mut w = layout(3, 0, true);
        w.put(0, 1);
        w.put(0, 1);
        w.put(0, 2); // reuse false, one exception
        w.put(0, 1);
        w.put(0, 1);
        w.put(1, 12);
        w.put(0, 1); // unsigned, C destination
        for _ in 0..5 {
            w.put(1, 1);
            w.put(code, 6);
        }
        w.put(1, 1);
        w.put(0, 1); // smoothing present but no update
        let parsed = FullChannelMixMetadata::parse(&w.bytes());
        if code <= 60 {
            let m = parsed.unwrap();
            assert_eq!(
                m.exceptions().next().unwrap().coefficients(0),
                Some([code as i8].as_slice())
            );
            assert!(m.smoothing_present);
            assert_eq!(m.smoothing_update, None);
        } else {
            assert!(parsed.is_err());
        }
    }
    for mask in [0, 8, 0x1000, 1 << 31] {
        let mut w = layout(3, 0, true);
        w.put(0, 1);
        w.put(0, 1);
        w.put(0, 2);
        w.put(0, 1);
        w.put(7, 3);
        w.put(mask, 32);
        assert!(FullChannelMixMetadata::parse(&w.bytes()).is_err());
    }
}
