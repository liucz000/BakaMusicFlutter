use super::super::tests::{processor, signal};
use super::*;

#[test]
fn mbhl_updates_use_high_rate_profiles_and_keep_pending_audio() {
    use crate::hpx::mbhl::runtime_tests::profile;
    for multi in [false, true] {
        let mut p = chain(OutputLayout::Stereo, multi);
        let selected = profile(96000, true, 0.5, 3, 2);
        let mut r = Headphone96Renderer::new(p.clone());
        let x = signal(512, 2);
        let mut expected = [0.; 1024];
        let mut actual = expected;
        p.process_into(&x, &mut expected).unwrap();
        r.process_into(&x, &mut actual).unwrap();
        assert_eq!(
            r.set_mbhl_profile(profile(48000, true, 0.5, 3, 2)),
            Err(Error::Profile)
        );
        p.set_mbhl_profile(selected.clone()).unwrap();
        r.set_mbhl_profile(selected.clone()).unwrap();
        r.process_into(&x[..34], &mut actual).unwrap();
        assert_eq!(actual[..34], expected[..34]);
        assert_eq!(r.set_mbhl_profile(selected.clone()), Err(Error::Buffer));
        r.process_into(&x[34..], &mut actual).unwrap();
        assert_eq!(actual[..990], expected[34..]);
        p.process_into(&x, &mut expected).unwrap();
        r.process_into(&x, &mut actual).unwrap();
        assert_eq!(actual.map(f32::to_bits), expected.map(f32::to_bits));
        r.finish();
        assert_eq!(r.set_mbhl_profile(selected.clone()), Err(Error::Finished));
        r.reset();
        let mut fresh = chain(OutputLayout::Stereo, multi);
        fresh.set_mbhl_profile(selected).unwrap();
        assert_eq!(
            run(&mut r, &x, 17),
            run(&mut Headphone96Renderer::new(fresh), &x, 512)
        );
    }
}

#[test]
fn aeq_updates_use_low_rate_profile_and_keep_96k_pending_audio() {
    for multi in [false, true] {
        let mut p = chain(OutputLayout::Stereo, multi);
        let selected =
            AeqProfile::new([vec![], vec![]], [true; 2], [[0.25, 1., 1., 1.]; 2], false).unwrap();
        let mut r = Headphone96Renderer::new(p.clone());
        let x = signal(512, 2);
        let mut expected = [0.; 1024];
        let mut actual = expected;
        p.process_into(&x, &mut expected).unwrap();
        r.process_into(&x, &mut actual).unwrap();
        let wrong =
            AeqProfile::with_sample_rate([vec![], vec![]], [true; 2], [[1.; 4]; 2], false, 44100)
                .unwrap();
        assert_eq!(r.set_aeq_profile(wrong), Err(Error::Profile));
        p.set_aeq_profile(selected.clone()).unwrap();
        r.set_aeq_profile(selected.clone()).unwrap();
        r.process_into(&x[..34], &mut actual).unwrap();
        assert_eq!(actual[..34], expected[..34]);
        let mut saved = r.clone();
        assert_eq!(r.set_aeq_profile(selected.clone()), Err(Error::Buffer));
        r.process_into(&x[34..], &mut actual).unwrap();
        assert_eq!(actual[..990], expected[34..]);
        let mut other = [0.; 1024];
        saved.process_into(&x[34..], &mut other).unwrap();
        assert_eq!(actual[..990], other[..990]);
        p.process_into(&x, &mut expected).unwrap();
        r.process_into(&x, &mut actual).unwrap();
        assert_eq!(actual.map(f32::to_bits), expected.map(f32::to_bits));
        r.finish();
        assert_eq!(r.set_aeq_profile(selected.clone()), Err(Error::Finished));
        r.reset();
        let mut fresh = chain(OutputLayout::Stereo, multi);
        fresh.set_aeq_profile(selected).unwrap();
        assert_eq!(
            run(&mut r, &x, 17),
            run(&mut Headphone96Renderer::new(fresh), &x, 512)
        );
    }
}

