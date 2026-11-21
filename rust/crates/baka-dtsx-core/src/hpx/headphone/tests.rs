use super::*;

#[test]
fn aeq_updates_preserve_queued_audio_and_reject_partial_or_finished_changes() {
    let mut p = processor(OutputLayout::Stereo, 1);
    let selected =
        AeqProfile::new([vec![], vec![]], [true; 2], [[0.25, 1., 1., 1.]; 2], false).unwrap();
    let mut r = HeadphoneRenderer::new(p.clone());
    let x = signal(256, 2);
    let mut expected = [0.; 512];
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
    assert_eq!(actual[..478], expected[34..]);
    let mut other = [0.; 512];
    saved.process_into(&x[34..], &mut other).unwrap();
    assert_eq!(actual[..478], other[..478]);
    p.process_into(&x, &mut expected).unwrap();
    r.process_into(&x, &mut actual).unwrap();
    assert_eq!(actual.map(f32::to_bits), expected.map(f32::to_bits));
    r.finish();
    assert_eq!(r.set_aeq_profile(selected.clone()), Err(Error::Finished));
    r.reset();
    let mut fresh = processor(OutputLayout::Stereo, 1);
    fresh.set_aeq_profile(selected).unwrap();
    fresh.process_into(&x, &mut expected).unwrap();
    r.process_into(&x, &mut actual).unwrap();
    r.process_into(&x, &mut actual).unwrap();
    assert_eq!(actual.map(f32::to_bits), expected.map(f32::to_bits));
}

#[test]
fn room_bypass_uses_original_stereo_and_freezes_upmix_until_resume() {
    use crate::hpx::upmix::{UpmixProcessor, tests::profile};
    for discard in [false, true] {
        let mut p = processor(OutputLayout::Surround51, 1)
            .with_upmix(UpmixProcessor::new(profile(true)))
            .unwrap();
        let x = signal(256, 2);
        let mut actual = [0.; 512];
        let mut expected = actual;
        for _ in 0..8 {
            p.process_into(&x, &mut actual).unwrap();
        }
        let saved_room = p.room.clone();
        let saved_upmix = p.upmix.clone();
        let active = p.room.controls();
        let mut raw = active.q30();
        raw[0] = u32::from(discard);
        raw[4] = u32::from(discard);
        raw[5] = 1 << 29;
        let bypass = RoomControls::from_q30(raw).unwrap();
        // A standalone stereo chain with the same downstream history gives
        // the reference output, without running or downmixing MF at all.
        let mut stereo = p.clone();
        stereo.upmix = None;
        stereo.room = room(OutputLayout::Stereo);
        stereo.set_room_controls(bypass);
        p.set_room_controls(bypass);
        for _ in 0..11 {
            p.process_into(&x, &mut actual).unwrap();
            stereo.process_into(&x, &mut expected).unwrap();
            assert_eq!(actual.map(f32::to_bits), expected.map(f32::to_bits));
        }
        // Resuming must behave as though no bypassed audio reached either
        // upstream processor; downstream device/EQ/limiter kept advancing.
        let mut frozen = p.clone();
        frozen.room = saved_room;
        frozen.upmix = saved_upmix;
        p.set_room_controls(active);
        for _ in 0..8 {
            p.process_into(&x, &mut actual).unwrap();
            frozen.process_into(&x, &mut expected).unwrap();
            assert_eq!(actual.map(f32::to_bits), expected.map(f32::to_bits));
        }
    }
}

#[test]
fn room_control_updates_leave_pending_audio_and_other_dsp_histories_intact() {
    let mut p = processor(OutputLayout::Stereo, 1);
    let x = signal(256, 2);
    let mut r = HeadphoneRenderer::new(p.clone());
    let mut expected = [0.; 512];
    let mut actual = expected;
    p.process_into(&x, &mut expected).unwrap();
    r.process_into(&x, &mut actual).unwrap();
    let mut raw = p.room.controls().q30();
    raw[0] = 1;
    let c = RoomControls::from_q30(raw).unwrap();
    r.set_room_controls(c).unwrap();
    p.set_room_controls(c);
    r.process_into(&x[..34], &mut actual).unwrap();
    assert_eq!(actual[..34], expected[..34]);
    let mut clone = r.clone();
    assert_eq!(r.set_room_controls(c), Err(Error::Buffer));
    r.process_into(&x[34..], &mut actual).unwrap();
    assert_eq!(actual[..478], expected[34..]);
    let mut other = [0.; 512];
    clone.process_into(&x[34..], &mut other).unwrap();
    assert_eq!(actual[..478], other[..478]);
    p.process_into(&x, &mut expected).unwrap();
    r.process_into(&x, &mut actual).unwrap();
    assert_eq!(actual.map(f32::to_bits), expected.map(f32::to_bits));
    r.finish();
    assert_eq!(r.set_room_controls(c), Err(Error::Finished));
    r.reset();
    assert_eq!(r.processor.room.controls(), c);
}
use crate::hpx::{
    aeq::AeqProfile,
    device::{DeviceControls, DeviceProfile},
    limiter::LimiterProfile,
    room::{RoomControls, RoomProfile},
};

