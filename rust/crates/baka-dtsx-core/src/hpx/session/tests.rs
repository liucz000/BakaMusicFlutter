use super::*;
use crate::hpx::{
    aeq::{AeqProcessor, AeqProfile},
    device::{DeviceControls, DeviceProcessor, DeviceProfile},
    headphone::spatial::{SpatialMode, SpatialPreset, SpatialProfiles},
    loudness::{LoudnessProcessor, LoudnessUpdate},
    mbhl::MbhlProcessor,
    room::{
        RoomProcessor,
        tests::{controls, profile},
    },
    upmix::UpmixProcessor,
};

fn fixed(layout: OutputLayout) -> HeadphoneProcessor {
    let device = DeviceProcessor::new(
        DeviceProfile::new(
            [
                vec![[-0.2, 0.04, 0.7, 0.1, -0.1]],
                vec![[0.1, 0., 0.8, 0.2, 0.]],
            ],
            [3, 7],
        )
        .unwrap(),
        DeviceControls::from_q30([0, 1, 0, 1 << 30, 1 << 30, 1 << 30]).unwrap(),
    );
    let p = HeadphoneProcessor::with_mbhl(
        RoomProcessor::new(
            profile(layout, layout == OutputLayout::Stereo),
            layout,
            controls(),
        )
        .unwrap(),
        Some(device),
        AeqProcessor::new(
            AeqProfile::new([vec![], vec![]], [true; 2], [[1.; 4]; 2], false).unwrap(),
        ),
        MbhlProcessor::new(crate::hpx::mbhl::runtime_tests::profile(
            48000, false, 1., 37, 1,
        )),
    );
    let p = if layout == OutputLayout::Stereo {
        p.with_stereo_upmix(UpmixProcessor::new(crate::hpx::upmix::tests::profile(true)))
            .unwrap()
    } else {
        p
    };
    p.with_loudness(LoudnessProcessor::new(
        crate::hpx::loudness::tests::extended(layout, false),
    ))
    .unwrap()
}
fn spatial(layout: OutputLayout) -> SpatialProcessor {
    let preset = |i| SpatialPreset {
        room_index: usize::from(i == 3),
        room_controls: controls(),
        aeq: AeqProfile::new([vec![], vec![]], [true; 2], [[1.; 4]; 2], false).unwrap(),
        mbhl: crate::hpx::mbhl::runtime_tests::profile(48000, i == 3, 1., 37, 1),
    };
    let bank = if layout == OutputLayout::Stereo {
        SpatialProfiles::new(
            vec![
                profile(layout, true),
                profile(OutputLayout::Surround51, false),
            ],
            std::array::from_fn(preset),
        )
        .unwrap()
    } else {
        SpatialProfiles::default_only(vec![profile(layout, false)], preset(0)).unwrap()
    };
    SpatialProcessor::new(fixed(layout), bank, SpatialMode::Default).unwrap()
}
fn event(frame: u64, control: Control) -> ControlEvent {
    ControlEvent {
        sample_frame: frame,
        control,
    }
}
#[test]
fn standalone_control_validation_matches_session_and_preserves_dsp() {
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround514,
    ] {
        let mut processor = spatial(layout);
        let input = vec![0.125; 1024 * layout.channels()];
        let mut actual = [0.; 2048];
        processor.process_into(&input, &mut actual).unwrap();
        let mut unchanged = processor.clone();
        let valid = events(layout == OutputLayout::Stereo);
        for batch in [
            valid,
            vec![event(1, Control::LoudnessTargetDb(-20))],
            vec![
                event(1024, Control::LoudnessTargetDb(-20)),
                event(0, Control::LoudnessTargetDb(-12)),
            ],
            vec![
                event(0, Control::LoudnessTargetDb(-20)),
                event(1024, Control::LoudnessTargetDb(1)),
            ],
            vec![event(0, Control::SpatialMode(SpatialMode::Wide))],
            vec![event(0, Control::LoudnessTargetDb(-20)); MAX_CONTROL_EVENTS + 1],
        ] {
            let result = validate_spatial_control_events(&processor, &batch);
            let mut session = HeadphoneSession::with_spatial(4, processor.clone()).unwrap();
            assert_eq!(result, session.append_control_events(&batch));
            let mut expected = [0.; 2048];
            processor.process_into(&input, &mut actual).unwrap();
            unchanged.process_into(&input, &mut expected).unwrap();
            assert_eq!(actual.map(f32::to_bits), expected.map(f32::to_bits));
            assert_eq!(processor.state(), unchanged.state());
        }
    }
}
fn events(stereo: bool) -> Vec<ControlEvent> {
    let mut e = vec![
        event(0, Control::LoudnessTargetDb(-18)),
        event(1024, Control::Loudness(LoudnessUpdate::HighLatency(true))),
        event(
            2048,
            Control::DeviceControls(
                DeviceControls::from_q30([1, 1, 0, 1 << 29, 1 << 30, 1 << 30]).unwrap(),
            ),
        ),
        event(3072, Control::Loudness(LoudnessUpdate::NoiseEnabled(false))),
        event(
            4096,
            Control::Loudness(LoudnessUpdate::ProcessDiscard(true)),
        ),
        event(
            5120,
            Control::Loudness(LoudnessUpdate::ProcessDiscard(false)),
        ),
        event(
            6144,
            Control::DeviceProfile(DeviceProfile::new([vec![], vec![]], [7, 3]).unwrap().into()),
        ),
        event(
            6144,
            Control::DeviceControls(
                DeviceControls::from_q30([0, 1, 0, 1 << 30, 1 << 30, 1 << 29]).unwrap(),
            ),
        ),
    ];
    if stereo {
        e.extend([
            event(1024, Control::SpatialMode(SpatialMode::Upmix)),
            event(2048, Control::SpatialMode(SpatialMode::Wide)),
            event(3072, Control::SpatialMode(SpatialMode::Front)),
            event(7168, Control::SpatialMode(SpatialMode::Upmix)),
        ]);
    }
    e.sort_by_key(|e| e.sample_frame);
    e
}
fn drain(session: &mut HeadphoneSession, out: &mut Vec<f32>, chunk: usize) {
    let mut pcm = vec![0.; chunk * 2];
    while let ReadResult::Samples(c) = session.read_into(&mut pcm).unwrap() {
        out.extend_from_slice(&pcm[..c.frames * 2]);
    }
}

