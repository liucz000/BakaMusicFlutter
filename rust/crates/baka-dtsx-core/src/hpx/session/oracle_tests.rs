//! Local licensed compressed source -> public automation -> HPX oracle replay.
use super::*;
use crate::hpx::{
    aeq::{AeqProcessor, AeqProfile},
    device::{DeviceControls, DeviceProcessor, DeviceProfile},
    headphone::spatial::{SpatialMode, SpatialPreset, SpatialProfiles},
    loudness::{LoudnessProcessor, LoudnessProfile, LoudnessUpdate},
    mbhl::{MbhlProcessor, MbhlProfile},
    room::{RoomControls, RoomProcessor, RoomProfile},
};

fn words(raw: &[u8]) -> Vec<u32> {
    assert!(raw.len().is_multiple_of(4));
    raw.as_chunks::<4>()
        .0
        .iter()
        .map(|w| u32::from_le_bytes(*w))
        .collect()
}
fn check(actual: &[f32], expected: &[u32]) {
    assert_eq!(actual.len(), expected.len());
    for (i, (a, b)) in actual.iter().zip(expected).enumerate() {
        assert_eq!(a.to_bits(), *b, "PCM value {i}");
    }
}
fn fixture(dir: &std::path::Path) -> (SpatialProcessor, Vec<ControlEvent>) {
    let read = |name: &str| std::fs::read(dir.join(name)).unwrap();
    let info = words(&read("multi-info"));
    assert_eq!(info.len(), 14);
    assert_eq!(info[0], 48000);
    let layout = match info[1] {
        6 => OutputLayout::Surround51,
        10 => OutputLayout::Surround514,
        _ => panic!("layout"),
    };
    let room = RoomProfile::from_bytes(&read("room.profile")).unwrap();
    let controls = RoomControls::from_q30(info[2..].try_into().unwrap()).unwrap();
    let aeq = AeqProfile::from_bytes(&read("eq.profile")).unwrap();
    let mbhl = MbhlProfile::from_bytes(&read("mbhl.profile")).unwrap();
    let models: [DeviceProfile; 3] = std::array::from_fn(|i| {
        DeviceProfile::from_bytes(&read(&format!("device-{i}.profile"))).unwrap()
    });
    let inner = HeadphoneProcessor::with_mbhl(
        RoomProcessor::new(room.clone(), layout, controls).unwrap(),
        Some(DeviceProcessor::new(
            models[0].clone(),
            DeviceControls::from_q30([0, 1, 0, 1 << 30, 1 << 30, 1 << 30]).unwrap(),
        )),
        AeqProcessor::new(aeq.clone()),
        MbhlProcessor::new(mbhl.clone()),
    )
    .with_loudness(LoudnessProcessor::new(
        LoudnessProfile::from_bytes(&read("loudness.profile")).unwrap(),
    ))
    .unwrap();
    let p = SpatialProcessor::new(
        inner,
        SpatialProfiles::default_only(
            vec![room],
            SpatialPreset {
                room_index: 0,
                room_controls: controls,
                aeq,
                mbhl,
            },
        )
        .unwrap(),
        SpatialMode::Default,
    )
    .unwrap();
    let p = if std::env::var_os("BAKA_HPX_PACKAGE_REPLAY").is_some() {
        use crate::hpx::package::{Kind, Metadata, Package};
        let room_controls: Vec<_> = info[2..].iter().flat_map(|v| v.to_le_bytes()).collect();
        let device_controls: Vec<_> = [0_u32, 1, 0, 1 << 30, 1 << 30, 1 << 30]
            .iter()
            .flat_map(|v| v.to_le_bytes())
            .collect();
        let components = [
            (Kind::Room, read("room.profile")),
            (Kind::RoomControls, room_controls),
            (Kind::Aeq, read("eq.profile")),
            (Kind::Mbhl, read("mbhl.profile")),
            (Kind::Loudness, read("loudness.profile")),
            (Kind::Device, read("device-0.profile")),
            (Kind::DeviceControls, device_controls),
        ];
        let refs: Vec<_> = components
            .iter()
            .map(|(kind, raw)| (*kind, raw.as_slice()))
            .collect();
        let raw = Package::encode(
            &Metadata {
                id: "private-sdk-reference".into(),
                title: "Local numerical comparison".into(),
                attribution: "Local research model; distribution not established".into(),
            },
            layout,
            &refs,
        )
        .unwrap();
        Package::from_bytes(&raw).unwrap().processor()
    } else {
        p
    };
    let raw = read("controls.events");
    assert!(!raw.is_empty() && raw.len().is_multiple_of(40));
    let events = raw
        .as_chunks::<40>()
        .0
        .iter()
        .map(|r| {
            let w = words(&r[8..]);
            let control = match w[0] {
                0 => {
                    assert_eq!(w[1], 0);
                    assert!(w[2..].iter().all(|v| *v == 0));
                    Control::SpatialMode(SpatialMode::Default)
                }
                1 => {
                    assert!(w[2..].iter().all(|v| *v == 0));
                    Control::DeviceProfile(models[w[1] as usize].clone().into())
                }
                2 => {
                    assert_eq!(w[7], 0);
                    Control::DeviceControls(
                        DeviceControls::from_q30(w[1..7].try_into().unwrap()).unwrap(),
                    )
                }
                3 => Control::Loudness(
                    LoudnessUpdate::from_words(w[1..].try_into().unwrap()).unwrap(),
                ),
                4 => {
                    assert!(w[2..].iter().all(|v| *v == 0));
                    Control::LoudnessTargetDb(w[1] as i32)
                }
                _ => panic!("event action"),
            };
            ControlEvent {
                sample_frame: u64::from_le_bytes(r[..8].try_into().unwrap()),
                control,
            }
        })
        .collect();
    (p, events)
}