#[test]
fn rate_mismatched_dynamics_reject_before_processing_or_buffering() {
    use crate::hpx::mbhl::{MbhlControls, MbhlProfile};
    for rate in [44100, 96000] {
        for multiband in [false, true] {
            let mut raw = [1_f32.to_bits(); 17];
            raw[0] = 1;
            raw[5] = 1;
            raw[15] = 1;
            let limiter = LimiterProfile::with_sample_rate(raw, 37, 37, rate).unwrap();
            let mut p = processor(OutputLayout::Stereo, 1);
            p.limiter = if multiband {
                Dynamics::Mbhl(Box::new(MbhlProcessor::new(
                    MbhlProfile::new(
                        MbhlControls {
                            master_bypass: false,
                            enabled: true,
                            three_band: true,
                            output_gain: 1.,
                            bypass_gain: 1.,
                        },
                        [[0., 0., 1., 0., 0.]; 4],
                        std::array::from_fn(|_| limiter.clone()),
                    )
                    .unwrap(),
                )))
            } else {
                Dynamics::Single(
                    Box::new(LimiterProcessor::new(limiter)),
                    StereoBalance::default(),
                )
            };
            let mut out = [123.; 512];
            assert_eq!(p.process_into(&[0.; 512], &mut out), Err(Error::Profile));
            assert_eq!(out, [123.; 512]);
            let mut r = HeadphoneRenderer::new(p);
            assert_eq!(r.process_into(&[0.; 34], &mut out), Err(Error::Profile));
            assert_eq!(out, [123.; 512]);
            assert_eq!(r.position, 0);
            assert!(!r.has_input);
            r.finish();
            assert_eq!(r.drain_into(&mut out), Err(Error::Profile));
        }
    }
}

#[test]
fn peak_control_boundaries_partial_checkpoint_reset_and_drain() {
    use crate::hpx::mbhl::{MbhlControls, MbhlProfile, peak::PeakProfile};
    let mut raw = [1_f32.to_bits(); 17];
    raw[0] = 1;
    raw[5] = 1;
    raw[15] = 1;
    let limiter = LimiterProfile::new(raw, 37).unwrap();
    let mbhl = MbhlProcessor::new(
        MbhlProfile::new(
            MbhlControls {
                master_bypass: false,
                enabled: true,
                three_band: true,
                output_gain: 1.,
                bypass_gain: 1.,
            },
            [[0., 0., 0.5, 0., 0.]; 4],
            std::array::from_fn(|_| limiter.clone()),
        )
        .unwrap(),
    )
    .with_peak(PeakProfile::new([0.25; 4], 0.5, 2., 2).unwrap())
    .unwrap();
    let mut chain = processor(OutputLayout::Stereo, 1);
    chain.limiter = Dynamics::Mbhl(Box::new(mbhl));
    let input = signal(4097, 2);
    let mut r = HeadphoneRenderer::new(chain.clone());
    let mut out = [0.; 512];
    r.process_into(&input[..512], &mut out).unwrap();
    r.set_peak_mode(5).unwrap();
    let mut control = r.clone();
    assert_eq!(r.set_peak_mode(6), Err(Error::Profile));
    r.process_into(&input[..34], &mut out).unwrap();
    control.process_into(&input[..34], &mut out).unwrap();
    assert_eq!(r.set_peak_mode(1), Err(Error::Buffer));
    assert_eq!(run(&mut r, &input, 1), run(&mut control, &input, 1024));
    assert_eq!(r.set_peak_mode(0), Err(Error::Finished));
    r.reset();
    chain.set_peak_mode(5).unwrap();
    assert_eq!(
        run(&mut r, &input, 17),
        run(&mut HeadphoneRenderer::new(chain), &input, 255)
    );
    assert_eq!(
        processor(OutputLayout::Stereo, 1).set_peak_mode(1),
        Err(Error::Profile)
    );
}

