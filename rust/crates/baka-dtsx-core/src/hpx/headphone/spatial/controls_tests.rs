//! Combination regressions. Synthetic caller-owned models; not SDK/device evidence.
use super::*;
use crate::hpx::{
    device::DeviceProcessor,
    loudness::{LoudnessProcessor, tests::extended},
};

fn model(reduced: bool) -> DeviceProfile {
    DeviceProfile::new(
        [
            vec![[-0.2, 0.04, 0.7, 0.1, -0.1]],
            if reduced {
                vec![]
            } else {
                vec![[0.1, 0., 0.8, 0.2, 0.]]
            },
        ],
        if reduced { [7, 3] } else { [3, 7] },
    )
    .unwrap()
}
fn correction(bypass: bool) -> DeviceControls {
    DeviceControls::from_q30([u32::from(bypass), 1, 0, 1 << 29, 1 << 29, 1 << 29]).unwrap()
}
fn combined(channels: usize, high: bool) -> SpatialProcessor {
    let mut p = if channels == 2 {
        fixture(high)
    } else {
        multichannel::fixture(channels, high)
    };
    let inner = p.chain.inner_mut();
    inner.device = Some(DeviceProcessor::new(model(false), correction(false)));
    // Attach after MF so that LC retains the original stereo/native input layout.
    let layout = inner.input_layout();
    inner.loudness = Some(Box::new(LoudnessProcessor::new(extended(layout, false))));
    let initial = p.state().applied;
    SpatialProcessor::build(p.chain, (*p.profiles).clone(), initial).unwrap()
}

fn updates(p: &mut SpatialProcessor, block: usize) {
    match block {
        1 => {
            p.select(if p.input_layout() == OutputLayout::Stereo {
                SpatialMode::Upmix
            } else {
                SpatialMode::Default
            })
            .unwrap();
        }
        2 => {
            p.update_loudness(LoudnessUpdate::HighLatency(true))
                .unwrap();
        }
        3 => {
            p.set_device_profile(model(true)).unwrap();
            p.set_loudness_target_db(-18).unwrap();
        }
        4 => {
            p.set_device_controls(correction(true)).unwrap();
            p.update_loudness(LoudnessUpdate::NoiseEnabled(false))
                .unwrap();
        }
        5 => {
            p.update_loudness(LoudnessUpdate::ProcessDiscard(true))
                .unwrap();
        }
        6 => {
            p.update_loudness(LoudnessUpdate::ProcessDiscard(false))
                .unwrap();
            p.set_device_controls(correction(false)).unwrap();
        }
        7 => {
            p.update_loudness(LoudnessUpdate::Enabled(false)).unwrap();
        }
        8 => {
            p.update_loudness(LoudnessUpdate::Enabled(true)).unwrap();
            p.update_loudness(LoudnessUpdate::NoiseEnabled(true))
                .unwrap();
        }
        9 => {
            if p.input_layout() == OutputLayout::Stereo {
                p.select(SpatialMode::Wide).unwrap();
            }
        }
        // Leave a pending 3-band selection at EOF, with long LC lookahead.
        11 if p.input_layout() == OutputLayout::Stereo => {
            p.select(SpatialMode::Upmix).unwrap();
        }
        _ => {}
    }
}
fn stream_updates(r: &mut SpatialRenderer, block: usize) {
    // Feed the same events through the public buffered API, not its processor.
    match block {
        1 => {
            r.select(if r.input_layout() == OutputLayout::Stereo {
                SpatialMode::Upmix
            } else {
                SpatialMode::Default
            })
            .unwrap();
        }
        2 => {
            r.update_loudness(LoudnessUpdate::HighLatency(true))
                .unwrap();
        }
        3 => {
            r.set_device_profile(model(true)).unwrap();
            r.set_loudness_target_db(-18).unwrap();
        }
        4 => {
            r.set_device_controls(correction(true)).unwrap();
            r.update_loudness(LoudnessUpdate::NoiseEnabled(false))
                .unwrap();
        }
        5 => {
            r.update_loudness(LoudnessUpdate::ProcessDiscard(true))
                .unwrap();
        }
        6 => {
            r.update_loudness(LoudnessUpdate::ProcessDiscard(false))
                .unwrap();
            r.set_device_controls(correction(false)).unwrap();
        }
        7 => {
            r.update_loudness(LoudnessUpdate::Enabled(false)).unwrap();
        }
        8 => {
            r.update_loudness(LoudnessUpdate::Enabled(true)).unwrap();
            r.update_loudness(LoudnessUpdate::NoiseEnabled(true))
                .unwrap();
        }
        9 => {
            if r.input_layout() == OutputLayout::Stereo {
                r.select(SpatialMode::Wide).unwrap();
            }
        }
        11 if r.input_layout() == OutputLayout::Stereo => {
            r.select(SpatialMode::Upmix).unwrap();
        }
        _ => {}
    }
}