#[test]
#[ignore = "requires local licensed compressed control captures"]
fn private_sdk_compressed_controls_seek_pcm() {
    let dir = std::path::PathBuf::from(std::env::var("BAKA_HPX_COMPRESSED_CONTROLS").unwrap());
    let (processor, events) = fixture(&dir);
    let raw = std::fs::read(dir.join("input.packets")).unwrap();
    assert_eq!(&raw[..8], b"BKDTS001");
    let expected = words(&std::fs::read(dir.join("output.f32.public")).unwrap());
    let count = expected.len() / 2048;
    assert!(count >= 96 && count <= words(&raw[8..12])[0] as usize);
    let mut packets = Vec::new();
    let mut pos = 24;
    for _ in 0..count {
        let size = words(&raw[pos..pos + 4])[0] as usize;
        pos += 24;
        packets.push(&raw[pos..pos + size]);
        pos += size;
    }
    let limit = packets.iter().map(|p| p.len()).max().unwrap();
    let mut out = [0.; 2048];
    let mut seek_paths = 0;
    let mut fragment_runs = 0;
    for (input_chunk, output_frames) in [(1, 17), (17, 127), (usize::MAX, 1024)] {
        let mut s = HeadphoneSession::with_spatial(limit, processor.clone()).unwrap();
        let origin = s.checkpoint().unwrap();
        let mut checkpoints = vec![origin];
        assert!(
            s.append_control_events(&[ControlEvent {
                sample_frame: 0,
                control: Control::SpatialMode(SpatialMode::Wide)
            }])
            .is_err()
        );
        let mid = events.len() / 2;
        s.append_control_events(&events[..mid]).unwrap();
        s.append_control_events(&events[mid..]).unwrap();
        let mut position = 0;
        for (i, packet) in packets.iter().enumerate() {
            for bytes in packet.chunks(input_chunk) {
                assert_eq!(s.push(bytes).unwrap().consumed, bytes.len());
            }
            if i + 1 == count {
                s.finish().unwrap();
            }
            while let ReadResult::Samples(c) = s.read_into(&mut out[..output_frames * 2]).unwrap() {
                assert_eq!(c.first_sample, position as u64 / 2);
                check(
                    &out[..c.frames * 2],
                    &expected[position..position + c.frames * 2],
                );
                position += c.frames * 2;
            }
            let near_control = events.iter().any(|e| {
                let packet = e.sample_frame as usize / 1024;
                i + 1 == packet || i == packet
            });
            if ([
                0,
                1,
                2,
                3,
                4,
                15,
                31,
                63,
                87,
                88,
                89,
                95,
                127,
                count / 2,
                count - 4,
            ]
            .contains(&i)
                || near_control)
                && i + 1 < count
            {
                checkpoints.push(s.checkpoint().unwrap());
            }
        }
        assert_eq!(position, expected.len());
        assert_eq!(s.applied_control_events(), events.len());
        assert_eq!(s.drain_into(&mut out).unwrap(), ReadResult::End);
        fragment_runs += 1;
        if input_chunk != 1 {
            continue;
        }
        let frames = (expected.len() / 2) as u64;
        for target in [
            0,
            1,
            1023,
            1024,
            2049,
            4095,
            frames / 2 + 1,
            events.last().unwrap().sample_frame + 1,
            frames - 2049,
            frames - 1,
            frames,
        ] {
            for warm in [false, true] {
                let point = if warm {
                    checkpoints
                        .iter()
                        .rev()
                        .find(|p| p.sample_position() <= target)
                        .unwrap()
                } else {
                    &checkpoints[0]
                };
                s.restore(point, target).unwrap();
                let mut position = target as usize * 2;
                for packet in &packets[point.packet_index() as usize..] {
                    s.push(packet).unwrap();
                    while let ReadResult::Samples(c) = s.read_into(&mut out[..254]).unwrap() {
                        assert_eq!(c.first_sample, position as u64 / 2);
                        check(
                            &out[..c.frames * 2],
                            &expected[position..position + c.frames * 2],
                        );
                        position += c.frames * 2;
                    }
                }
                s.finish().unwrap();
                assert_eq!(position, expected.len());
                assert_eq!(s.read_into(&mut out).unwrap(), ReadResult::End);
                assert_eq!(s.applied_control_events(), events.len());
                seek_paths += 1;
            }
        }
        s.reset();
        assert_eq!(s.applied_control_events(), 0);
        assert_eq!(
            s.restore(&checkpoints[0], 0),
            Err(SessionError::ForeignCheckpoint.into())
        );
    }
    println!(
        "HPX_COMPRESSED packets={count} frames={} controls={} seek_paths={seek_paths} fragment_runs={fragment_runs}",
        expected.len() / 2,
        events.len()
    );
}