#[test]
fn compressed_events_match_native_chain_and_checkpoint_replay_across_fades() {
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround514,
    ] {
        let packet = crate::pcm::tests::synthetic_layout(true, layout == OutputLayout::Surround514);
        let mut reference = Processor::Spatial(Box::new(spatial(layout)));
        reference.reset();
        let mut session = HeadphoneSession::with_spatial(4096, spatial(layout)).unwrap();
        // An origin captured before later appends must still replay those events.
        let origin = session.checkpoint().unwrap();
        let e = events(layout == OutputLayout::Stereo);
        session.append_control_events(&e[..2]).unwrap();
        session.append_control_events(&e[2..]).unwrap();
        let mut native = DecoderSession::with_output_layout(4096, layout).unwrap();
        let mut input = vec![0.; 1024 * layout.channels()];
        let mut expected = [0.; 2048];
        let mut all = Vec::new();
        let mut points = vec![origin];
        for block in 0..12 {
            native.push(&packet).unwrap();
            native.read_into(&mut input).unwrap();
            for e in e.iter().filter(|e| e.sample_frame == block * 1024) {
                reference.apply(&e.control).unwrap();
            }
            reference.process_into(&input, &mut expected).unwrap();
            for bytes in packet.chunks(3) {
                session.push(bytes).unwrap();
            }
            let before = all.len();
            drain(&mut session, &mut all, 17);
            assert_eq!(
                all[before..]
                    .iter()
                    .map(|x| x.to_bits())
                    .collect::<Vec<_>>(),
                expected.map(f32::to_bits)
            );
            assert_eq!(
                session.applied_control_events(),
                e.iter().filter(|e| e.sample_frame <= block * 1024).count()
            );
            if block < 5 {
                points.push(session.checkpoint().unwrap());
            }
        }
        session.finish().unwrap();
        assert_eq!(session.read_into(&mut expected).unwrap(), ReadResult::End);
        for point in &points {
            let target = (point.sample_position() + 1025).min(12 * 1024);
            session.restore(point, target).unwrap();
            let mut replay = Vec::new();
            for _ in point.packet_index()..12 {
                session.push(&packet).unwrap();
                drain(&mut session, &mut replay, 127);
            }
            session.finish().unwrap();
            assert_eq!(
                replay.iter().map(|x| x.to_bits()).collect::<Vec<_>>(),
                all[target as usize * 2..]
                    .iter()
                    .map(|x| x.to_bits())
                    .collect::<Vec<_>>()
            );
        }
    }
}