#[test]
fn geq_order_checkpoint_reset_and_controls_at_input_boundaries() {
    use crate::hpx::geq::{GeqProcessor, tests::profile};
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround514,
    ] {
        let base = processor(layout, 1);
        let eq = GeqProcessor::new(profile());
        assert!(base.clone().set_geq_controls(eq.controls()).is_err());
        let chain = base.with_geq(eq.clone()).unwrap();
        assert!(chain.clone().with_geq(eq).is_err());
        let input = signal(4097, layout.channels());
        let mut integrated = chain.clone();
        let mut stages = chain.clone();
        let mut a = [0.; 512];
        let mut b = a;
        for src in input[..4096 * layout.channels()].chunks_exact(256 * layout.channels()) {
            integrated.process_into(src, &mut a).unwrap();
            stages.room.process_into(src, &mut b).unwrap();
            if let Some(device) = &mut stages.device {
                device.process_validated(&mut b);
            }
            for block in b.as_chunks_mut::<128>().0.iter_mut() {
                stages
                    .geq
                    .as_mut()
                    .unwrap()
                    .process_in_place(block)
                    .unwrap();
                stages.aeq.process_validated(block);
            }
            for block in b.as_chunks_mut::<64>().0.iter_mut() {
                stages.limiter.process_validated(block);
            }
            assert_eq!(a, b);
        }
        let mut renderer = HeadphoneRenderer::new(chain.clone());
        renderer
            .process_into(&input[..256 * layout.channels()], &mut a)
            .unwrap();
        let mut words = *GeqProcessor::new(profile()).controls().words();
        words[13] = 0;
        let controls = GeqControls::from_words(words).unwrap();
        renderer.set_geq_controls(controls).unwrap();
        renderer
            .process_into(&input[..17 * layout.channels()], &mut a)
            .unwrap();
        let mut clone = renderer.clone();
        assert_eq!(renderer.set_geq_controls(controls), Err(Error::Buffer));
        assert_eq!(run(&mut renderer, &input, 1), run(&mut clone, &input, 1024));
        assert_eq!(renderer.set_geq_controls(controls), Err(Error::Finished));
        renderer.reset();
        let mut fresh = chain;
        fresh.set_geq_controls(controls).unwrap();
        assert_eq!(
            run(&mut renderer, &input, 17),
            run(&mut HeadphoneRenderer::new(fresh), &input, 255)
        );
    }
}

#[test]
fn balance_order_ramps_partial_clone_and_renderer_boundaries() {
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround514,
    ] {
        let base = processor(layout, 1);
        let mut p = base.clone();
        let mut stages = base.clone();
        let mut balance = StereoBalance::default();
        let x = signal(4096, layout.channels());
        for (i, input) in x.chunks_exact(256 * layout.channels()).enumerate() {
            let value = [0, 10, -10, -10, 5, 0][i % 6];
            p.set_balance(value).unwrap();
            balance.set_balance(value).unwrap();
            let mut a = [0.; 512];
            let mut b = a;
            p.process_into(input, &mut a).unwrap();
            stages.process_into(input, &mut b).unwrap();
            balance.process_in_place(&mut b).unwrap();
            assert_eq!(a, b);
        }
        let mut r = HeadphoneRenderer::new(base);
        r.process_into(&x[..256 * layout.channels()], &mut [0.; 512])
            .unwrap();
        r.set_balance(10).unwrap();
        r.process_into(&x[..256 * layout.channels()], &mut [0.; 512])
            .unwrap();
        r.set_balance(-10).unwrap();
        r.process_into(&x[..17 * layout.channels()], &mut [0.; 34])
            .unwrap();
        let mut checkpoint = r.clone();
        assert_eq!(r.set_balance(3), Err(Error::Buffer));
        let a = run(&mut r, &x, 1);
        let b = run(&mut checkpoint, &x, 255);
        assert_eq!(a, b);
        assert_eq!(r.set_balance(0), Err(Error::Finished));
        r.reset();
        let mut fresh = processor(layout, 1);
        fresh.set_balance(-10).unwrap();
        assert_eq!(
            run(&mut r, &x, 17),
            run(&mut HeadphoneRenderer::new(fresh), &x, 1024)
        );
    }
}

