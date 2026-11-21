use super::*;

fn waveform<'a>(index: u8, samples: &'a [f32], gains: &'a [f32]) -> CoherentWaveformBlock<'a> {
    CoherentWaveformBlock {
        id: WaveformId {
            object_id: 42,
            waveform_index: index,
        },
        samples,
        destination_gains: gains,
        smoothing: 0.5,
    }
}

fn routed(
    r: &mut ObjectRenderer,
    waveforms: &[CoherentWaveformBlock<'_>],
    n: usize,
) -> Vec<Vec<f32>> {
    let mut output = vec![vec![99.; n]; r.layout.channels()];
    let mut planes: Vec<_> = output.iter_mut().map(Vec::as_mut_slice).collect();
    r.render_waveforms(waveforms, None, n, &mut planes).unwrap();
    output
}

fn controlled<'a>(
    samples: &'a [f32],
    points: &'a [PointSourceControl],
) -> ControlledObjectBlock<'a> {
    ControlledObjectBlock {
        id: 42.into(),
        samples,
        points,
        extended: &[],
        gain: 1.,
        smoothing: 0.5,
    }
}

fn rendered_controls(
    r: &mut ObjectRenderer,
    objects: &[ControlledObjectBlock<'_>],
    n: usize,
) -> Vec<Vec<f32>> {
    let mut output = vec![vec![99.; n]; r.layout.channels()];
    let mut planes: Vec<_> = output.iter_mut().map(Vec::as_mut_slice).collect();
    r.render_controlled(objects, None, n, &mut planes).unwrap();
    output
}

#[test]
fn default_controls_preserve_legacy_power_gains_and_pcm() {
    let samples = [0.25; 31];
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround514,
    ] {
        let mut old = ObjectRenderer::new(layout);
        let mut new = old.clone();
        for (az, el) in [(0., 90.), (-28.0004, 0.), (70., -45.), (-135., 45.)] {
            let points = [point(az, el)];
            let controls = [points[0].into()];
            assert_eq!(
                old.point_gains(points[0]),
                new.controlled_point_gains(controls[0])
            );
            assert_eq!(
                render(
                    &mut old,
                    &[block(42, &samples, &points, 0.5)],
                    samples.len()
                ),
                rendered_controls(&mut new, &[controlled(&samples, &controls)], samples.len()),
            );
        }
        let source = ExtendedSource {
            azimuth: 35.,
            elevation: -18.,
            width: 90.,
            height: 35.,
            rotation: -25.,
            gain: 1.,
        };
        assert_eq!(
            old.extended_gains(source),
            new.controlled_extended_gains(source.into())
        );
    }
}

#[test]
fn snap_uses_raw_angles_cartesian_threshold_and_physical_speakers() {
    let r = ObjectRenderer::new(OutputLayout::Stereo);
    let snap = |az, el, tolerance| {
        r.controlled_point_gains(PointSourceControl {
            point: point(az, el),
            snap_tolerance_degrees: tolerance,
            normalization: SourceNormalization::Power,
        })
        .unwrap()
    };
    // Synthetic SDK regressions straddle the threshold. Millidegree rounding
    // before snapping would reverse these two decisions.
    assert_eq!(snap(-28.0004, 0., 3.9994)[..2], [1., 0.]);
    assert!(snap(-27.9996, 0., 4.)[1] > 0.);
    assert!(snap(-28., 0., 3.99)[1] > 0.);
    assert_eq!(snap(-28., 0., 4.01)[..2], [1., 0.]);
    assert_eq!(snap(0., 0., 360.)[..2], [1., 0.]); // equal distance: SDK left first
    assert_eq!(snap(0., 45., 75.), r.point_gains(point(0., 45.)).unwrap());
    // Virtual height directions are within this tolerance; physical L/R are not.
    for bad in [f32::NAN, f32::INFINITY, -0.001, 360.001] {
        assert_eq!(
            r.controlled_point_gains(PointSourceControl {
                point: point(0., 0.),
                snap_tolerance_degrees: bad,
                normalization: SourceNormalization::Power,
            }),
            Err(ObjectRenderError::InvalidSnapTolerance)
        );
    }
}

