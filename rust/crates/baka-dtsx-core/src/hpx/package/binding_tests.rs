use super::*;

fn raw_package(title: &str, coefficient: f32) -> Vec<u8> {
    let mut parts = fixture(6);
    let room = &mut parts[0].1;
    let last = room.len() - 4;
    room[last..].copy_from_slice(&coefficient.to_le_bytes());
    let refs: Vec<_> = parts
        .iter()
        .map(|(kind, raw)| (*kind, raw.as_slice()))
        .collect();
    let mut meta = metadata();
    meta.id = "room".into();
    meta.title = title.into();
    Package::encode(&meta, OutputLayout::Surround51, &refs).unwrap()
}

#[test]
fn exact_validated_bytes_bind_metadata_and_coefficients() {
    let original = raw_package("Original", 0.1);
    let a = Package::from_bytes(&original).unwrap();
    let b = Package::read(original.as_slice()).unwrap();
    assert_eq!(a.sha256(), b.sha256());
    assert_eq!(a.sha256(), a.clone().sha256());
    let mut catalog = Catalog::default();
    catalog.insert(1, a).unwrap();
    let entry = catalog
        .select("room", Version::Pinned(1), 48000, OutputLayout::Surround51)
        .unwrap();
    let choice = Selection::from_entry(entry, SpatialMode::Default).unwrap();
    assert_eq!(choice.package_sha256(), Some(b.sha256()));
    let mut expected = choice.prepare(&catalog).unwrap();
    let mut actual = choice.prepare(&catalog).unwrap();
    let mut input = vec![0.; 6144];
    input[0] = 0.8;
    let mut out = vec![0.; 2048];
    let mut reference = out.clone();
    actual.process_into(&input, &mut out).unwrap();
    expected.process_into(&input, &mut reference).unwrap();
    assert_eq!(out, reference);
    for raw in [
        raw_package("Changed metadata", 0.1),
        raw_package("Original", 0.2),
    ] {
        let replacement = Package::from_bytes(&raw).unwrap();
        assert_ne!(replacement.sha256(), b.sha256());
        let mut changed = Catalog::default();
        changed.insert(1, replacement).unwrap();
        assert!(choice.prepare(&changed).is_err());
        assert_eq!(changed.entries().len(), 1);
    }
    input.fill(0.);
    actual.process_into(&input, &mut out).unwrap();
    expected.process_into(&input, &mut reference).unwrap();
    assert_eq!(out, reference);
}

#[test]
fn legacy_choices_require_explicit_binding_and_preserve_old_bytes() {
    let (catalog, choice) = fixture_selection();
    let mut legacy = choice.encode();
    assert_eq!(&legacy[..8], b"BHPXSL02");
    legacy.drain(32..64);
    legacy[7] = b'1';
    let parsed = Selection::read(legacy.as_slice()).unwrap();
    assert_eq!(parsed.package_sha256(), None);
    assert_eq!(parsed.encode(), legacy);
    assert!(parsed.prepare(&catalog).is_err());
    assert!(parsed.bind_legacy(&Catalog::default()).is_err());
    let upgraded = parsed.bind_legacy(&catalog).unwrap();
    assert_eq!(upgraded, choice);
    assert!(upgraded.prepare(&catalog).is_ok());
    assert!(upgraded.bind_legacy(&catalog).is_err());
    assert_eq!(parsed.encode(), legacy);
    let mut too_long = legacy;
    too_long.extend([b'a'; 97]);
    assert!(Selection::from_bytes(&too_long).is_err());
}

#[test]
fn digest_corruption_is_not_a_silent_rebind_or_legacy_fallback() {
    let (catalog, choice) = fixture_selection();
    let raw = choice.encode();
    for i in 32..64 {
        let mut changed = raw.clone();
        changed[i] ^= 1;
        let parsed = Selection::from_bytes(&changed).unwrap();
        assert!(parsed.prepare(&catalog).is_err());
        assert!(parsed.bind_legacy(&catalog).is_err());
    }
    let mut downgrade = raw;
    downgrade[7] = b'1';
    assert!(Selection::from_bytes(&downgrade).is_err());
}