#[test]
fn loudness_order_latency_partial_history_and_drain() {
    loudness_order(false);
}
#[test]
fn noise_shelf_order_latency_partial_history_and_drain() {
    loudness_order(true);
}
fn loudness_order(extended: bool) {
    use crate::hpx::{
        loudness::{LoudnessProcessor, tests::profile},
        upmix::UpmixProcessor,
    };
    let lc = |layout, high| {
        LoudnessProcessor::new(if extended {
            crate::hpx::loudness::tests::extended(layout, high)
        } else {
            profile(layout, high)
        })
    };
    assert!(
        processor(OutputLayout::Stereo, 1)
            .with_loudness(lc(OutputLayout::Surround51, false))
            .is_err()
    );
    for high in [false, true] {
        for adaptive in [false, true] {
            let layout = if adaptive {
                OutputLayout::Surround51
            } else {
                OutputLayout::Stereo
            };
            let base = processor(OutputLayout::Surround51, 1);
            let base = if adaptive {
                base.with_ildetect(crate::hpx::ildetect::IlDetectProcessor::new(
                    crate::hpx::ildetect::tests::profile(),
                ))
                .unwrap()
            } else {
                base.with_upmix(UpmixProcessor::new(crate::hpx::upmix::tests::profile(true)))
                    .unwrap()
            };
            let chain = base.with_loudness(lc(layout, high)).unwrap();
            assert!(chain.clone().with_loudness(lc(layout, high)).is_err());
            assert_eq!(chain.latency_frames(), 32 + if high { 2304 } else { 256 });
            let x = signal(4097, layout.channels());
            let reference = run(&mut HeadphoneRenderer::new(chain.clone()), &x, 1024);
            assert_eq!(reference.len() / 2, 4097 + 256 + chain.latency_frames());
            let mut renderer = HeadphoneRenderer::new(chain.clone());
            let mut first = vec![0.; 1003 * 2];
            renderer
                .process_into(&x[..1003 * layout.channels()], &mut first)
                .unwrap();
            let mut checkpoint = renderer.clone();
            assert_eq!(first, reference[..2006]);
            assert_eq!(
                run(&mut renderer, &x[1003 * layout.channels()..], 17),
                reference[2006..]
            );
            assert_eq!(
                run(&mut checkpoint, &x[1003 * layout.channels()..], 255),
                reference[2006..]
            );
            checkpoint.reset();
            assert_eq!(run(&mut checkpoint, &x, 1), reference);
            // Explicitly compose LC -> MF, or ILDetect -> LC -> room.
            let mut integrated = chain.clone();
            let mut stages = chain;
            let mut loudness = stages.loudness.take().unwrap();
            let mut il = stages.ildetect.take();
            for input in x[..4096 * layout.channels()].chunks_exact(256 * layout.channels()) {
                let mut native = input.to_vec();
                if let Some(il) = &mut il {
                    for (src, dst) in input
                        .as_chunks::<384>()
                        .0
                        .iter()
                        .zip(native.as_chunks_mut::<384>().0.iter_mut())
                    {
                        il.process_into(src, dst).unwrap();
                    }
                }
                for block in native.chunks_exact_mut(64 * layout.channels()) {
                    let source = block.to_vec();
                    loudness.process_into(&source, block).unwrap();
                }
                let mut a = [0.; 512];
                let mut b = [0.; 512];
                integrated.process_into(input, &mut a).unwrap();
                stages.process_into(&native, &mut b).unwrap();
                assert_eq!(a, b);
            }
        }
    }
    assert!(
        processor(OutputLayout::Surround51, 1)
            .with_loudness(lc(OutputLayout::Surround51, false))
            .unwrap()
            .with_upmix(UpmixProcessor::new(crate::hpx::upmix::tests::profile(true)))
            .is_err()
    );
}

#[test]
fn adaptive_chain_keeps_partial_buffers_seek_history_and_reset() {
    use crate::hpx::ildetect::{IlDetectProcessor, tests::profile};
    let il = || IlDetectProcessor::new(profile());
    for layout in [OutputLayout::Stereo, OutputLayout::Surround514] {
        assert!(processor(layout, 1).with_ildetect(il()).is_err());
    }
    let chain = processor(OutputLayout::Surround51, 1)
        .with_ildetect(il())
        .unwrap();
    assert_eq!(chain.input_layout(), OutputLayout::Surround51);
    assert!(chain.clone().with_ildetect(il()).is_err());
    let mf = || crate::hpx::upmix::UpmixProcessor::new(crate::hpx::upmix::tests::profile(true));
    assert!(chain.clone().with_upmix(mf()).is_err());
    assert!(
        processor(OutputLayout::Surround51, 1)
            .with_upmix(mf())
            .unwrap()
            .with_ildetect(il())
            .is_err()
    );
    let mut x = signal(4097, 6);
    for frame in x.as_chunks_mut::<6>().0.iter_mut().take(1500) {
        frame[2] = 0.;
        frame[4] = 0.;
        frame[5] = 0.;
    }
    let reference = run(&mut HeadphoneRenderer::new(chain.clone()), &x, 1024);
    let mut renderer = HeadphoneRenderer::new(chain.clone());
    let split = 1003;
    let mut first = vec![0.; split * 2];
    renderer.process_into(&x[..split * 6], &mut first).unwrap();
    assert_eq!(first, reference[..split * 2]);
    let mut restored = renderer.clone();
    assert_eq!(
        run(&mut renderer, &x[split * 6..], 17),
        reference[split * 2..]
    );
    assert_eq!(
        run(&mut restored, &x[split * 6..], 255),
        reference[split * 2..]
    );
    restored.reset();
    assert_eq!(run(&mut restored, &x, 1), reference);
    // Independently compose the fixed stages to catch channel/cadence errors.
    let mut integrated = chain.clone();
    let mut stages = chain;
    let mut adaptive = stages.ildetect.take().unwrap();
    for input in x[..4096 * 6].as_chunks::<{ 256 * 6 }>().0.iter() {
        let mut native = [0.; 256 * 6];
        for (src, dst) in input
            .as_chunks::<{ 64 * 6 }>()
            .0
            .iter()
            .zip(native.as_chunks_mut::<{ 64 * 6 }>().0.iter_mut())
        {
            adaptive.process_into(src, dst).unwrap();
        }
        let mut a = [0.; 512];
        let mut b = [0.; 512];
        integrated.process_into(input, &mut a).unwrap();
        stages.process_into(&native, &mut b).unwrap();
        assert_eq!(a, b);
    }
}

