use super::*;
#[path = "controls_tests.rs"]
mod controls;
#[path = "multichannel_tests.rs"]
mod multichannel;
#[path = "sdk_controls_tests.rs"]
mod sdk_controls;
use crate::hpx::{
    aeq::AeqProcessor,
    headphone::rate96::Sampling96,
    mbhl::MbhlProcessor,
    resample::multirate::MultiRateProfile,
    room::RoomProcessor,
    upmix::{UpmixProcessor, UpmixProfile},
};

fn fixture(rate96: bool) -> SpatialProcessor {
    use crate::hpx::{
        mbhl::runtime_tests::profile as dynamics,
        room::tests::{controls, profile},
    };
    let aeq = AeqProfile::new([vec![], vec![]], [true; 2], [[1.; 4]; 2], false).unwrap();
    let mbhl = dynamics(if rate96 { 96000 } else { 48000 }, false, 1., 37, 1);
    let models = vec![
        profile(OutputLayout::Surround51, false),
        profile(OutputLayout::Stereo, true),
    ];
    let inner = HeadphoneProcessor::with_mbhl(
        RoomProcessor::new(models[1].clone(), OutputLayout::Stereo, controls()).unwrap(),
        None,
        AeqProcessor::new(aeq.clone()),
        MbhlProcessor::new(mbhl.clone()),
    )
    .with_stereo_upmix(UpmixProcessor::new(crate::hpx::upmix::tests::profile(true)))
    .unwrap();
    let presets = std::array::from_fn(|i| SpatialPreset {
        room_index: if i == 3 { 0 } else { 1 },
        room_controls: controls(),
        aeq: aeq.clone(),
        mbhl: dynamics(if rate96 { 96000 } else { 48000 }, i == 3, 1., 37, 1),
    });
    let bank = SpatialProfiles::new(models, presets).unwrap();
    if rate96 {
        let p = Headphone96Processor::new(
            inner,
            Sampling96::CompensatedMultiRate {
                profile: MultiRateProfile::new([0.1, 0.2, 0.3], &[0.4, 0.5, 0.6]).unwrap(),
                hpx_gain_q30: controls().overall_gain_q30(),
            },
        )
        .unwrap();
        SpatialProcessor::new96(p, bank, SpatialMode::Front).unwrap()
    } else {
        SpatialProcessor::new(inner, bank, SpatialMode::Front).unwrap()
    }
}

#[test]
fn interrupted_fades_repeated_selections_clone_and_reset() {
    for rate96 in [false, true] {
        let mut p = fixture(rate96);
        let input = super::super::tests::signal(BLOCK_FRAMES, 2);
        let mut output = [0.; BLOCK_FRAMES * 2];
        p.select(SpatialMode::Upmix).unwrap();
        p.process_into(&input, &mut output).unwrap();
        assert_eq!(p.state.applied, SpatialMode::Front);
        assert_eq!(p.state.phase, FadePhase::Out);
        let saved = p.state;
        p.select(SpatialMode::Upmix).unwrap();
        assert_eq!(p.state, saved);
        p.select(SpatialMode::Wide).unwrap();
        assert_eq!(p.state.gain, saved.gain);
        for _ in 0..if rate96 { 2 } else { 1 } {
            p.process_into(&input, &mut output).unwrap();
        }
        assert_eq!(p.state.applied, SpatialMode::Wide);
        assert_eq!(p.state.phase, FadePhase::In);
        assert_eq!(p.state.gain, 0.);
        assert_eq!(output[2047].to_bits(), 0);
        // Retarget at zero gain: consume the next public block, then apply.
        p.select(SpatialMode::Upmix).unwrap();
        p.process_into(&input, &mut output).unwrap();
        assert!(output.iter().all(|v| v.to_bits() == 0));
        assert_eq!(p.state.applied, SpatialMode::Upmix);
        assert_eq!(
            p.chain.inner().room.input_layout(),
            OutputLayout::Surround51
        );
        let mut copy = p.clone();
        let mut reference = output;
        for _ in 0..4 {
            p.process_into(&input, &mut output).unwrap();
            copy.process_into(&input, &mut reference).unwrap();
            assert_eq!(output.map(f32::to_bits), reference.map(f32::to_bits));
        }
        assert_eq!(p.state.phase, FadePhase::Idle);
        p.select(SpatialMode::Front).unwrap();
        p.reset();
        assert_eq!(p.state.selected, SpatialMode::Upmix);
        assert_eq!(p.state.phase, FadePhase::Idle);
        let mut fresh =
            SpatialProcessor::build(p.chain.clone(), (*p.profiles).clone(), SpatialMode::Upmix)
                .unwrap();
        p.process_into(&input, &mut output).unwrap();
        fresh.process_into(&input, &mut reference).unwrap();
        assert_eq!(output.map(f32::to_bits), reference.map(f32::to_bits));
    }
}