#[test]
fn combinations_keep_queued_pcm_clone_and_full_lc_plus_pending_preset_tail() {
    for channels in [2, 6, 8, 10] {
        for high in [false, true] {
            let initial = combined(channels, high);
            let mut p = initial.clone();
            let input = super::super::super::tests::signal(BLOCK_FRAMES, channels);
            let silence = vec![0.; input.len()];
            let mut out = [0.; BLOCK_FRAMES * 2];
            let mut expected = vec![0.; BLOCK_FRAMES * 2];
            for block in 0..12 {
                updates(&mut p, block);
                p.process_into(&input, &mut out).unwrap();
                expected.extend(out);
            }
            let tail = p.drain_latency();
            // LC is 2304 low-rate frames; do not use cached short/zero LC latency.
            let dynamics =
                p.latencies[p.state.applied as usize].max(p.latencies[p.state.selected as usize]);
            assert_eq!(tail, 2304 * if high { 2 } else { 1 } + dynamics);
            let mut left = tail;
            while left > 0 {
                p.process_into(&silence, &mut out).unwrap();
                let n = left.min(BLOCK_FRAMES);
                expected.extend_from_slice(&out[..n * 2]);
                left -= n;
            }
            for chunk in [1, 127, 1024] {
                let mut r = SpatialRenderer::new(initial.clone());
                let mut actual = Vec::new();
                for block in 0..12 {
                    stream_updates(&mut r, block);
                    for (i, src) in input.chunks(chunk * channels).enumerate() {
                        let copy = (i == 0).then(|| r.clone());
                        let mut reference = out;
                        r.process_into(src, &mut out).unwrap();
                        if let Some(mut copy) = copy {
                            copy.process_into(src, &mut reference).unwrap();
                            assert_eq!(out.map(f32::to_bits), reference.map(f32::to_bits));
                        }
                        actual.extend_from_slice(&out[..src.len() / channels * 2]);
                    }
                }
                r.finish();
                loop {
                    let n = r.drain_into(&mut out[..254]).unwrap();
                    if n == 0 {
                        break;
                    }
                    actual.extend_from_slice(&out[..n * 2]);
                }
                assert_eq!(actual.len(), expected.len());
                assert!(
                    actual
                        .iter()
                        .zip(&expected)
                        .all(|(a, b)| a.to_bits() == b.to_bits()),
                    "{channels} channels, high={high}, chunk={chunk}"
                );
            }
        }
    }
}

#[test]
fn invalid_updates_and_stream_boundaries_leave_live_combination_unchanged() {
    for high in [false, true] {
        let mut p = combined(2, high);
        let input = super::super::super::tests::signal(BLOCK_FRAMES, 2);
        let mut a = [0.; BLOCK_FRAMES * 2];
        p.select(SpatialMode::Upmix).unwrap();
        p.process_into(&input, &mut a).unwrap();
        let mut saved = p.clone();
        let wrong = DeviceProfile::with_sample_rate([vec![], vec![]], [0; 2], 44100).unwrap();
        assert_eq!(p.set_device_profile(wrong.clone()), Err(Error::Profile));
        assert_eq!(p.set_loudness_target_db(-41), Err(Error::Profile));
        assert_eq!(
            p.update_loudness(LoudnessUpdate::Attack(0)),
            Err(Error::Profile)
        );
        assert_eq!(p.state(), saved.state());
        let mut b = a;
        for _ in 0..6 {
            p.process_into(&input, &mut a).unwrap();
            saved.process_into(&input, &mut b).unwrap();
            assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
        }
        let mut r = SpatialRenderer::new(p);
        r.process_into(&input[..34], &mut a).unwrap();
        let mut saved = r.clone();
        assert_eq!(r.set_device_controls(correction(true)), Err(Error::Buffer));
        assert_eq!(r.set_device_profile(model(true)), Err(Error::Buffer));
        assert_eq!(
            r.update_loudness(LoudnessUpdate::HighLatency(true)),
            Err(Error::Buffer)
        );
        assert_eq!(r.set_loudness_target_db(-18), Err(Error::Buffer));
        r.process_into(&input[34..], &mut a).unwrap();
        saved.process_into(&input[34..], &mut b).unwrap();
        assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
        r.finish();
        assert_eq!(
            r.set_device_controls(correction(true)),
            Err(Error::Finished)
        );
        assert_eq!(r.set_device_profile(wrong), Err(Error::Finished));
        assert_eq!(
            r.update_loudness(LoudnessUpdate::Enabled(false)),
            Err(Error::Finished)
        );
        assert_eq!(r.set_loudness_target_db(-18), Err(Error::Finished));
        r.reset();
        saved.reset();
        r.process_into(&input, &mut a).unwrap();
        saved.process_into(&input, &mut b).unwrap();
        r.process_into(&input, &mut a).unwrap();
        saved.process_into(&input, &mut b).unwrap();
        assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
    }
}

#[test]
fn public_target_converts_once_and_missing_stages_are_rejected() {
    for high in [false, true] {
        let mut p = combined(2, high);
        let mut reference = p.clone();
        p.set_loudness_target_db(-18).unwrap();
        reference
            .update_loudness(LoudnessUpdate::TargetDb(if high { -24 } else { -18 }))
            .unwrap();
        let input = super::super::super::tests::signal(BLOCK_FRAMES, 2);
        let mut a = [0.; BLOCK_FRAMES * 2];
        let mut b = a;
        for _ in 0..8 {
            p.process_into(&input, &mut a).unwrap();
            reference.process_into(&input, &mut b).unwrap();
            assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
        }
        let mut p = fixture(high);
        assert_eq!(
            p.set_device_controls(correction(false)),
            Err(Error::Profile)
        );
        assert_eq!(p.set_device_profile(model(false)), Err(Error::Profile));
        assert_eq!(
            p.update_loudness(LoudnessUpdate::Enabled(true)),
            Err(Error::Profile)
        );
        assert_eq!(p.set_loudness_target_db(-18), Err(Error::Profile));
    }
}