#[test]
fn upmix_chain_keeps_partial_buffers_seek_history_and_reset() {
    use crate::hpx::upmix::{UpmixProcessor, tests::profile};
    assert!(
        processor(OutputLayout::Stereo, 1)
            .with_upmix(UpmixProcessor::new(profile(true)))
            .is_err()
    );
    let chain = processor(OutputLayout::Surround51, 1)
        .with_upmix(UpmixProcessor::new(profile(true)))
        .unwrap();
    assert_eq!(chain.input_layout(), OutputLayout::Stereo);
    let mut streamed = HeadphoneRenderer::new(chain.clone());
    let mut reference = chain.clone();
    let samples: Vec<f32> = (0..8192)
        .map(|i| ((i * 179 % 1999) as f32 - 999.) / 2000.)
        .collect();
    let mut expected = vec![0.; 512];
    let mut out = [0.; 512];
    for block in samples.as_chunks::<512>().0.iter() {
        reference.process_into(block, &mut out).unwrap();
        expected.extend(out);
    }
    let mut got = Vec::new();
    let mut saved = None;
    for (i, part) in samples.chunks(34).enumerate() {
        let mut out = vec![0.; part.len()];
        streamed.process_into(part, &mut out).unwrap();
        got.extend(out);
        if i == 73 {
            saved = Some((streamed.clone(), (i + 1) * 34));
        }
    }
    assert_eq!(got, expected[..samples.len()]);
    let (mut restored, offset) = saved.unwrap();
    let mut replay = Vec::new();
    for part in samples[offset..].chunks(1022) {
        let mut out = vec![0.; part.len()];
        restored.process_into(part, &mut out).unwrap();
        replay.extend(out);
    }
    assert_eq!(replay, got[offset..]);
    streamed.reset();
    let mut fresh = HeadphoneRenderer::new(chain);
    for part in samples.chunks(510) {
        let mut a = vec![0.; part.len()];
        let mut b = a.clone();
        streamed.process_into(part, &mut a).unwrap();
        fresh.process_into(part, &mut b).unwrap();
        assert_eq!(a, b);
    }
    streamed.finish();
    fresh.finish();
    loop {
        let mut a = [0.; 34];
        let mut b = [0.; 34];
        let n = streamed.drain_into(&mut a).unwrap();
        assert_eq!(n, fresh.drain_into(&mut b).unwrap());
        assert_eq!(a, b);
        if n == 0 {
            break;
        }
    }
}