#[test]
fn room_updates_compensate_high_band_preserve_state_and_respect_manual_controls() {
    use crate::hpx::loudness::{LoudnessProcessor, tests::profile};
    let inner = chain(OutputLayout::Stereo, true)
        .inner
        .with_loudness(LoudnessProcessor::new(profile(OutputLayout::Stereo, false)))
        .unwrap();
    let filter = MultiRateProfile::new([0.1, 0.3, 0.6], &[0.2, 0.4]).unwrap();
    let mut auto = Headphone96Processor::new(
        inner.clone(),
        Sampling96::CompensatedMultiRate {
            profile: filter.clone(),
            hpx_gain_q30: 1 << 28,
        },
    )
    .unwrap();
    let mut explicit = Headphone96Processor::new(
        inner,
        Sampling96::MultiRate {
            profile: filter,
            controls: HighBandControls::from_low_band(1 << 28, 256, Some(-24)).unwrap(),
        },
    )
    .unwrap();
    let x = signal(512, 2);
    let mut a = [0.; 1024];
    let mut b = a;
    for i in 0..12 {
        let mut raw = auto.inner.room.controls().q30();
        raw[0] = u32::from(i % 3 == 1);
        raw[1] = if i % 2 == 0 { 0 } else { 1 << 29 };
        let c = RoomControls::from_q30(raw).unwrap();
        auto.set_room_controls(c).unwrap();
        explicit.set_room_controls(c).unwrap();
        explicit
            .set_multirate_controls(
                HighBandControls::from_low_band(c.overall_gain_q30(), 256, Some(-24)).unwrap(),
            )
            .unwrap();
        auto.process_into(&x, &mut a).unwrap();
        explicit.process_into(&x, &mut b).unwrap();
        assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
    }
    let selected = auto.inner.room.controls();
    auto.update_loudness(LoudnessUpdate::TargetDb(-12)).unwrap();
    let expected =
        HighBandControls::from_low_band(selected.overall_gain_q30(), 256, Some(-12)).unwrap();
    let Samplers::MultiRate(_, _, current) = &auto.samplers else {
        panic!()
    };
    assert_eq!(current.gain_q31(), expected.gain_q31());
    let manual = HighBandControls::new(1 << 27, 17).unwrap();
    auto.set_multirate_controls(manual).unwrap();
    auto.set_room_controls(selected).unwrap();
    let Samplers::MultiRate(_, _, current) = &auto.samplers else {
        panic!()
    };
    assert_eq!(current.gain_q31(), manual.gain_q31());
    assert_eq!(current.delay_frames(), 17);
    let mut r = Headphone96Renderer::new(auto);
    r.process_into(&x[..34], &mut a).unwrap();
    let mut clone = r.clone();
    assert_eq!(r.set_room_controls(selected), Err(Error::Buffer));
    r.process_into(&x[34..], &mut a).unwrap();
    clone.process_into(&x[34..], &mut b).unwrap();
    assert_eq!(a[..990], b[..990]);
    r.set_room_controls(selected).unwrap();
    r.finish();
    assert_eq!(r.set_room_controls(selected), Err(Error::Finished));
    r.reset();
    assert_eq!(r.processor.inner.room.controls(), selected);
}