#[test]
fn invalid_profiles_and_buffers_are_rejected_before_state_or_audio_changes() {
    let mut p = fixture(false);
    let bank = (*p.profiles).clone();
    let mut invalid = bank.clone();
    invalid.presets[3].room_index = 1; // Stereo-only room cannot accept MF output.
    assert!(matches!(
        SpatialProcessor::build(p.chain.clone(), invalid, SpatialMode::Front),
        Err(Error::Profile)
    ));
    assert!(SpatialProfiles::new(vec![], bank.presets.clone().try_into().unwrap()).is_err());
    let mut wrong = bank.clone();
    wrong.presets[2].mbhl = crate::hpx::mbhl::runtime_tests::profile(96000, false, 1., 37, 1);
    assert!(matches!(
        SpatialProcessor::build(p.chain.clone(), wrong, SpatialMode::Front),
        Err(Error::Profile)
    ));
    let mut output = [9.; BLOCK_FRAMES * 2];
    let mut input = [0.25; BLOCK_FRAMES * 2];
    input[2047] = f32::NAN;
    let mut saved = p.clone();
    assert_eq!(p.process_into(&input, &mut output), Err(Error::Samples));
    assert!(output.iter().all(|v| *v == 9.));
    assert_eq!(
        p.process_into(&input[..2046], &mut output),
        Err(Error::Buffer)
    );
    input[2047] = 0.25;
    let mut reference = output;
    p.process_into(&input, &mut output).unwrap();
    saved.process_into(&input, &mut reference).unwrap();
    assert_eq!(output.map(f32::to_bits), reference.map(f32::to_bits));
    // Route+model validation is atomic even with live room/MF histories.
    let inner = p.chain.inner_mut();
    let mut saved = inner.clone();
    assert_eq!(
        inner.set_upmix_room_profile(true, bank.rooms[1].clone()),
        Err(Error::Profile)
    );
    inner
        .process_into(&input[..512], &mut output[..512])
        .unwrap();
    saved
        .process_into(&input[..512], &mut reference[..512])
        .unwrap();
    assert_eq!(output[..512], reference[..512]);
}

#[test]
fn partial_stream_keeps_queued_audio_and_rejects_late_selection() {
    for rate96 in [false, true] {
        let p = fixture(rate96);
        let mut fixed = p.clone();
        let mut r = SpatialRenderer::new(p);
        let input = super::super::tests::signal(BLOCK_FRAMES, 2);
        let mut expected = [0.; BLOCK_FRAMES * 2];
        let mut actual = expected;
        fixed.process_into(&input, &mut expected).unwrap();
        r.process_into(&input, &mut actual).unwrap();
        assert!(actual.iter().all(|v| *v == 0.));
        r.select(SpatialMode::Upmix).unwrap();
        r.process_into(&input[..34], &mut actual).unwrap();
        assert_eq!(&actual[..34], &expected[..34]);
        assert_eq!(r.select(SpatialMode::Wide), Err(Error::Buffer));
        let mut copy = r.clone();
        r.finish();
        copy.finish();
        assert_eq!(r.select(SpatialMode::Wide), Err(Error::Finished));
        let mut count = 0;
        loop {
            let n = r.drain_into(&mut actual[..254]).unwrap();
            let m = copy.drain_into(&mut expected[..254]).unwrap();
            assert_eq!(n, m);
            assert_eq!(actual[..n * 2], expected[..m * 2]);
            if n == 0 {
                break;
            }
            count += n;
        }
        assert_eq!(count, BLOCK_FRAMES + 64);
        r.reset();
        assert_eq!(r.state().phase, FadePhase::Idle);
        assert!(r.select(SpatialMode::Front).is_ok());
        let mut empty = SpatialRenderer::new(fixture(rate96));
        empty.finish();
        assert_eq!(empty.drain_into(&mut []), Ok(0));
    }
}