#[test]
fn amplitude_normalization_keeps_signed_sum_and_clamps_after_division() {
    let r = ObjectRenderer::new(OutputLayout::Stereo);
    let center = PointSourceControl {
        point: point(0., 0.),
        snap_tolerance_degrees: 0.,
        normalization: SourceNormalization::Amplitude,
    };
    assert_eq!(r.controlled_point_gains(center).unwrap()[..2], [0.5, 0.5]);
    let zero = ExtendedSource {
        azimuth: 0.,
        elevation: 0.,
        width: 0.,
        height: 0.,
        rotation: 30.,
        gain: 1.,
    };
    assert_eq!(
        r.controlled_extended_gains(ExtendedSourceControl {
            source: zero,
            normalization: SourceNormalization::Amplitude,
        }),
        r.controlled_point_gains(center)
    );
    let r = ObjectRenderer::new(OutputLayout::Surround51);
    // Fixed SDK observation: the signed integral sum is negative. Using abs()
    // normalization, clipping first or normalizing again would lose this result.
    let gains = r
        .controlled_extended_gains(ExtendedSourceControl {
            source: ExtendedSource {
                width: 0.001,
                height: 0.001,
                ..zero
            },
            normalization: SourceNormalization::Amplitude,
        })
        .unwrap();
    assert_eq!(gains, [0., 0., 0., 0., 1., 1., 0., 0., 0., 0.]);
}

#[test]
fn controlled_mixed_gains_apply_each_layer_once_and_keep_bed_suffix() {
    let mut r = ObjectRenderer::new(OutputLayout::Stereo);
    let samples = [1., -1.];
    let points = [PointSourceControl {
        point: PointSource {
            gain: 0.25,
            ..point(-28., 0.)
        },
        snap_tolerance_degrees: 6.,
        normalization: SourceNormalization::Amplitude,
    }];
    let extended = [ExtendedSourceControl {
        source: ExtendedSource {
            azimuth: 0.,
            elevation: 0.,
            width: 360.,
            height: 360.,
            rotation: 0.,
            gain: 0.5,
        },
        normalization: SourceNormalization::Amplitude,
    }];
    let object = ControlledObjectBlock {
        extended: &extended,
        gain: 2.,
        smoothing: 0.,
        ..controlled(&samples, &points)
    };
    let bed = [[0.125; 2], [-0.125; 2]];
    let mut pcm = [[7.; 4]; 2];
    r.render_controlled(
        &[object],
        Some(&bed.each_ref().map(|p| &p[..])),
        2,
        &mut pcm.each_mut().map(|p| &mut p[..]),
    )
    .unwrap();
    near(pcm[0][0], 1.125);
    near(pcm[0][1], -0.875);
    near(pcm[1][0], 0.375);
    near(pcm[1][1], -0.625);
    assert_eq!(pcm[0][2..], [7.; 2]);
    assert_eq!(pcm[1][2..], [7.; 2]);
}

#[test]
fn waveform_indices_have_independent_history_through_splits_reordering_and_clone() {
    let samples_a = [1.; 33];
    let samples_b = [0.5; 33];
    let a = waveform(0, &samples_a, &[1., 0.]);
    let b = waveform(1, &samples_b, &[0., 1.]);
    let mut whole = ObjectRenderer::new(OutputLayout::Stereo);
    let expected = routed(&mut whole, &[a, b], 33);
    let mut split = ObjectRenderer::new(OutputLayout::Stereo);
    let first = routed(
        &mut split,
        &[
            CoherentWaveformBlock {
                samples: &samples_a[..13],
                ..a
            },
            CoherentWaveformBlock {
                samples: &samples_b[..13],
                ..b
            },
        ],
        13,
    );
    let mut checkpoint = split.clone();
    let tail = [
        CoherentWaveformBlock {
            samples: &samples_b[13..],
            ..b
        },
        CoherentWaveformBlock {
            samples: &samples_a[13..],
            ..a
        },
    ];
    let second = routed(&mut split, &tail, 20);
    assert_eq!(second, routed(&mut checkpoint, &tail, 20));
    for c in 0..2 {
        assert_eq!(
            expected[c],
            [first[c].as_slice(), second[c].as_slice()].concat()
        );
    }
    near(expected[0][0], 0.5);
    near(expected[1][0], 0.25);
    split.reset();
    assert_eq!(expected, routed(&mut split, &[a, b], 33));
}

