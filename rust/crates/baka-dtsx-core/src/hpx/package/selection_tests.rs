use super::*;
use crate::hpx::package::{
    catalog::{Catalog, Version},
    selection::{MAX_SELECTION_BYTES, Selection},
};
use std::io::{self, Read};
#[path = "binding_tests.rs"]
mod binding;

fn fixture_selection() -> (Catalog, Selection) {
    let mut catalog = Catalog::default();
    catalog
        .insert(1, super::catalog::package("room", 6))
        .unwrap();
    let entry = catalog
        .select("room", Version::Latest, 48000, OutputLayout::Surround51)
        .unwrap();
    let choice = Selection::from_entry(entry, SpatialMode::Default).unwrap();
    assert!(Selection::from_entry(entry, SpatialMode::Front).is_err());
    (catalog, choice)
}

#[test]
fn saved_latest_is_pinned_and_restores_independent_history() {
    let (mut catalog, choice) = fixture_selection();
    let restored = Selection::read(choice.encode().as_slice()).unwrap();
    assert_eq!(restored, choice);
    assert_eq!(restored.id(), "room");
    assert_eq!(restored.revision(), 1);
    assert_eq!(restored.sample_rate(), 48000);
    assert_eq!(restored.input_layout(), OutputLayout::Surround51);
    assert_eq!(restored.mode(), SpatialMode::Default);
    // Latest now lacks the old topology, but the saved choice is still revision 1.
    catalog
        .insert(2, super::catalog::package("room", 10))
        .unwrap();
    let mut expected = choice.prepare(&catalog).unwrap();
    let mut actual = restored.prepare(&catalog).unwrap();
    let mut input = vec![0.; 6144];
    input[0] = 0.8;
    let mut a = vec![0.; 2048];
    let mut b = a.clone();
    expected.process_into(&input, &mut a).unwrap();
    actual.process_into(&input, &mut b).unwrap();
    assert_eq!(a, b);
    let mut missing = Catalog::default();
    missing
        .insert(2, super::catalog::package("room", 6))
        .unwrap();
    assert!(restored.prepare(&missing).is_err());
    input.fill(0.);
    expected.process_into(&input, &mut a).unwrap();
    actual.process_into(&input, &mut b).unwrap();
    assert_eq!(a, b);
    assert_eq!(catalog.entries().len(), 2);
}

#[test]
fn malformed_choices_never_reach_catalog_lookup() {
    let (_, choice) = fixture_selection();
    let raw = choice.encode();
    for end in 0..raw.len() {
        assert!(Selection::from_bytes(&raw[..end]).is_err(), "{end}");
    }
    for (offset, value) in [
        (8, 0),
        (12, 32000),
        (16, 4),
        (20, 1),
        (20, 4),
        (24, u32::MAX),
        (28, 1),
    ] {
        let mut bad = raw.clone();
        bad[offset..offset + 4].copy_from_slice(&u32::to_le_bytes(value));
        assert!(Selection::from_bytes(&bad).is_err(), "{offset} {value}");
    }
    for value in [0, b'/', b' ', 0xff] {
        let mut bad = raw.clone();
        bad[64] = value;
        assert!(Selection::from_bytes(&bad).is_err());
    }
    let mut bad = raw.clone();
    bad[7] = b'3';
    assert!(Selection::from_bytes(&bad).is_err());
    let mut bad = raw;
    bad.push(0);
    assert!(Selection::from_bytes(&bad).is_err());
    assert!(Selection::from_bytes(&[0; MAX_SELECTION_BYTES + 1]).is_err());
}

#[test]
fn choice_reads_are_bounded_and_propagate_io_errors() {
    struct Endless(usize);
    impl Read for Endless {
        fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
            out.fill(0);
            self.0 += out.len();
            Ok(out.len())
        }
    }
    let mut endless = Endless(0);
    assert_eq!(
        Selection::read(&mut endless).unwrap_err().kind(),
        io::ErrorKind::InvalidData
    );
    assert_eq!(endless.0, MAX_SELECTION_BYTES + 1);
    struct Broken;
    impl Read for Broken {
        fn read(&mut self, _: &mut [u8]) -> io::Result<usize> {
            Err(io::ErrorKind::PermissionDenied.into())
        }
    }
    assert_eq!(
        Selection::read(Broken).unwrap_err().kind(),
        io::ErrorKind::PermissionDenied
    );
}

#[test]
fn stereo_choices_preserve_all_rates_and_modes() {
    for rate in [44100, 48000, 96000] {
        let parts = spatial::components(rate, true);
        let refs: Vec<_> = parts
            .iter()
            .map(|(kind, raw)| (*kind, raw.as_slice()))
            .collect();
        let mut catalog = Catalog::default();
        let package = Package::from_bytes(
            &Package::encode_spatial(&metadata(), rate, OutputLayout::Stereo, &refs).unwrap(),
        )
        .unwrap();
        catalog.insert(u32::MAX, package).unwrap();
        let entry = catalog
            .select("synthetic-6", Version::Latest, rate, OutputLayout::Stereo)
            .unwrap();
        for mode in [
            SpatialMode::Default,
            SpatialMode::Front,
            SpatialMode::Wide,
            SpatialMode::Upmix,
        ] {
            let choice = Selection::from_entry(entry, mode).unwrap();
            let restored = Selection::from_bytes(&choice.encode()).unwrap();
            assert_eq!(choice, restored);
            assert_eq!(restored.prepare(&catalog).unwrap().sample_rate(), rate);
            assert_eq!(restored.mode(), mode);
        }
    }
}
