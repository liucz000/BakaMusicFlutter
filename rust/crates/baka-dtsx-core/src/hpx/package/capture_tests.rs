//! Local frozen SDK assets only; never compiled into production.
use super::*;
pub(in crate::hpx) fn load(dir: &std::path::Path, rate: u32, layout: OutputLayout) -> Package {
    let read = |name: &str| std::fs::read(dir.join(name)).unwrap();
    let stereo = layout == OutputLayout::Stereo;
    let mut rooms = Vec::new();
    let mut identities = Vec::new();
    let mut indices = Vec::new();
    let mut aeq = Vec::new();
    let mut mbhl = Vec::new();
    let mut controls = Vec::new();
    if stereo {
        let raw = read("spatial-bank");
        assert_eq!(raw.len(), 54 * 4);
        assert_eq!(word(&raw, 0), rate);
        for mode in 0..4 {
            let offset = 8 + mode * 52;
            let model = word(&raw, offset);
            let index = identities
                .iter()
                .position(|id| *id == model)
                .unwrap_or_else(|| {
                    identities.push(model);
                    rooms.push(read(&format!("spatial-room-{mode}.profile")));
                    identities.len() - 1
                });
            indices.push(index);
            controls.push(std::array::from_fn(|i| word(&raw, offset + 4 + i * 4)));
            aeq.push(read(&format!("spatial-aeq-{mode}.profile")));
            mbhl.push(read(&format!("spatial-mbhl-{mode}.profile")));
        }
    } else {
        let raw = read("multi-info");
        assert_eq!(raw.len(), 56);
        assert_eq!(word(&raw, 0), rate);
        assert_eq!(word(&raw, 4) as usize, layout.channels());
        rooms.push(read("room.profile"));
        indices.push(0);
        controls.push(std::array::from_fn(|i| word(&raw, 8 + i * 4)));
        aeq.push(read("eq.profile"));
        mbhl.push(read("mbhl.profile"));
    }
    let presets: Vec<_> = (0..indices.len())
        .map(|i| PresetData {
            room_index: indices[i],
            room_controls: controls[i],
            aeq: &aeq[i],
            mbhl: &mbhl[i],
        })
        .collect();
    let refs: Vec<_> = rooms.iter().map(Vec::as_slice).collect();
    let bank = encode_bank(&refs, &presets, 1024).unwrap();
    let events = read("device.events");
    let model = word(&events, 8);
    assert!(model < 3);
    let mut sections = vec![
        (Kind::Loudness, read("loudness.profile")),
        (Kind::Device, read(&format!("device-{model}.profile"))),
        (Kind::DeviceControls, events[12..36].to_vec()),
    ];
    if stereo {
        sections.push((Kind::Upmix, read("spatial-upmix.profile")));
    }
    sections.push((Kind::SpatialBank, bank));
    if rate == 96000 {
        sections.push((
            Kind::Sampling96,
            read(if stereo {
                "spatial-multirate.profile"
            } else {
                "resample.profile"
            }),
        ));
    }
    let refs: Vec<_> = sections
        .iter()
        .map(|(kind, raw)| (*kind, raw.as_slice()))
        .collect();
    let raw = Package::encode_spatial(
        &Metadata {
            id: "private-sdk-bank".into(),
            title: "Local numerical comparison".into(),
            attribution: "Local research data; distribution not established".into(),
        },
        rate,
        layout,
        &refs,
    )
    .unwrap();
    Package::from_bytes(&raw).unwrap()
}
