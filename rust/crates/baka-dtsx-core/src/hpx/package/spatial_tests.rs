use super::*;
fn set(raw: &mut [u8], offset: usize, value: u32) {
    raw[offset..offset + 4].copy_from_slice(&value.to_le_bytes());
}
pub(super) fn components(rate: u32, stereo: bool) -> Vec<(Kind, Vec<u8>)> {
    let low = rate.min(48000);
    let mut parts = fixture(6);
    set(&mut parts[0].1, 8, low);
    set(&mut parts[0].1, 52, low);
    set(&mut parts[2].1, 8, low);
    set(&mut parts[3].1, 8, rate);
    for i in 0..4 {
        set(&mut parts[3].1, 112 + i * 88 + 8, rate);
    }
    set(&mut parts[4].1, 8, low);
    if stereo {
        set(&mut parts[4].1, 12, 2);
        parts[4].1.truncate(140);
    }
    let controls = std::array::from_fn(|i| word(&parts[1].1, i * 4));
    let entries: Vec<_> = (0..if stereo { 4 } else { 1 })
        .map(|i| PresetData {
            room_index: usize::from(i == 2),
            room_controls: controls,
            aeq: &parts[2].1,
            mbhl: &parts[3].1,
        })
        .collect();
    let bank = encode_bank(&[&parts[0].1, &parts[0].1], &entries, 2).unwrap();
    let lc = parts.pop().unwrap().1;
    let mut sections = vec![(Kind::Loudness, lc)];
    if stereo {
        let mut upmix = b"BHPXUP01".to_vec();
        append(&mut upmix, [low, 0]);
        append(&mut upmix, [0.25_f32, 0.5, 0.5, 0.1].map(f32::to_bits));
        for _ in 0..3 {
            append(&mut upmix, [0.1_f32, 0.2, 0.1].map(f32::to_bits));
        }
        sections.push((Kind::Upmix, upmix));
    }
    sections.push((Kind::SpatialBank, bank));
    if rate == 96000 {
        let mut sampler = if stereo {
            b"BHPXMR01".to_vec()
        } else {
            b"BHPXRS01".to_vec()
        };
        append(&mut sampler, [96000, if stereo { 3 } else { 48000 }]);
        append(
            &mut sampler,
            [0.1_f32, 0.2, 0.3, 0.4, 0.5, 0.6].map(f32::to_bits),
        );
        sections.push((Kind::Sampling96, sampler));
    }
    sections
}
fn load(rate: u32, stereo: bool, parts: &[(Kind, Vec<u8>)]) -> Result<Package, Error> {
    let refs: Vec<_> = parts.iter().map(|(k, v)| (*k, v.as_slice())).collect();
    let raw = Package::encode_spatial(
        &metadata(),
        rate,
        if stereo {
            OutputLayout::Stereo
        } else {
            OutputLayout::Surround51
        },
        &refs,
    )?;
    Package::from_bytes(&raw)
}
#[test]
fn all_rates_prepare_full_stereo_banks_and_native_default_without_initial_fade() {
    for rate in [44100, 48000, 96000] {
        for stereo in [false, true] {
            let parts = components(rate, stereo);
            let p = load(rate, stereo, &parts).unwrap();
            assert_eq!(p.sample_rate(), rate);
            let modes = if stereo {
                vec![
                    SpatialMode::Default,
                    SpatialMode::Front,
                    SpatialMode::Wide,
                    SpatialMode::Upmix,
                ]
            } else {
                vec![SpatialMode::Default]
            };
            for mode in modes {
                let mut a = p.processor_for(mode).unwrap();
                let mut b = p.processor_for(mode).unwrap();
                assert_eq!(a.state().applied, mode);
                assert_eq!(a.state().gain, 1.);
                let input = vec![0.1; 1024 * p.input_layout().channels()];
                let mut out = [0.; 2048];
                let mut expected = out;
                a.process_into(&input, &mut out).unwrap();
                b.process_into(&input, &mut expected).unwrap();
                assert_eq!(out.map(f32::to_bits), expected.map(f32::to_bits));
                a.set_loudness_target_db(-18).unwrap();
                a.process_into(&input, &mut out).unwrap();
                assert!(out.iter().all(|v| v.is_finite()));
            }
            if !stereo {
                assert!(p.processor_for(SpatialMode::Wide).is_err());
            }
        }
    }
}
#[test]
fn bank_extents_references_capacity_and_context_fail_before_processing() {
    let parts = components(48000, true);
    let bank = &parts[2].1;
    for size in 0..bank.len() {
        let mut bad = parts.clone();
        bad[2].1.truncate(size);
        assert!(load(48000, true, &bad).is_err());
    }
    for (offset, value) in [(8, 17), (12, 2), (16, 1), (20, u32::MAX)] {
        let mut bad = parts.clone();
        set(&mut bad[2].1, offset, value);
        assert!(load(48000, true, &bad).is_err());
    }
    let room0 = word(bank, 20) as usize;
    let room1offset = 24 + room0;
    let room1 = word(bank, room1offset) as usize;
    let first_preset = room1offset + 4 + room1;
    let mut bad = parts.clone();
    set(&mut bad[2].1, first_preset, 99);
    assert!(load(48000, true, &bad).is_err());
    let mut bad = parts.clone();
    bad[2].1.push(0);
    assert!(load(48000, true, &bad).is_err());
    let mut bad = parts.clone();
    bad.remove(1);
    assert!(load(48000, true, &bad).is_err());
    assert!(load(48000, false, &parts).is_err());
    assert!(load(44100, true, &parts).is_err());
    let mut high = components(96000, true);
    high.pop();
    assert!(load(96000, true, &high).is_err());
    let mut low = components(48000, true);
    low.push((Kind::Sampling96, vec![0; 40]));
    assert!(load(48000, true, &low).is_err());
    let mut extra = components(48000, true);
    extra.insert(0, (Kind::Room, fixture(6)[0].1.clone()));
    assert!(load(48000, true, &extra).is_err());
}
#[test]
fn v2_reader_version_limits_and_v1_backward_compatibility() {
    let parts = components(96000, true);
    let refs: Vec<_> = parts.iter().map(|(k, v)| (*k, v.as_slice())).collect();
    let raw = Package::encode_spatial(&metadata(), 96000, OutputLayout::Stereo, &refs).unwrap();
    assert!(Package::read(raw.as_slice()).is_ok());
    let mut bad = raw.clone();
    bad[7] = b'1';
    assert!(Package::from_bytes(&bad).is_err());
    let mut header = raw[..HEADER].to_vec();
    set(&mut header, 8, (MAX_SPATIAL_PACKAGE_BYTES + 1) as u32);
    assert!(Package::read(header.as_slice()).is_err());
    let original = encode(&fixture(6), 6);
    let p = Package::from_bytes(&original).unwrap();
    assert_eq!(p.sample_rate(), 48000);
    assert!(p.processor_for(SpatialMode::Front).is_err());
}
