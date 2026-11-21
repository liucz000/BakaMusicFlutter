use super::*;
use crate::hpx::resample::ResampleProfile;

fn layout(channels: usize) -> OutputLayout {
    match channels {
        6 => OutputLayout::Surround51,
        8 => OutputLayout::Surround71,
        10 => OutputLayout::Surround514,
        _ => panic!("unexpected layout"),
    }
}
fn build(
    rate: u32,
    layout: OutputLayout,
    room: RoomProfile,
    preset: SpatialPreset,
    sampler: Option<ResampleProfile>,
) -> SpatialProcessor {
    let inner = HeadphoneProcessor::with_mbhl(
        RoomProcessor::new(room.clone(), layout, preset.room_controls).unwrap(),
        None,
        AeqProcessor::new(preset.aeq.clone()),
        MbhlProcessor::new(preset.mbhl.clone()),
    );
    let profiles = SpatialProfiles::default_only(vec![room], preset).unwrap();
    if rate == 96000 {
        SpatialProcessor::new96(
            Headphone96Processor::new(inner, Sampling96::Independent(sampler.unwrap())).unwrap(),
            profiles,
            SpatialMode::Default,
        )
        .unwrap()
    } else {
        SpatialProcessor::new(inner, profiles, SpatialMode::Default).unwrap()
    }
}
pub(super) fn fixture(channels: usize, high: bool) -> SpatialProcessor {
    let rate = if high { 96000 } else { 48000 };
    let preset = SpatialPreset {
        room_index: 0,
        room_controls: crate::hpx::room::tests::controls(),
        aeq: AeqProfile::new([vec![], vec![]], [true; 2], [[1.; 4]; 2], false).unwrap(),
        mbhl: crate::hpx::mbhl::runtime_tests::profile(rate, true, 1., 37, 1),
    };
    build(
        rate,
        layout(channels),
        crate::hpx::room::tests::profile(layout(channels), true),
        preset,
        Some(ResampleProfile::new([[0.1, 0.2, 0.3], [0.4, 0.5, 0.6]]).unwrap()),
    )
}
fn select(p: &mut SpatialProcessor, mode: SpatialMode) {
    let state = p.state();
    assert_eq!(
        p.select(mode),
        if mode == SpatialMode::Default {
            Ok(())
        } else {
            Err(Error::Profile)
        }
    );
    assert_eq!(p.state(), state);
}
#[test]
fn native_layouts_reject_stereo_modes_without_changing_history_or_pending_audio() {
    for channels in [6, 8, 10] {
        for high in [false, true] {
            let mut p = fixture(channels, high);
            assert_eq!(p.input_layout(), layout(channels));
            assert!(
                SpatialProcessor::build(p.chain.clone(), (*p.profiles).clone(), SpatialMode::Front)
                    .is_err()
            );
            let bank = SpatialProfiles::new(
                p.profiles.rooms.clone(),
                std::array::from_fn(|_| p.profiles.presets[0].clone()),
            )
            .unwrap();
            assert!(SpatialProcessor::build(p.chain.clone(), bank, SpatialMode::Default).is_err());
            let initial = p.clone();
            let mut reference = p.chain.clone();
            let input = super::super::super::tests::signal(BLOCK_FRAMES, channels);
            let mut actual = [0.; BLOCK_FRAMES * 2];
            let mut expected = actual;
            let state = p.state();
            assert_eq!(
                p.process_into(&input[..BLOCK_FRAMES * 2], &mut actual),
                Err(Error::Buffer)
            );
            assert_eq!(
                p.process_into(&input, &mut actual[..BLOCK_FRAMES * 2 - 1]),
                Err(Error::Buffer)
            );
            let mut invalid = input.clone();
            invalid[BLOCK_FRAMES * channels - 1] = f32::NAN;
            assert_eq!(p.process_into(&invalid, &mut actual), Err(Error::Samples));
            assert_eq!(p.state(), state);
            assert_eq!(actual, expected);
            for _ in 0..4 {
                for mode in SpatialMode::ALL {
                    assert_eq!(p.supports_mode(mode), mode == SpatialMode::Default);
                    select(&mut p, mode);
                }
                p.process_into(&input, &mut actual).unwrap();
                reference.process(&input, &mut expected);
                assert_eq!(actual.map(f32::to_bits), expected.map(f32::to_bits));
            }
            let mut stream = SpatialRenderer::new(p);
            assert_eq!(stream.input_layout(), layout(channels));
            stream
                .process_into(&input[..channels * 17], &mut actual)
                .unwrap();
            let mut saved = stream.clone();
            let queued = actual;
            assert_eq!(stream.select(SpatialMode::Front), Err(Error::Buffer));
            assert_eq!(
                stream.process_into(&input[..channels * 17 - 1], &mut actual),
                Err(Error::Buffer)
            );
            let mut invalid = input[..channels].to_vec();
            invalid[channels - 1] = f32::NAN;
            assert_eq!(
                stream.process_into(&invalid, &mut actual),
                Err(Error::Samples)
            );
            assert_eq!(actual.map(f32::to_bits), queued.map(f32::to_bits));
            stream.finish();
            saved.finish();
            assert_eq!(stream.select(SpatialMode::Default), Err(Error::Finished));
            loop {
                let n = stream.drain_into(&mut actual[..254]).unwrap();
                assert_eq!(saved.drain_into(&mut expected[..254]).unwrap(), n);
                assert_eq!(actual[..n * 2], expected[..n * 2]);
                if n == 0 {
                    break;
                }
            }
            stream.reset();
            let mut fresh = SpatialRenderer::new(initial);
            stream.process_into(&input, &mut actual).unwrap();
            fresh.process_into(&input, &mut expected).unwrap();
            stream.process_into(&input, &mut actual).unwrap();
            fresh.process_into(&input, &mut expected).unwrap();
            assert_eq!(actual.map(f32::to_bits), expected.map(f32::to_bits));
        }
    }
}
#[test]
#[ignore = "requires local licensed multichannel preset captures"]
fn private_sdk_multichannel_presets() {
    replay_multichannel(false);
}
pub(super) fn replay_multichannel(active_controls: bool) {
    let dir = std::path::PathBuf::from(std::env::var("BAKA_HPX_MULTI_SPATIAL").unwrap());
    let read = |name: &str| std::fs::read(dir.join(name)).unwrap();
    let info = words(&read("multi-info"));
    assert_eq!(info.len(), 14);
    let (rate, channels) = (info[0], info[1] as usize);
    let preset = SpatialPreset {
        room_index: 0,
        room_controls: RoomControls::from_q30(info[2..].try_into().unwrap()).unwrap(),
        aeq: AeqProfile::from_bytes(&read("eq.profile")).unwrap(),
        mbhl: MbhlProfile::from_bytes(&read("mbhl.profile")).unwrap(),
    };
    let mut initial = build(
        rate,
        layout(channels),
        RoomProfile::from_bytes(&read("room.profile")).unwrap(),
        preset,
        (rate == 96000).then(|| ResampleProfile::from_bytes(&read("resample.profile")).unwrap()),
    );
    let controls = if active_controls {
        let controls = sdk_controls::Controls::load(&dir, initial.chain.inner_mut());
        initial = SpatialProcessor::build(
            initial.chain,
            (*initial.profiles).clone(),
            SpatialMode::Default,
        )
        .unwrap();
        controls
    } else {
        sdk_controls::Controls::default()
    };
    if std::env::var_os("BAKA_HPX_SPATIAL_PACKAGE_REPLAY").is_some() {
        assert!(active_controls);
        initial =
            crate::hpx::package::capture_tests::load(&dir, rate, layout(channels)).processor();
    }
    let input: Vec<_> = words(&read("input.f32"))
        .into_iter()
        .map(f32::from_bits)
        .collect();
    let expected = words(&read("output.f32.public"));
    let requests = read("events");
    assert!(!requests.is_empty() && requests.len().is_multiple_of(16));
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
    let states = words(&read("multi-states"));
    let frames = input.len() / channels;
    assert!(frames >= BLOCK_FRAMES * 2 && input.len().is_multiple_of(BLOCK_FRAMES * channels));
    assert_eq!(expected.len(), frames * 2);
    assert_eq!(states.len(), frames / BLOCK_FRAMES * 3);
    assert!(
        events
            .iter()
            .all(|(f, _)| *f < frames && f.is_multiple_of(BLOCK_FRAMES))
    );
    assert!(events.windows(2).all(|pair| pair[0].0 < pair[1].0));
    let mut p = initial.clone();
    let mut actual = [0.; BLOCK_FRAMES * 2];
    for (block, src) in input.chunks_exact(BLOCK_FRAMES * channels).enumerate() {
        controls.processor(&mut p, block * BLOCK_FRAMES);
        for &(_, mode) in events.iter().filter(|(f, _)| *f == block * BLOCK_FRAMES) {
            select(&mut p, mode);
        }
        p.process_into(src, &mut actual).unwrap();
        assert_eq!(p.state().selected, SpatialMode::Default);
        assert_eq!(p.state().applied, SpatialMode::Default);
        assert_eq!(
            [
                match p.state().phase {
                    FadePhase::Idle => 0,
                    FadePhase::Out => 1,
                    FadePhase::In => 2,
                },
                p.state().gain.to_bits(),
                p.step.to_bits(),
            ],
            states[block * 3..block * 3 + 3]
        );
        check_pcm(
            &actual,
            &expected[block * BLOCK_FRAMES * 2..(block + 1) * BLOCK_FRAMES * 2],
            "multichannel SDK",
            block * BLOCK_FRAMES,
        );
    }
    for chunk in [1, 127, 1024] {
        let mut r = SpatialRenderer::new(initial.clone());
        let mut rendered = Vec::new();
        let mut position = 0;
        while position < frames {
            controls.renderer(&mut r, position);
            for &(_, mode) in events.iter().filter(|(f, _)| *f == position) {
                assert_eq!(
                    r.select(mode),
                    if mode == SpatialMode::Default {
                        Ok(())
                    } else {
                        Err(Error::Profile)
                    }
                );
            }
            let end = (position + chunk)
                .min(frames)
                .min((position / BLOCK_FRAMES + 1) * BLOCK_FRAMES);
            let checkpoint = (position % 4096 == 0).then(|| r.clone());
            r.process_into(&input[position * channels..end * channels], &mut actual)
                .unwrap();
            if let Some(mut checkpoint) = checkpoint {
                let mut copy = [0.; BLOCK_FRAMES * 2];
                checkpoint
                    .process_into(&input[position * channels..end * channels], &mut copy)
                    .unwrap();
                assert_eq!(actual[..(end - position) * 2], copy[..(end - position) * 2]);
            }
            rendered.extend_from_slice(&actual[..(end - position) * 2]);
            position = end;
        }
        let latency = r.latency_frames();
        r.finish();
        loop {
            let n = r.drain_into(&mut actual[..254]).unwrap();
            if n == 0 {
                break;
            }
            rendered.extend_from_slice(&actual[..n * 2]);
        }
        assert_eq!(rendered.len(), (frames + latency) * 2);
        check_pcm(
            &rendered[BLOCK_FRAMES * 2..(BLOCK_FRAMES + frames) * 2],
            &expected,
            "multichannel stream",
            0,
        );
        let mut tail = p.clone();
        let mut tail_bits = Vec::new();
        while tail_bits.len() < (latency - BLOCK_FRAMES) * 2 {
            tail.process_into(&vec![0.; BLOCK_FRAMES * channels], &mut actual)
                .unwrap();
            tail_bits.extend(actual.map(f32::to_bits));
        }
        check_pcm(
            &rendered[(BLOCK_FRAMES + frames) * 2..],
            &tail_bits[..(latency - BLOCK_FRAMES) * 2],
            "multichannel drain",
            frames,
        );
        r.reset();
        let mut fresh = SpatialRenderer::new(p.clone());
        fresh.reset();
        for src in input[..2 * BLOCK_FRAMES * channels].chunks_exact(BLOCK_FRAMES * channels) {
            let mut reset_ref = [0.; BLOCK_FRAMES * 2];
            r.process_into(src, &mut actual).unwrap();
            fresh.process_into(src, &mut reset_ref).unwrap();
            assert_eq!(actual.map(f32::to_bits), reset_ref.map(f32::to_bits));
        }
    }
}