#[test]
fn compressed_session_backpressure_checkpoint_generation_and_eof() {
    use crate::hpx::session::{Error as SessionHpxError, HeadphoneSession};
    use crate::{FeedState, ReadResult, SessionError, SessionState};
    let mut balanced = processor(OutputLayout::Surround51, 1);
    balanced.set_balance(7).unwrap();
    for chain in [
        balanced,
        processor(OutputLayout::Surround51, 1)
            .with_loudness(crate::hpx::loudness::LoudnessProcessor::new(
                crate::hpx::loudness::tests::extended(OutputLayout::Surround51, true),
            ))
            .unwrap(),
        processor(OutputLayout::Surround51, 1)
            .with_loudness(crate::hpx::loudness::LoudnessProcessor::new(
                crate::hpx::loudness::tests::profile(OutputLayout::Surround51, true),
            ))
            .unwrap(),
        processor(OutputLayout::Surround51, 1),
        processor(OutputLayout::Surround514, 1),
        processor(OutputLayout::Surround51, 1)
            .with_ildetect(crate::hpx::ildetect::IlDetectProcessor::new(
                crate::hpx::ildetect::tests::profile(),
            ))
            .unwrap(),
    ] {
        let layout = chain.input_layout();
        let packet = crate::pcm::tests::synthetic_layout(true, layout == OutputLayout::Surround514);
        let mut s = HeadphoneSession::new(4096, chain).unwrap();
        let origin = s.checkpoint().unwrap();
        assert!(s.drain_into(&mut [0.]).is_err());
        assert_eq!(s.state(), SessionState::Accepting);
        let mut all = Vec::new();
        let mut out = [19.; 34];
        for n in 0..4 {
            for b in &packet[..packet.len() - 1] {
                assert_eq!(s.push(&[*b]).unwrap().state, FeedState::NeedInput);
            }
            assert_eq!(
                s.push(&packet[packet.len() - 1..]).unwrap().state,
                FeedState::OutputReady
            );
            assert_eq!(s.push(&packet).unwrap().consumed, 0);
            assert!(s.checkpoint().is_err());
            assert!(s.read_into(&mut out[..1]).is_err());
            assert_eq!(out[0], 19.);
            while let ReadResult::Samples(chunk) = s.read_into(&mut out).unwrap() {
                assert_eq!(chunk.first_sample, all.len() as u64 / 2);
                assert_eq!(chunk.channels, 2);
                all.extend_from_slice(&out[..chunk.frames * 2]);
            }
            assert_eq!(s.checkpoint().unwrap().packet_index(), n + 1);
            out.fill(19.);
        }
        let saved = s.checkpoint().unwrap();
        s.finish().unwrap();
        assert_eq!(s.read_into(&mut out).unwrap(), ReadResult::End);
        s.restore(&origin, 2049).unwrap();
        let mut replay = Vec::new();
        for _ in 0..4 {
            s.push(&packet).unwrap();
            while let ReadResult::Samples(chunk) = s.read_into(&mut out).unwrap() {
                assert_eq!(chunk.first_sample, 2049 + replay.len() as u64 / 2);
                replay.extend_from_slice(&out[..chunk.frames * 2]);
            }
        }
        assert_eq!(replay, all[2049 * 2..]);
        assert!(s.restore(&saved, 4095).is_err());
        s.restore(&origin, 4097).unwrap();
        assert!(s.finish().is_err());
        assert_eq!(s.state(), SessionState::Failed);
        s.restore(&origin, 0).unwrap();
        s.push(&packet[..3]).unwrap();
        assert!(s.finish().is_err());
        s.reset();
        assert_eq!(
            s.restore(&origin, 0),
            Err(SessionHpxError::Decoder(SessionError::ForeignCheckpoint))
        );
        let point = s.checkpoint().unwrap();
        s.cancel();
        assert_eq!(s.state(), SessionState::Cancelled);
        assert!(s.restore(&point, 0).is_err());
        assert!(s.push(&packet).is_err());
        s.reset();
        s.push(&packet).unwrap();
        s.finish().unwrap();
        assert_eq!(s.state(), SessionState::Draining);
        let mut count = 0;
        while let ReadResult::Samples(c) = s.drain_into(&mut out).unwrap() {
            count += c.frames;
        }
        assert_eq!(count, 1024);
        assert_eq!(s.state(), SessionState::Ended);
    }
}