#[test]
fn runtime_lc_compensation_boundaries_and_explicit_override() {
    use crate::hpx::loudness::{LoudnessProcessor, tests::profile};
    let inner = chain(OutputLayout::Stereo, true)
        .inner
        .with_loudness(LoudnessProcessor::new(profile(OutputLayout::Stereo, false)))
        .unwrap();
    let mut p = Headphone96Processor::new(
        inner,
        Sampling96::CompensatedMultiRate {
            profile: MultiRateProfile::new([0.1, 0.3, 0.6], &[0.2, 0.4]).unwrap(),
            hpx_gain_q30: 1 << 28,
        },
    )
    .unwrap();
    for (update, delay, target) in [
        (LoudnessUpdate::HighLatency(true), 2304, Some(-24)),
        (LoudnessUpdate::TargetDb(-16), 2304, Some(-16)),
        (LoudnessUpdate::Enabled(false), 2304, None),
        (LoudnessUpdate::ProcessDiscard(true), 0, None),
        (LoudnessUpdate::Enabled(true), 0, None),
        (LoudnessUpdate::ProcessDiscard(false), 2304, Some(-16)),
        (LoudnessUpdate::HighLatency(false), 256, Some(-16)),
    ] {
        p.update_loudness(update).unwrap();
        let Samplers::MultiRate(_, _, actual) = &p.samplers else {
            panic!("sampler")
        };
        let expected = HighBandControls::from_low_band(1 << 28, delay, target).unwrap();
        assert_eq!(actual.gain_q31(), expected.gain_q31());
        assert_eq!(actual.delay_frames(), delay);
    }
    p.set_loudness_target_db(-24).unwrap();
    assert_eq!(p.inner.loudness.as_ref().unwrap().controls().target_db, -30);
    assert_eq!(p.set_loudness_target_db(1), Err(Error::Profile));
    assert_eq!(p.inner.loudness.as_ref().unwrap().controls().target_db, -30);
    let manual = HighBandControls::new(1 << 29, 512).unwrap();
    p.set_multirate_controls(manual).unwrap();
    p.update_loudness(LoudnessUpdate::TargetDb(-12)).unwrap();
    let Samplers::MultiRate(_, _, actual) = &p.samplers else {
        panic!("sampler")
    };
    assert_eq!(actual.delay_frames(), 512);
    assert_eq!(actual.gain_q31(), 1 << 29);
    let mut renderer = Headphone96Renderer::new(p);
    let mut out = [0.; 1024];
    renderer.process_into(&[0.; 34], &mut out).unwrap();
    assert_eq!(
        renderer.update_loudness(LoudnessUpdate::HighLatency(true)),
        Err(Error::Buffer)
    );
    renderer.process_into(&[0.; 990], &mut out).unwrap();
    renderer
        .update_loudness(LoudnessUpdate::HighLatency(true))
        .unwrap();
    renderer.finish();
    assert_eq!(
        renderer.update_loudness(LoudnessUpdate::Enabled(false)),
        Err(Error::Finished)
    );
}

#[test]
fn public_target_mapping_includes_headroom_and_low_target_clamp() {
    for (public, actual) in [
        (0, -6),
        (-16, -22),
        (-24, -30),
        (-33, -39),
        (-34, -40),
        (-40, -40),
    ] {
        assert_eq!(low_band_target_db(public), Ok(actual));
    }
    for value in [i32::MIN, -41, 1, i32::MAX] {
        assert_eq!(low_band_target_db(value), Err(Error::Profile));
    }
}

#[test]
fn compensation_uses_actual_attached_lc_target_and_delay() {
    use crate::hpx::loudness::{LoudnessProcessor, tests::profile};
    let filter = MultiRateProfile::new([0.1, 0.3, 0.6], &[0.2, 0.4]).unwrap();
    for high in [false, true] {
        let mut inner = chain(OutputLayout::Stereo, true).inner;
        inner = inner
            .with_loudness(LoudnessProcessor::new(profile(OutputLayout::Stereo, high)))
            .unwrap();
        let expected =
            HighBandControls::from_low_band(1 << 28, if high { 2304 } else { 256 }, Some(-24))
                .unwrap();
        let mut explicit = Headphone96Processor::new(
            inner.clone(),
            Sampling96::MultiRate {
                profile: filter.clone(),
                controls: expected,
            },
        )
        .unwrap();
        let mut computed = Headphone96Processor::new(
            inner,
            Sampling96::CompensatedMultiRate {
                profile: filter.clone(),
                hpx_gain_q30: 1 << 28,
            },
        )
        .unwrap();
        assert_eq!(explicit.latency_frames(), computed.latency_frames());
        let input = signal(512, 2);
        for _ in 0..24 {
            let mut a = [0.; 1024];
            let mut b = a;
            explicit.process_into(&input, &mut a).unwrap();
            computed.process_into(&input, &mut b).unwrap();
            assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
        }
    }
    let inner = chain(OutputLayout::Stereo, true).inner;
    let p = Headphone96Processor::new(
        inner.clone(),
        Sampling96::CompensatedMultiRate {
            profile: filter.clone(),
            hpx_gain_q30: 1 << 28,
        },
    )
    .unwrap();
    let Samplers::MultiRate(_, _, c) = p.samplers else {
        panic!("wrong sampler")
    };
    assert_eq!(c.delay_frames(), 0);
    assert_eq!(c.gain_q31(), 1 << 29);
    assert!(
        Headphone96Processor::new(
            inner,
            Sampling96::CompensatedMultiRate {
                profile: filter,
                hpx_gain_q30: u32::MAX
            }
        )
        .is_err()
    );
}
use crate::hpx::{
    limiter::LimiterProfile,
    mbhl::{MbhlControls, MbhlProcessor, MbhlProfile},
};

