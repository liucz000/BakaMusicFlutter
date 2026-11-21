use super::*;
#[path = "catalog_tests.rs"]
mod catalog;
#[path = "selection_tests.rs"]
mod selection;
#[path = "spatial_tests.rs"]
mod spatial;
use crate::hpx::headphone::spatial::SpatialMode;
fn append(raw: &mut Vec<u8>, values: impl IntoIterator<Item = u32>) {
    for v in values {
        raw.extend(v.to_le_bytes());
    }
}
fn metadata() -> Metadata {
    Metadata {
        id: "synthetic-6".into(),
        title: "Synthetic test".into(),
        attribution: "Project-authored numerical test data".into(),
    }
}
fn fixture(channels: usize) -> Vec<(Kind, Vec<u8>)> {
    let mask = if channels == 6 {
        63
    } else {
        63 | (1 << 13) | (1 << 15) | (1 << 23) | (1 << 24)
    };
    let mut room = b"BHPXRM01".to_vec();
    append(&mut room, [48000, mask, 2, 0]);
    append(
        &mut room,
        [0.7_f32, 0.3, -0.25, 0.8, -0.4].map(f32::to_bits),
    );
    room.extend(b"BHPRVB01");
    append(&mut room, [48000, (-3_f32).to_bits(), 2_f32.to_bits(), 400]);
    for i in 0..9 {
        append(
            &mut room,
            [
                0_f32,
                0.,
                if (3..7).contains(&i) { 0.5 } else { 1. },
                0.,
                0.,
            ]
            .map(f32::to_bits),
        );
    }
    append(&mut room, [0.5_f32.to_bits(); 4]);
    append(&mut room, [31, 47, 59, 71]);
    append(&mut room, vec![0.1_f32.to_bits(); channels * 6]);
    let controls = crate::hpx::room::tests::controls()
        .q30()
        .iter()
        .flat_map(|v| v.to_le_bytes())
        .collect();
    let mut aeq = b"BHPXEQ01".to_vec();
    append(&mut aeq, [48000, 0, 0, 1, 1, 0]);
    append(&mut aeq, [1_f32.to_bits(); 8]);
    let mut mbhl = b"BHPXMB02".to_vec();
    append(
        &mut mbhl,
        [48000, 0, 1, 0, 1_f32.to_bits(), 1_f32.to_bits()],
    );
    for _ in 0..4 {
        append(&mut mbhl, [0_f32, 0., 1., 0., 0.].map(f32::to_bits));
    }
    for _ in 0..4 {
        mbhl.extend(b"BHPXLM02");
        append(&mut mbhl, [48000, 37, 37]);
        let mut raw = [1_f32.to_bits(); 17];
        raw[0] = 1;
        raw[5] = 1;
        raw[15] = 0;
        append(&mut mbhl, raw);
    }
    let mut lc = b"BHPXLC01".to_vec();
    append(
        &mut lc,
        [
            48000,
            channels as u32,
            1,
            0,
            0,
            0,
            (-24_i32) as u32,
            32767,
            30,
            0,
            0,
            0,
            (-75_i32) as u32,
            80,
            500,
            3,
            26214,
            0,
            (-2_i32) as u32,
            1,
            0,
        ],
    );
    for _ in 0..2 {
        append(&mut lc, [0_f32, 0., 1., 0., 0.].map(f32::to_bits));
    }
    append(
        &mut lc,
        (0..channels).map(|i| if i == 3 { 0 } else { 1_f32.to_bits() }),
    );
    vec![
        (Kind::Room, room),
        (Kind::RoomControls, controls),
        (Kind::Aeq, aeq),
        (Kind::Mbhl, mbhl),
        (Kind::Loudness, lc),
    ]
}
fn encode(parts: &[(Kind, Vec<u8>)], channels: usize) -> Vec<u8> {
    let refs: Vec<_> = parts.iter().map(|(k, v)| (*k, v.as_slice())).collect();
    Package::encode(
        &metadata(),
        if channels == 6 {
            OutputLayout::Surround51
        } else {
            OutputLayout::Surround514
        },
        &refs,
    )
    .unwrap()
}
#[test]
fn complete_model_is_prepared_and_copies_have_independent_histories() {
    for channels in [6, 10] {
        let parts = fixture(channels);
        let raw = encode(&parts, channels);
        let package = Package::from_bytes(&raw).unwrap();
        assert_eq!(package.metadata(), &metadata());
        assert_eq!(package.input_layout().channels(), channels);
        let mut a = package.processor();
        let mut b = package.processor();
        let x: Vec<_> = (0..1024 * channels)
            .map(|i| (i % 91) as f32 / 200.)
            .collect();
        let mut out = [0.; 2048];
        let mut expected = out;
        a.process_into(&x, &mut out).unwrap();
        assert!(out.iter().any(|v| *v != 0.));
        b.process_into(&x, &mut expected).unwrap();
        assert_eq!(out.map(f32::to_bits), expected.map(f32::to_bits));
        let before = a.state();
        assert_eq!(a.select(SpatialMode::Wide), Err(Error::Profile));
        assert_eq!(before, a.state());
        a.process_into(&x, &mut out).unwrap();
        let mut fresh = package.processor();
        fresh.process_into(&x, &mut out).unwrap();
        assert_eq!(out.map(f32::to_bits), expected.map(f32::to_bits));
    }
}
#[test]
fn strict_extents_metadata_ids_sections_and_versions_reject_corruption() {
    let raw = encode(&fixture(6), 6);
    for len in 0..raw.len() {
        assert!(Package::from_bytes(&raw[..len]).is_err());
    }
    for offset in [0, 8, 12, 16, 20, 24, 28, 32, 36, 40] {
        let mut bad = raw.clone();
        bad[offset..offset + 4].copy_from_slice(&u32::MAX.to_le_bytes());
        assert!(Package::from_bytes(&bad).is_err(), "offset {offset}");
    }
    let mut extra = raw.clone();
    extra.push(0);
    assert!(Package::from_bytes(&extra).is_err());
    let start =
        HEADER + metadata().id.len() + metadata().title.len() + metadata().attribution.len();
    for kind in [0_u32, 2, 11] {
        let mut bad = raw.clone();
        bad[start..start + 4].copy_from_slice(&kind.to_le_bytes());
        assert!(Package::from_bytes(&bad).is_err());
    }
    let mut bad = raw.clone();
    bad[start + 4..start + 8].copy_from_slice(&u32::MAX.to_le_bytes());
    assert!(Package::from_bytes(&bad).is_err());
}
#[test]
fn cross_component_rate_routes_and_device_pair_are_checked() {
    for part in [0, 2, 3, 4] {
        let mut parts = fixture(6);
        parts[part].1[8..12].copy_from_slice(&44100_u32.to_le_bytes());
        let refs: Vec<_> = parts.iter().map(|(k, v)| (*k, v.as_slice())).collect();
        assert!(Package::encode(&metadata(), OutputLayout::Surround51, &refs).is_err());
    }
    let parts = fixture(6);
    let refs: Vec<_> = parts.iter().map(|(k, v)| (*k, v.as_slice())).collect();
    assert!(Package::encode(&metadata(), OutputLayout::Surround514, &refs).is_err());
    assert!(Package::encode(&metadata(), OutputLayout::Stereo, &refs).is_err());
    let mut duplicate = refs.clone();
    duplicate.push(refs[4]);
    assert!(Package::encode(&metadata(), OutputLayout::Surround51, &duplicate).is_err());
    let mut pair = refs.clone();
    pair.push((Kind::DeviceControls, &[0; 24]));
    assert!(Package::encode(&metadata(), OutputLayout::Surround51, &pair).is_err());
    let mut missing = refs.clone();
    missing.remove(3);
    assert!(Package::encode(&metadata(), OutputLayout::Surround51, &missing).is_err());
    for value in ["", "../bad", "with space", "bad\n"] {
        let mut m = metadata();
        m.id = value.into();
        assert!(Package::encode(&m, OutputLayout::Surround51, &refs).is_err());
    }
}
#[test]
fn reader_is_bounded_and_rejects_truncation_and_trailing_bytes() {
    let raw = encode(&fixture(6), 6);
    assert_eq!(
        Package::read(raw.as_slice()).unwrap().metadata(),
        &metadata()
    );
    assert!(Package::read(&raw[..raw.len() - 1]).is_err());
    let mut extra = raw.clone();
    extra.push(0);
    assert!(Package::read(extra.as_slice()).is_err());
    struct Stream {
        bytes: usize,
        header: [u8; HEADER],
    }
    impl Read for Stream {
        fn read(&mut self, out: &mut [u8]) -> std::io::Result<usize> {
            assert!(self.bytes < HEADER);
            let len = out.len().min(HEADER - self.bytes);
            out[..len].copy_from_slice(&self.header[self.bytes..self.bytes + len]);
            self.bytes += len;
            Ok(len)
        }
    }
    let mut header: [u8; HEADER] = raw[..HEADER].try_into().unwrap();
    header[8..12].copy_from_slice(&u32::MAX.to_le_bytes());
    assert!(Package::read(Stream { bytes: 0, header }).is_err());
}