#[test]
fn control_batches_are_atomic_bounded_and_require_unconsumed_source_boundaries() {
    let layout = OutputLayout::Surround51;
    let packet = crate::pcm::tests::synthetic(true);
    let mut s = HeadphoneSession::with_spatial(4096, spatial(layout)).unwrap();
    let p = s.checkpoint().unwrap();
    for invalid in [
        vec![event(1, Control::LoudnessTargetDb(-18))],
        vec![
            event(1024, Control::LoudnessTargetDb(-18)),
            event(0, Control::LoudnessTargetDb(-24)),
        ],
        vec![
            event(0, Control::LoudnessTargetDb(-18)),
            event(1024, Control::SpatialMode(SpatialMode::Wide)),
        ],
        vec![
            event(0, Control::LoudnessTargetDb(-18)),
            event(1024, Control::LoudnessTargetDb(-41)),
        ],
        vec![event(0, Control::LoudnessTargetDb(-18)); MAX_CONTROL_EVENTS + 1],
    ] {
        assert!(s.append_control_events(&invalid).is_err());
        assert!(s.events.is_empty());
        assert_eq!(s.event_index, 0);
    }
    s.append_control_events(&[event(0, Control::LoudnessTargetDb(-18))])
        .unwrap();
    s.push(&packet[..3]).unwrap();
    assert_eq!(s.append_control_events(&[]), Err(SessionError::Busy.into()));
    s.push(&packet[3..]).unwrap();
    assert_eq!(s.append_control_events(&[]), Err(SessionError::Busy.into()));
    let mut out = [0.; 34];
    s.read_into(&mut out).unwrap();
    let state = s.spatial_state();
    let cursor = s.event_index;
    assert_eq!(
        s.append_control_events(&[event(1024, Control::LoudnessTargetDb(-24))]),
        Err(SessionError::Busy.into())
    );
    assert_eq!(s.spatial_state(), state);
    assert_eq!(s.event_index, cursor);
    drain(&mut s, &mut Vec::new(), 127);
    assert!(
        s.append_control_events(&[event(0, Control::LoudnessTargetDb(-24))])
            .is_err()
    );
    s.finish().unwrap();
    assert_eq!(
        s.append_control_events(&[]),
        Err(SessionError::InputClosed.into())
    );
    s.restore(&p, 0).unwrap();
    assert_eq!(s.events.len(), 1);
    assert_eq!(s.event_index, 0);
    s.reset();
    assert!(s.events.is_empty());
    assert_eq!(
        s.restore(&p, 0),
        Err(SessionError::ForeignCheckpoint.into())
    );
    s.append_control_events(&[event(0, Control::LoudnessTargetDb(-18))])
        .unwrap();
    s.cancel();
    assert!(s.events.is_empty());
    assert_eq!(
        s.append_control_events(&[]),
        Err(SessionError::Cancelled.into())
    );
}

#[test]
fn fixed_chain_controls_and_eof_errors_do_not_synthesize_an_extra_packet() {
    let mut s = HeadphoneSession::new(4096, fixed(OutputLayout::Surround51)).unwrap();
    let packet = crate::pcm::tests::synthetic(true);
    assert!(
        s.append_control_events(&[event(0, Control::SpatialMode(SpatialMode::Default))])
            .is_err()
    );
    s.append_control_events(&[event(
        0,
        Control::Loudness(LoudnessUpdate::HighLatency(true)),
    )])
    .unwrap();
    s.push(&packet).unwrap();
    s.finish().unwrap();
    let mut count = 0;
    let mut out = [0.; 34];
    while let ReadResult::Samples(c) = s.drain_into(&mut out).unwrap() {
        count += c.frames;
    }
    assert_eq!(count, 1024);
    assert_eq!(s.state(), SessionState::Ended);
    s.reset();
    s.append_control_events(&[event(1024, Control::LoudnessTargetDb(-18))])
        .unwrap();
    s.push(&packet).unwrap();
    drain(&mut s, &mut Vec::new(), 1024);
    assert_eq!(
        s.finish(),
        Err(Error::ControlBeyondEnd {
            sample_frame: 1024,
            end: 1024
        })
    );
    assert_eq!(s.state(), SessionState::Failed);
}

#[test]
fn live_appends_survive_old_checkpoints_and_foreign_restore_is_atomic() {
    let mut s = HeadphoneSession::new(4096, fixed(OutputLayout::Surround51)).unwrap();
    let origin = s.checkpoint().unwrap();
    let foreign = HeadphoneSession::new(4096, fixed(OutputLayout::Surround51))
        .unwrap()
        .checkpoint()
        .unwrap();
    let packet = crate::pcm::tests::synthetic(true);
    let mut expected = Vec::new();
    for block in 0..4 {
        s.append_control_events(&[event(
            block * 1024,
            Control::LoudnessTargetDb(-24 + block as i32),
        )])
        .unwrap();
        s.push(&packet).unwrap();
        let mut part = [0.; 34];
        let ReadResult::Samples(c) = s.read_into(&mut part).unwrap() else {
            panic!("queued output")
        };
        expected.extend_from_slice(&part[..c.frames * 2]);
        let applied = s.applied_control_events();
        let position = s.decoded_sample_position();
        assert_eq!(
            s.restore(&foreign, 0),
            Err(SessionError::ForeignCheckpoint.into())
        );
        assert_eq!(s.applied_control_events(), applied);
        assert_eq!(s.decoded_sample_position(), position);
        drain(&mut s, &mut expected, 127);
    }
    s.finish().unwrap();
    s.restore(&origin, 1).unwrap();
    // The old snapshot had no journal yet; all four later live appends persist.
    let mut actual = Vec::new();
    for _ in 0..4 {
        s.push(&packet).unwrap();
        drain(&mut s, &mut actual, 17);
    }
    s.finish().unwrap();
    assert_eq!(
        actual.iter().map(|x| x.to_bits()).collect::<Vec<_>>(),
        expected[2..]
            .iter()
            .map(|x| x.to_bits())
            .collect::<Vec<_>>()
    );
    assert_eq!(s.applied_control_events(), 4);
}