fn chain(layout: OutputLayout, multirate: bool) -> Headphone96Processor {
    let mut low = processor(layout, 1);
    let mut raw = [1_f32.to_bits(); 17];
    raw[0] = 1;
    raw[5] = 2;
    raw[15] = 1;
    let limiter = LimiterProfile::with_sample_rate(raw, 37, 37, SAMPLE_RATE).unwrap();
    low.limiter = Dynamics::Mbhl(Box::new(MbhlProcessor::new(
        MbhlProfile::new(
            MbhlControls {
                master_bypass: false,
                enabled: true,
                three_band: false,
                output_gain: 0.75,
                bypass_gain: 1.,
            },
            [[0., 0., 1., 0., 0.]; 4],
            std::array::from_fn(|_| limiter.clone()),
        )
        .unwrap(),
    )));
    let sampling = if multirate {
        Sampling96::MultiRate {
            profile: MultiRateProfile::new([0.1, 0.3, 0.6], &[0.2, 0.4]).unwrap(),
            controls: HighBandControls::new(1 << 29, 31).unwrap(),
        }
    } else {
        Sampling96::Independent(ResampleProfile::new([[0.1, 0.3, 0.6], [0.2, 0.4, 0.7]]).unwrap())
    };
    Headphone96Processor::new(low, sampling).unwrap()
}

fn run(r: &mut Headphone96Renderer, input: &[f32], chunk: usize) -> Vec<f32> {
    let mut result = Vec::new();
    let mut out = [0.; MAX_INPUT_FRAMES * 2];
    for src in input.chunks(chunk * r.input_layout().channels()) {
        let n = r.process_into(src, &mut out).unwrap();
        result.extend_from_slice(&out[..n * 2]);
    }
    r.finish();
    loop {
        let n = r.drain_into(&mut out[..chunk * 2]).unwrap();
        if n == 0 {
            break;
        }
        result.extend_from_slice(&out[..n * 2]);
    }
    result
}

#[test]
fn arbitrary_chunks_match_fixed_pipeline_with_exact_adapter_delay() {
    for (layout, multi) in [
        (OutputLayout::Stereo, true),
        (OutputLayout::Stereo, false),
        (OutputLayout::Surround51, false),
        (OutputLayout::Surround71, false),
        (OutputLayout::Surround514, false),
    ] {
        let p = chain(layout, multi);
        let input = signal(1793, layout.channels());
        let total = 1793 + BLOCK_FRAMES + p.latency_frames();
        let mut padded = input.clone();
        padded.resize(
            (total - BLOCK_FRAMES).div_ceil(BLOCK_FRAMES) * BLOCK_FRAMES * layout.channels(),
            0.,
        );
        let mut fixed = p.clone();
        let mut reference = vec![0.; BLOCK_FRAMES * 2];
        for src in padded.chunks_exact(BLOCK_FRAMES * layout.channels()) {
            let mut out = [0.; BLOCK_FRAMES * 2];
            fixed.process_into(src, &mut out).unwrap();
            reference.extend(out);
        }
        reference.truncate(total * 2);
        assert!(reference.iter().any(|v| v.abs() > 0.001));
        for chunk in [1, 17, 255, 511, 512, 1024] {
            assert_eq!(
                run(&mut Headphone96Renderer::new(p.clone()), &input, chunk),
                reference
            );
        }
    }
}