#[test]
fn all_rendering_apis_share_only_waveform_zero_history() {
    let mut r = ObjectRenderer::new(OutputLayout::Stereo);
    let samples = [1.];
    let points = [point(-30., 0.)];
    assert_eq!(
        render(&mut r, &[block(42, &samples, &points, 0.)], 1)[0],
        [1.]
    );
    let a = waveform(0, &samples, &[0., 1.]);
    let b = waveform(1, &samples, &[1., 0.]);
    let mixed = routed(&mut r, &[a, b], 1);
    assert_eq!(mixed[0], [1.]);
    assert_eq!(mixed[1], [0.5]);
    let controls = [point(30., 0.).into()];
    let continued = rendered_controls(&mut r, &[controlled(&samples, &controls)], 1);
    near(continued[0][0], 0.25);
    near(continued[1][0], 0.75);
    // The omitted index one starts from zero when reintroduced.
    let reintroduced = routed(&mut r, &[a, b], 1);
    near(reintroduced[0][0], 0.625);
    near(reintroduced[1][0], 0.875);
}

#[test]
fn explicit_lfe_and_gain_bounds_are_not_normalized_or_clipped() {
    let mut r = ObjectRenderer::new(OutputLayout::Surround51);
    let samples = [16.];
    let gains = [8192., 0., 0., 2., 0., 0.];
    let w = CoherentWaveformBlock {
        smoothing: 0.,
        ..waveform(254, &samples, &gains)
    };
    let actual = routed(&mut r, &[w], 1);
    assert_eq!(actual[0], [131072.]);
    assert_eq!(actual[3], [32.]);
    let hold = CoherentWaveformBlock {
        smoothing: 1.,
        destination_gains: &[0.; 6],
        ..w
    };
    assert_eq!(actual, routed(&mut r, &[hold], 1));
}

#[test]
fn waveform_capacity_is_global_and_single_waveform_removal_keeps_other_histories() {
    let mut r = ObjectRenderer::new(OutputLayout::Stereo);
    let samples = [1.];
    let gains = [1., 0.];
    let all: Vec<_> = (0..MAX_RENDER_WAVEFORMS)
        .map(|i| waveform(i as u8, &samples, &gains))
        .collect();
    assert_eq!(routed(&mut r, &all, 1)[0], [112.]);
    let retained = &all[..MAX_RENDER_WAVEFORMS - 1];
    assert_eq!(routed(&mut r, retained, 1)[0], [167.25]);
    assert_eq!(routed(&mut r, &all, 1)[0], [195.625]);
    let mut output = [[7.; 1]; 2];
    let mut excess = all.clone();
    excess.push(waveform(254, &samples, &gains));
    assert_eq!(
        r.render_waveforms(&excess, None, 1, &mut output.each_mut().map(|p| &mut p[..])),
        Err(ObjectRenderError::Capacity)
    );
    assert_eq!(output, [[7.; 1]; 2]);
}

