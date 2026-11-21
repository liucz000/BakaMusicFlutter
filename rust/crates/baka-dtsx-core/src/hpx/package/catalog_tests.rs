use super::*;
use crate::hpx::package::catalog::{Catalog, Error as CatalogError, MAX_ENTRIES, Version};

pub(super) fn package(id: &str, channels: usize) -> Package {
    let parts = fixture(channels);
    let refs: Vec<_> = parts
        .iter()
        .map(|(kind, raw)| (*kind, raw.as_slice()))
        .collect();
    let mut meta = metadata();
    meta.id = id.into();
    let layout = if channels == 6 {
        OutputLayout::Surround51
    } else {
        OutputLayout::Surround514
    };
    Package::from_bytes(&Package::encode(&meta, layout, &refs).unwrap()).unwrap()
}

#[test]
fn latest_is_numeric_order_independent_and_never_downgrades() {
    let mut catalog = Catalog::default();
    for (revision, channels) in [(10, 10), (2, 6), (1, 10)] {
        catalog.insert(revision, package("room", channels)).unwrap();
    }
    catalog.insert(u32::MAX, package("other", 6)).unwrap();
    let latest = catalog
        .select("room", Version::Latest, 48000, OutputLayout::Surround514)
        .unwrap();
    assert_eq!(latest.revision(), 10);
    assert_eq!(
        catalog
            .select("room", Version::Latest, 48000, OutputLayout::Surround51)
            .unwrap_err(),
        CatalogError::Incompatible
    );
    assert_eq!(
        catalog
            .select("room", Version::Pinned(2), 48000, OutputLayout::Surround51)
            .unwrap()
            .revision(),
        2
    );
    assert_eq!(
        catalog
            .select("room", Version::Pinned(3), 48000, OutputLayout::Surround51)
            .unwrap_err(),
        CatalogError::NotFound
    );
    assert_eq!(
        catalog
            .select("Room", Version::Latest, 48000, OutputLayout::Surround51)
            .unwrap_err(),
        CatalogError::NotFound
    );
    assert_eq!(
        catalog
            .select("other", Version::Latest, 48000, OutputLayout::Surround51)
            .unwrap()
            .revision(),
        u32::MAX
    );
}

#[test]
fn registration_rejects_replacement_and_capacity_atomically() {
    let mut catalog = Catalog::default();
    assert_eq!(
        catalog.insert(0, package("room", 6)),
        Err(CatalogError::InvalidRevision)
    );
    assert!(catalog.entries().is_empty());
    catalog.insert(1, package("room", 6)).unwrap();
    assert_eq!(
        catalog.insert(1, package("room", 6)),
        Err(CatalogError::Duplicate)
    );
    // Same revision may explicitly supply another layout.
    catalog.insert(1, package("room", 10)).unwrap();
    for revision in 2..MAX_ENTRIES as u32 {
        catalog.insert(revision, package("room", 6)).unwrap();
    }
    let before: Vec<_> = catalog
        .entries()
        .iter()
        .map(|entry| entry.revision())
        .collect();
    assert_eq!(
        catalog.insert(100, package("room", 6)),
        Err(CatalogError::Full)
    );
    assert_eq!(
        before,
        catalog
            .entries()
            .iter()
            .map(|entry| entry.revision())
            .collect::<Vec<_>>()
    );
    assert_eq!(
        catalog
            .select("room", Version::Pinned(0), 48000, OutputLayout::Surround51)
            .unwrap_err(),
        CatalogError::InvalidRevision
    );
}

#[test]
fn selections_reuse_validated_packages_with_independent_history() {
    let mut catalog = Catalog::default();
    catalog.insert(1, package("room", 6)).unwrap();
    let entry = catalog
        .select("room", Version::Latest, 48000, OutputLayout::Surround51)
        .unwrap();
    let package = entry.package();
    let mut a = package.processor_for(SpatialMode::Default).unwrap();
    let mut b = package.processor_for(SpatialMode::Default).unwrap();
    let mut input = vec![0.; 1024 * 6];
    input[0] = 0.8;
    let mut expected = vec![0.; 2048];
    let mut actual = expected.clone();
    a.process_into(&input, &mut expected).unwrap();
    assert!(package.processor_for(SpatialMode::Front).is_err());
    assert_eq!(
        catalog
            .select("room", Version::Latest, 96000, OutputLayout::Surround51)
            .unwrap_err(),
        CatalogError::Incompatible
    );
    b.process_into(&input, &mut actual).unwrap();
    assert_eq!(actual, expected);
    let mut fresh = package.processor();
    fresh.process_into(&input, &mut actual).unwrap();
    assert_eq!(actual, expected);
}

#[test]
fn catalog_distinguishes_sample_rates_within_one_revision() {
    let mut catalog = Catalog::default();
    for rate in [96000, 44100, 48000] {
        let parts = spatial::components(rate, true);
        let refs: Vec<_> = parts
            .iter()
            .map(|(kind, raw)| (*kind, raw.as_slice()))
            .collect();
        let package = Package::from_bytes(
            &Package::encode_spatial(&metadata(), rate, OutputLayout::Stereo, &refs).unwrap(),
        )
        .unwrap();
        catalog.insert(7, package).unwrap();
    }
    for rate in [44100, 48000, 96000] {
        let entry = catalog
            .select("synthetic-6", Version::Latest, rate, OutputLayout::Stereo)
            .unwrap();
        assert_eq!(entry.package().sample_rate(), rate);
        for mode in [
            SpatialMode::Default,
            SpatialMode::Front,
            SpatialMode::Wide,
            SpatialMode::Upmix,
        ] {
            assert!(entry.package().processor_for(mode).is_ok());
        }
    }
}