#[test]
fn validation_clone_reset_and_eof_preserve_all_histories() {
    for multi in [false, true] {
        let p = chain(OutputLayout::Stereo, multi);
        let input = signal(1701, 2);
        let mut r = Headphone96Renderer::new(p.clone());
        let mut out = [19.; MAX_INPUT_FRAMES * 2];
        r.finish();
        assert_eq!(r.drain_into(&mut []).unwrap(), 0);
        r.reset();
        r.process_into(&input[..2 * 73], &mut out).unwrap();
        let mut saved = r.clone();
        out.fill(19.);
        assert_eq!(r.process_into(&[0.; 3], &mut out), Err(Error::Buffer));
        assert_eq!(
            r.process_into(&[f32::NAN; 2], &mut out),
            Err(Error::Samples)
        );
        assert_eq!(
            r.process_into(&input[..2], &mut out[..1]),
            Err(Error::Buffer)
        );
        assert_eq!(r.set_balance(1), Err(Error::Buffer));
        assert_eq!(r.drain_into(&mut out), Err(Error::Finished));
        assert_eq!(out, [19.; MAX_INPUT_FRAMES * 2]);
        assert_eq!(
            run(&mut r, &input[146..], 17),
            run(&mut saved, &input[146..], 1024)
        );
        assert_eq!(r.set_balance(1), Err(Error::Finished));
        assert_eq!(r.process_into(&input[..2], &mut out), Err(Error::Finished));
        r.reset();
        assert_eq!(
            run(&mut r, &input, 1),
            run(&mut Headphone96Renderer::new(p.clone()), &input, 512)
        );
        let mut fixed = p.clone();
        out.fill(19.);
        let mut bad = input[..1024].to_vec();
        bad[1023] = f32::INFINITY;
        assert_eq!(fixed.process_into(&bad, &mut out), Err(Error::Samples));
        assert_eq!(out, [19.; MAX_INPUT_FRAMES * 2]);
        fixed.process_into(&input[..1024], &mut out).unwrap();
        let mut expected = [0.; 1024];
        p.clone()
            .process_into(&input[..1024], &mut expected)
            .unwrap();
        assert_eq!(out[..1024], expected);
    }
}

#[test]
fn incompatible_rate_and_layout_are_rejected() {
    let sampling = Sampling96::MultiRate {
        profile: MultiRateProfile::new([0.; 3], &[0.; 2]).unwrap(),
        controls: HighBandControls::new(0, 0).unwrap(),
    };
    assert!(matches!(
        Headphone96Processor::new(processor(OutputLayout::Stereo, 1), sampling.clone()),
        Err(Error::Profile)
    ));
    let p = chain(OutputLayout::Surround51, false);
    assert!(matches!(
        Headphone96Processor::new(p.inner, sampling),
        Err(Error::Profile)
    ));
}

#[test]
fn multirate_control_switch_clone_and_reset_retain_configuration() {
    let p = chain(OutputLayout::Stereo, true);
    let input = signal(1301, 2);
    let controls = HighBandControls::new(1 << 28, 2304).unwrap();
    let profile = MultiRateProfile::new([0.2, 0.5, 0.7], &[0.1, 0.4, 0.6]).unwrap();
    let mut r = Headphone96Renderer::new(p.clone());
    let mut out = [0.; 1024];
    r.process_into(&input[..1024], &mut out).unwrap();
    r.set_multirate_controls(controls).unwrap();
    r.set_multirate_profile(profile.clone()).unwrap();
    r.process_into(&input[..34], &mut out).unwrap();
    let mut clone = r.clone();
    assert_eq!(r.set_multirate_controls(controls), Err(Error::Buffer));
    assert_eq!(r.set_multirate_profile(profile.clone()), Err(Error::Buffer));
    assert_eq!(run(&mut r, &input, 1), run(&mut clone, &input, 1024));
    assert_eq!(r.set_multirate_controls(controls), Err(Error::Finished));
    r.reset();
    let mut fresh = p;
    fresh.set_multirate_controls(controls).unwrap();
    fresh.set_multirate_profile(profile.clone()).unwrap();
    assert_eq!(
        run(&mut r, &input, 17),
        run(&mut Headphone96Renderer::new(fresh), &input, 511)
    );
    let mut independent = chain(OutputLayout::Stereo, false);
    assert_eq!(
        independent.set_multirate_controls(controls),
        Err(Error::Profile)
    );
    assert_eq!(
        independent.set_multirate_profile(profile),
        Err(Error::Profile)
    );
}