fn room(layout: OutputLayout) -> RoomProcessor {
    room_with_bypass(layout, false)
}
fn room_with_bypass(layout: OutputLayout, bypass: bool) -> RoomProcessor {
    let bits: &[u32] = if layout == OutputLayout::Surround71 {
        &[1, 2, 0, 5, 7, 8, 9, 10]
    } else {
        &[1, 2, 0, 5, 3, 4, 13, 15, 23, 24][..layout.channels()]
    };
    let mask = bits.iter().fold(0_u32, |m, &b| m | (1 << b));
    let mut bytes = b"BHPXRM01".to_vec();
    for w in [48000_u32, mask, 513, 1] {
        bytes.extend(w.to_le_bytes());
    }
    for f in [0.7_f32, 0.3, -0.25, 0.8, -0.4] {
        bytes.extend(f.to_le_bytes());
    }
    bytes.extend(b"BHPRVB01");
    for w in [48000_u32, 0_f32.to_bits(), 10_f32.to_bits(), 200] {
        bytes.extend(w.to_le_bytes());
    }
    for i in 0..9 {
        for f in [
            0_f32,
            0.,
            if (3..7).contains(&i) { 0.5 } else { 1. },
            0.,
            0.,
        ] {
            bytes.extend(f.to_le_bytes());
        }
    }
    for _ in 0..4 {
        bytes.extend(0.2_f32.to_le_bytes());
    }
    for n in [7_u32, 11, 19, 37] {
        bytes.extend(n.to_le_bytes());
    }
    for route in 0..layout.channels() * 2 {
        bytes.extend(((route + 1) as f32 * 0.01).to_le_bytes());
    }
    for route in 0..layout.channels() * 2 {
        for t in 0..513 {
            bytes.extend((if t == route || t == 512 { 0.05_f32 } else { 0. }).to_le_bytes());
        }
    }
    RoomProcessor::new(
        RoomProfile::from_bytes(&bytes).unwrap(),
        layout,
        RoomControls::from_q30([
            u32::from(bypass),
            1 << 30,
            1 << 30,
            0,
            1,
            1 << 30,
            1,
            1 << 29,
            1 << 29,
            1 << 30,
            1 << 30,
            1 << 30,
        ])
        .unwrap(),
    )
    .unwrap()
}
pub(super) fn processor(layout: OutputLayout, delay: u32) -> HeadphoneProcessor {
    let device = DeviceProcessor::new(
        DeviceProfile::new(
            [
                vec![[0.1, 0., 0.7, 0.2, 0.]],
                vec![[-0.2, 0., 0.8, 0.1, 0.]],
            ],
            [3, 7],
        )
        .unwrap(),
        DeviceControls::from_q30([0, 1, 0, 1 << 30, 1 << 30, 1 << 30]).unwrap(),
    );
    let eq = AeqProcessor::new(
        AeqProfile::new(
            [
                vec![[-0.1, 0., 0.5, 0.4, 0.]],
                vec![[0.2, 0., 0.9, 0.1, 0.]],
            ],
            [true, true],
            [[1.; 4]; 2],
            false,
        )
        .unwrap(),
    );
    let mut raw = [1.0_f32.to_bits(); 17];
    raw[0] = 1;
    raw[1] = 8_f32.to_bits();
    raw[5] = delay;
    raw[15] = 1;
    HeadphoneProcessor::new(
        room(layout),
        Some(device),
        eq,
        LimiterProcessor::new(LimiterProfile::new(raw, 37).unwrap()),
    )
}
pub(super) fn signal(frames: usize, channels: usize) -> Vec<f32> {
    (0..frames * channels)
        .map(|i| ((i * 13 % 79) as f32 - 39.) / 100.)
        .collect()
}
fn run(p: &mut HeadphoneRenderer, input: &[f32], chunk: usize) -> Vec<f32> {
    let mut result = Vec::new();
    let mut out = [17.; 2048];
    for x in input.chunks(chunk * p.input_layout().channels()) {
        let n = p.process_into(x, &mut out).unwrap();
        result.extend_from_slice(&out[..n * 2]);
    }
    p.finish();
    loop {
        let n = p.drain_into(&mut out[..chunk * 2]).unwrap();
        if n == 0 {
            break;
        }
        result.extend_from_slice(&out[..n * 2]);
    }
    result
}

#[test]
fn fixed_chain_equals_ordered_stages_with_optional_device() {
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround514,
    ] {
        for device in [false, true] {
            let mut p = processor(layout, 1);
            if !device {
                p.device = None;
            }
            let mut reference = p.clone();
            let x = signal(4096, layout.channels());
            for x in x.chunks(BLOCK_FRAMES * layout.channels()) {
                let mut a = [19.; 520];
                let mut b = [0.; 512];
                p.process_into(x, &mut a).unwrap();
                reference.room.process_into(x, &mut b).unwrap();
                if let Some(d) = &mut reference.device {
                    d.process_in_place(&mut b).unwrap();
                }
                for chunk in b.as_chunks_mut::<128>().0.iter_mut() {
                    reference.aeq.process_in_place(chunk).unwrap();
                }
                for chunk in b.as_chunks_mut::<64>().0.iter_mut() {
                    reference.limiter.process_in_place(chunk).unwrap();
                }
                assert_eq!(&a[..512], &b);
                assert_eq!(&a[512..], &[19.; 8]);
            }
        }
    }
}