#[test]
fn invalid_waveform_routes_are_atomic_after_a_valid_prefix() {
    let mut r = ObjectRenderer::new(OutputLayout::Stereo);
    let samples = [1.; 4];
    let good = waveform(0, &samples, &[1., 0.]);
    routed(&mut r, &[good], 4);
    let other = waveform(1, &samples, &[0., 1.]);
    for (bad, error) in [
        (good, ObjectRenderError::DuplicateWaveform),
        (
            CoherentWaveformBlock {
                id: WaveformId {
                    object_id: 42,
                    waveform_index: 255,
                },
                ..other
            },
            ObjectRenderError::InvalidWaveform,
        ),
        (
            CoherentWaveformBlock {
                destination_gains: &[0.],
                ..other
            },
            ObjectRenderError::InvalidBuffer,
        ),
        (
            CoherentWaveformBlock {
                destination_gains: &[0., -0.001],
                ..other
            },
            ObjectRenderError::InvalidGain,
        ),
        (
            CoherentWaveformBlock {
                destination_gains: &[0., 8192.001],
                ..other
            },
            ObjectRenderError::InvalidGain,
        ),
        (
            CoherentWaveformBlock {
                destination_gains: &[0., f32::NAN],
                ..other
            },
            ObjectRenderError::InvalidGain,
        ),
        (
            CoherentWaveformBlock {
                samples: &[f32::INFINITY; 4],
                ..other
            },
            ObjectRenderError::InvalidSamples,
        ),
        (
            CoherentWaveformBlock {
                samples: &[1.; 3],
                ..other
            },
            ObjectRenderError::InvalidSamples,
        ),
        (
            CoherentWaveformBlock {
                smoothing: 1.001,
                ..other
            },
            ObjectRenderError::InvalidSmoothing,
        ),
    ] {
        let mut checkpoint = r.clone();
        let mut pcm = [[7.; 6]; 2];
        assert_eq!(
            r.render_waveforms(
                &[good, bad],
                None,
                4,
                &mut pcm.each_mut().map(|p| &mut p[..])
            ),
            Err(error)
        );
        assert_eq!(pcm, [[7.; 6]; 2]);
        assert_eq!(
            routed(&mut r, &[good], 4),
            routed(&mut checkpoint, &[good], 4)
        );
    }
}

#[test]
fn invalid_control_and_source_count_preserve_pcm_and_history() {
    let mut r = ObjectRenderer::new(OutputLayout::Stereo);
    let samples = [1.; 4];
    let points = [point(0., 0.).into()];
    let good = controlled(&samples, &points);
    rendered_controls(&mut r, &[good], 4);
    let invalid = [PointSourceControl {
        snap_tolerance_degrees: f32::NAN,
        ..points[0]
    }];
    let many = [points[0]; MAX_OBJECT_POINTS + 1];
    for bad_points in [&invalid[..], &many[..], &[]] {
        let mut checkpoint = r.clone();
        let bad = ControlledObjectBlock {
            id: 43.into(),
            points: bad_points,
            ..good
        };
        let mut pcm = [[7.; 6]; 2];
        assert!(
            r.render_controlled(
                &[good, bad],
                None,
                4,
                &mut pcm.each_mut().map(|p| &mut p[..])
            )
            .is_err()
        );
        assert_eq!(pcm, [[7.; 6]; 2]);
        assert_eq!(
            rendered_controls(&mut r, &[good], 4),
            rendered_controls(&mut checkpoint, &[good], 4)
        );
    }
}

#[test]
fn waveform_routes_reuse_workspaces_and_preserve_the_bed_and_suffix() {
    let mut r = ObjectRenderer::new(OutputLayout::Stereo);
    let addresses = (r.states.as_ptr(), r.targets.as_ptr());
    let samples = [0.5; 4];
    let w = CoherentWaveformBlock {
        smoothing: 0.,
        ..waveform(1, &samples, &[2., 1.])
    };
    let bed = [[0.25; 4], [-0.25; 4]];
    let mut pcm = [[7.; 6]; 2];
    for _ in 0..3 {
        r.render_waveforms(
            &[w],
            Some(&bed.each_ref().map(|p| &p[..])),
            4,
            &mut pcm.each_mut().map(|p| &mut p[..]),
        )
        .unwrap();
        assert_eq!(&pcm[0][..4], &[1.25; 4]);
        assert_eq!(&pcm[1][..4], &[0.25; 4]);
        assert_eq!(&pcm[0][4..], &[7.; 2]);
        assert_eq!(&pcm[1][4..], &[7.; 2]);
    }
    r.reset();
    assert_eq!(addresses, (r.states.as_ptr(), r.targets.as_ptr()));
}