fn words(bytes: &[u8]) -> Vec<u32> {
    assert!(bytes.len().is_multiple_of(4));
    bytes
        .as_chunks::<4>()
        .0
        .iter()
        .map(|b| u32::from_le_bytes(*b))
        .collect()
}

fn check_pcm(actual: &[f32], expected: &[u32], label: &str, frame: usize) {
    assert_eq!(actual.len(), expected.len());
    if let Some(i) = actual
        .iter()
        .zip(expected)
        .position(|(a, e)| a.to_bits() != *e)
    {
        panic!(
            "{label} at frame {} ear {}: {:08x} != {:08x}",
            frame + i / 2,
            i % 2,
            actual[i].to_bits(),
            expected[i]
        );
    }
}

#[test]
#[ignore = "requires local licensed complete spatial preset captures"]
fn private_sdk_spatial_chain_pcm() {
    replay_spatial_chain(false);
}

fn replay_spatial_chain(active_controls: bool) {
    let base = std::env::var("BAKA_HPX_SPATIAL_TRACE").unwrap();
    let dir = std::path::Path::new(&base).parent().unwrap();
    let read = |name: &str| std::fs::read(dir.join(name)).unwrap();
    let bank = words(&read("spatial-bank"));
    assert_eq!(bank.len(), 54);
    let rate = bank[0];
    let start = SpatialMode::ALL[bank[1] as usize];
    let mut rooms = Vec::new();
    let mut ids = Vec::new();
    let presets = std::array::from_fn(|mode| {
        let raw = &bank[2 + mode * 13..2 + (mode + 1) * 13];
        let index = ids.iter().position(|id| *id == raw[0]).unwrap_or_else(|| {
            ids.push(raw[0]);
            rooms.push(
                RoomProfile::from_bytes(&read(&format!("spatial-room-{mode}.profile"))).unwrap(),
            );
            ids.len() - 1
        });
        SpatialPreset {
            room_index: index,
            room_controls: RoomControls::from_q30(raw[1..].try_into().unwrap()).unwrap(),
            aeq: AeqProfile::from_bytes(&read(&format!("spatial-aeq-{mode}.profile"))).unwrap(),
            mbhl: MbhlProfile::from_bytes(&read(&format!("spatial-mbhl-{mode}.profile"))).unwrap(),
        }
    });
    let selected = &presets[start as usize];
    let room = RoomProcessor::with_capacity(
        rooms[selected.room_index].clone(),
        OutputLayout::Stereo,
        selected.room_controls,
        1024,
    )
    .unwrap();
    let mut inner = HeadphoneProcessor::with_mbhl(
        room,
        None,
        AeqProcessor::new(selected.aeq.clone()),
        MbhlProcessor::new(selected.mbhl.clone()),
    )
    .with_stereo_upmix(UpmixProcessor::new(
        UpmixProfile::from_bytes(&read("spatial-upmix.profile")).unwrap(),
    ))
    .unwrap();
    let controls = if active_controls {
        sdk_controls::Controls::load(dir, &mut inner)
    } else {
        sdk_controls::Controls::default()
    };
    let gain = selected.room_controls.overall_gain_q30();
    let profiles = SpatialProfiles::new(rooms, presets).unwrap();
    let initial = if rate == 96000 {
        let sampling = Sampling96::CompensatedMultiRate {
            profile: MultiRateProfile::from_bytes(&read("spatial-multirate.profile")).unwrap(),
            hpx_gain_q30: gain,
        };
        SpatialProcessor::new96(
            Headphone96Processor::new(inner, sampling).unwrap(),
            profiles,
            start,
        )
        .unwrap()
    } else {
        SpatialProcessor::new(inner, profiles, start).unwrap()
    };
    let initial = if std::env::var_os("BAKA_HPX_SPATIAL_PACKAGE_REPLAY").is_some() {
        assert!(active_controls);
        crate::hpx::package::capture_tests::load(dir, rate, OutputLayout::Stereo)
            .processor_for(start)
            .unwrap()
    } else {
        initial
    };
    let input: Vec<f32> = words(&read("input.f32"))
        .into_iter()
        .map(f32::from_bits)
        .collect();
    let expected = words(&read("output.f32.public"));
    let states = words(&read("spatial-states"));
    assert_eq!(states.len(), input.len() / (BLOCK_FRAMES * 2) * 5);
    let requests = read("events");
    let events: Vec<_> = requests
        .as_chunks::<16>()
        .0
        .iter()
        .map(|r| {
            (
                u64::from_le_bytes(r[..8].try_into().unwrap()) as usize,
                SpatialMode::ALL[u32::from_le_bytes(r[8..12].try_into().unwrap()) as usize],
            )
        })
        .collect();
    assert_eq!(input.len(), expected.len());
    let mut p = initial.clone();
    let mut actual = [0.; BLOCK_FRAMES * 2];
    for (block, src) in input
        .as_chunks::<{ BLOCK_FRAMES * 2 }>()
        .0
        .iter()
        .enumerate()
    {
        controls.processor(&mut p, block * BLOCK_FRAMES);
        for &(_, mode) in events.iter().filter(|(f, _)| *f == block * BLOCK_FRAMES) {
            p.select(mode).unwrap();
        }
        p.process_into(src, &mut actual).unwrap();
        assert_eq!(
            [
                match p.state.phase {
                    FadePhase::Idle => 0,
                    FadePhase::Out => 1,
                    FadePhase::In => 2,
                },
                p.state.gain.to_bits(),
                p.step.to_bits(),
                p.state.applied as u32,
                p.state.selected as u32,
            ],
            states[block * 5..block * 5 + 5],
            "public transition block {block}"
        );
        check_pcm(
            &actual,
            &expected[block * BLOCK_FRAMES * 2..(block + 1) * BLOCK_FRAMES * 2],
            "SDK public PCM",
            block * BLOCK_FRAMES,
        );
    }
    // Independently exercise partial buffering, checkpoint and exact delayed drain.
    for chunk in [1, 127, 1024] {
        let mut r = SpatialRenderer::new(initial.clone());
        let mut rendered = Vec::new();
        let mut position = 0;
        while position < input.len() / 2 {
            controls.renderer(&mut r, position);
            for &(_, mode) in events.iter().filter(|(f, _)| *f == position) {
                r.select(mode).unwrap();
            }
            let end = (position + chunk)
                .min(input.len() / 2)
                .min((position / BLOCK_FRAMES + 1) * BLOCK_FRAMES);
            let checkpoint = (position % 4096 == 0).then(|| r.clone());
            let mut copy = [0.; BLOCK_FRAMES * 2];
            r.process_into(&input[position * 2..end * 2], &mut actual)
                .unwrap();
            if let Some(mut checkpoint) = checkpoint {
                checkpoint
                    .process_into(&input[position * 2..end * 2], &mut copy)
                    .unwrap();
                check_pcm(
                    &actual[..(end - position) * 2],
                    &copy[..(end - position) * 2]
                        .iter()
                        .map(|v| v.to_bits())
                        .collect::<Vec<_>>(),
                    "checkpoint",
                    position,
                );
            }
            rendered.extend_from_slice(&actual[..(end - position) * 2]);
            position = end;
        }
        let latency = BLOCK_FRAMES + p.drain_latency();
        r.finish();
        assert_eq!(r.select(start), Err(Error::Finished));
        loop {
            let n = r.drain_into(&mut actual[..254]).unwrap();
            if n == 0 {
                break;
            }
            rendered.extend_from_slice(&actual[..n * 2]);
        }
        assert_eq!(rendered.len(), input.len() + latency * 2);
        check_pcm(
            &rendered[BLOCK_FRAMES * 2..BLOCK_FRAMES * 2 + expected.len()],
            &expected,
            "streaming",
            0,
        );
        let mut tail = p.clone();
        let mut expected_tail = Vec::new();
        while expected_tail.len() < (latency - BLOCK_FRAMES) * 2 {
            tail.process_into(&[0.; BLOCK_FRAMES * 2], &mut actual)
                .unwrap();
            expected_tail.extend(actual.map(f32::to_bits));
        }
        check_pcm(
            &rendered[BLOCK_FRAMES * 2 + expected.len()..],
            &expected_tail[..(latency - BLOCK_FRAMES) * 2],
            "dynamics drain",
            input.len() / 2,
        );
    }
}