#[test]
fn aeq_wrapper_clears_tiny_history_at_64_frames_for_both_dynamics_paths() {
    use crate::hpx::mbhl::{MbhlControls, MbhlProcessor, MbhlProfile};
    let eq = AeqProcessor::new(
        AeqProfile::new(
            [vec![[-0.5, 0., 0.5, 0., 0.]], vec![[-0.5, 0., 0.5, 0., 0.]]],
            [true; 2],
            [[1.; 4]; 2],
            false,
        )
        .unwrap(),
    );
    let mut raw = [1_f32.to_bits(); 17];
    raw[0] = 0;
    raw[5] = 1;
    raw[15] = 0;
    let limiter = LimiterProfile::new(raw, 37).unwrap();
    let mbhl = MbhlProcessor::new(
        MbhlProfile::new(
            MbhlControls {
                master_bypass: false,
                enabled: true,
                three_band: false,
                output_gain: 1.,
                bypass_gain: 1.,
            },
            [[0., 0., 1., 0., 0.]; 4],
            std::array::from_fn(|_| limiter.clone()),
        )
        .unwrap(),
    );
    let room = room_with_bypass(OutputLayout::Stereo, true);
    for mut processor in [
        HeadphoneProcessor::new(
            room.clone(),
            None,
            eq.clone(),
            LimiterProcessor::new(limiter),
        ),
        HeadphoneProcessor::with_mbhl(room, None, eq.clone(), mbhl),
    ] {
        let mut input = [0.; 512];
        input[0] = 1.;
        let mut out = [19.; 512];
        processor.process_into(&input, &mut out).unwrap();
        for frame in 0..256 {
            assert_eq!(
                out[frame * 2],
                if frame < 64 {
                    0.5_f32.powi(frame as i32 + 1)
                } else {
                    0.
                }
            );
            assert_eq!(out[frame * 2 + 1], 0.);
        }
        let mut continuous = input;
        eq.clone().process_in_place(&mut continuous).unwrap();
        assert_ne!(continuous[128], out[128]);
    }
}

#[test]
fn arbitrary_chunks_preserve_fixed_block_history_and_exact_delay_drain() {
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround514,
    ] {
        for delay in [1, 16] {
            let p = processor(layout, delay);
            let mut fixed = p.clone();
            let x = signal(777, layout.channels());
            let total = 777 + BLOCK_FRAMES + delay as usize * 32;
            let mut padded = x.clone();
            padded.resize(
                (total - BLOCK_FRAMES).div_ceil(BLOCK_FRAMES) * BLOCK_FRAMES * layout.channels(),
                0.,
            );
            let mut reference = vec![0.; BLOCK_FRAMES * 2];
            for x in padded.chunks(BLOCK_FRAMES * layout.channels()) {
                let mut y = [0.; 512];
                fixed.process_into(x, &mut y).unwrap();
                reference.extend(y);
            }
            reference.truncate(total * 2);
            for chunk in [1, 17, 255, 256, 1024] {
                let mut r = HeadphoneRenderer::new(p.clone());
                assert_eq!(r.latency_frames(), BLOCK_FRAMES + delay as usize * 32);
                assert_eq!(run(&mut r, &x, chunk), reference);
            }
        }
    }
}

#[test]
fn clone_reset_empty_eof_and_invalid_input_are_transactional() {
    let p = processor(OutputLayout::Surround51, 1);
    let mut r = HeadphoneRenderer::new(p.clone());
    let mut out = [19.; 2048];
    r.finish();
    assert_eq!(r.drain_into(&mut out).unwrap(), 0);
    r.reset();
    let x = signal(1000, 6);
    r.process_into(&x[..73 * 6], &mut out).unwrap();
    let saved = r.clone();
    out.fill(19.);
    assert_eq!(r.process_into(&[0.; 5], &mut out), Err(Error::Buffer));
    assert_eq!(
        r.process_into(&[f32::NAN; 6], &mut out),
        Err(Error::Samples)
    );
    assert_eq!(r.process_into(&x, &mut out[..1]), Err(Error::Buffer));
    assert_eq!(r.drain_into(&mut out), Err(Error::Finished));
    assert_eq!(out, [19.; 2048]);
    assert_eq!(
        run(&mut r, &x[73 * 6..], 17),
        run(&mut saved.clone(), &x[73 * 6..], 1024)
    );
    r.finish();
    assert_eq!(r.drain_into(&mut []).unwrap(), 0);
    assert_eq!(r.process_into(&[0.; 6], &mut out), Err(Error::Finished));
    r.reset();
    assert_eq!(
        run(&mut r, &x, 1),
        run(&mut HeadphoneRenderer::new(p.clone()), &x, 256)
    );
    let mut fixed = p.clone();
    let mut dest = [19.; 512];
    let mut bad = vec![0.; 6 * 256];
    bad[1500] = f32::INFINITY;
    assert_eq!(fixed.process_into(&bad, &mut dest), Err(Error::Samples));
    assert_eq!(dest, [19.; 512]);
    let mut expected = [0.; 512];
    fixed.process_into(&x[..6 * 256], &mut dest).unwrap();
    p.clone()
        .process_into(&x[..6 * 256], &mut expected)
        .unwrap();
    assert_eq!(dest, expected);
}
