use super::*;
mod controls;
mod extended;

fn point(azimuth: f32, elevation: f32) -> PointSource {
    PointSource {
        azimuth,
        elevation,
        gain: 1.,
    }
}
fn block<'a>(
    id: u32,
    samples: &'a [f32],
    points: &'a [PointSource],
    smoothing: f32,
) -> ObjectBlock<'a> {
    ObjectBlock {
        id,
        samples,
        points,
        smoothing,
        gain: 1.,
    }
}
fn render(renderer: &mut ObjectRenderer, objects: &[ObjectBlock<'_>], n: usize) -> Vec<Vec<f32>> {
    let mut output = vec![vec![99.; n]; renderer.layout.channels()];
    let mut planes: Vec<_> = output.iter_mut().map(Vec::as_mut_slice).collect();
    renderer.render(objects, None, n, &mut planes).unwrap();
    output
}
fn near(a: f32, b: f32) {
    assert!((a - b).abs() < 2e-6, "{a} != {b}");
}

#[test]
fn fixed_speakers_and_lfe_exclusion() {
    let renderer = ObjectRenderer::new(OutputLayout::Surround514);
    for (c, (az, el)) in [
        (0, (-30., 0.)),
        (1, (30., 0.)),
        (2, (0., 0.)),
        (4, (-110., 0.)),
        (5, (110., 0.)),
        (6, (-45., 45.)),
        (7, (45., 45.)),
        (8, (-135., 45.)),
        (9, (135., 45.)),
    ] {
        let gains = renderer.point_gains(point(az, el)).unwrap();
        for (i, gain) in gains.into_iter().enumerate() {
            near(gain, if i == c { 1. } else { 0. });
        }
    }
}

#[test]
fn sphere_has_finite_nonnegative_constant_power_and_mirror_symmetry() {
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround514,
    ] {
        let renderer = ObjectRenderer::new(layout);
        let mirrors = if layout == OutputLayout::Stereo {
            [1, 0, 2, 3, 4, 5, 6, 7, 8, 9]
        } else {
            [1, 0, 2, 3, 5, 4, 7, 6, 9, 8]
        };
        for el in (-90..=90).step_by(5) {
            for az in (-180..=180).step_by(5) {
                let a = renderer.point_gains(point(az as f32, el as f32)).unwrap();
                let b = renderer.point_gains(point(-az as f32, el as f32)).unwrap();
                assert!(a.iter().all(|g| g.is_finite() && *g >= 0. && *g <= 1.));
                near(a.iter().map(|g| g * g).sum(), 1.);
                for i in 0..10 {
                    near(a[i], b[mirrors[i]]);
                }
                if layout != OutputLayout::Stereo {
                    assert_eq!(a[3], 0.);
                }
            }
        }
    }
}

#[test]
fn common_edges_are_continuous() {
    let r = ObjectRenderer::new(OutputLayout::Surround514);
    for (az, el) in [
        (0., 90.),
        (0., 45.),
        (180., 45.),
        (-90., 45.),
        (0., 0.),
        (-70., 0.),
    ] {
        let center = r.point_gains(point(az, el)).unwrap();
        for (da, de) in [(0.0001, 0.), (-0.0001, 0.), (0., -0.0001)] {
            let a = (az + da + 180.) % 360. - 180.;
            let side = r.point_gains(point(a, el + de)).unwrap();
            assert!(center.iter().zip(side).all(|(c, s)| (*c - s).abs() < 1e-4));
        }
    }
}

#[test]
fn gain_is_applied_once_and_smoothing_matches_sdk_control() {
    let mut r = ObjectRenderer::new(OutputLayout::Surround51);
    let samples = [1.; 8];
    let left = [point(-30., 0.)];
    let right = [point(30., 0.)];
    let mut first = block(42, &samples, &left, 0.);
    first.gain = 0.5;
    let a = render(&mut r, &[first], 8);
    assert_eq!(a[0], [0.5; 8]);
    let b = render(&mut r, &[block(42, &samples, &right, 0.5)], 8);
    for (i, (&left, &right)) in b[0].iter().zip(&b[1]).enumerate() {
        near(left, 0.5 * 0.5_f32.powi(i as i32 + 1));
        near(right, 1. - 0.5_f32.powi(i as i32 + 1));
    }
}

#[test]
fn moving_objects_retain_identity_across_reordering_and_block_splits() {
    let mut full = ObjectRenderer::new(OutputLayout::Surround514);
    let samples = [0.25; 33];
    let p = [point(-50., 20.)];
    let q = [point(70., -10.)];
    let expected = render(
        &mut full,
        &[block(7, &samples, &p, 0.97), block(9, &samples, &q, 0.6)],
        33,
    );
    let mut split = ObjectRenderer::new(OutputLayout::Surround514);
    let a = render(
        &mut split,
        &[
            block(7, &samples[..13], &p, 0.97),
            block(9, &samples[..13], &q, 0.6),
        ],
        13,
    );
    let mut checkpoint = split.clone();
    let b = render(
        &mut split,
        &[
            block(9, &samples[13..], &q, 0.6),
            block(7, &samples[13..], &p, 0.97),
        ],
        20,
    );
    for c in 0..10 {
        assert_eq!(expected[c], [a[c].as_slice(), b[c].as_slice()].concat());
    }
    assert_eq!(
        b,
        render(
            &mut checkpoint,
            &[
                block(9, &samples[13..], &q, 0.6),
                block(7, &samples[13..], &p, 0.97)
            ],
            20
        )
    );
}

#[test]
fn multiple_points_sum_coherently_and_bed_lfe_is_preserved() {
    let mut r = ObjectRenderer::new(OutputLayout::Surround51);
    let points = [point(-30., 0.), point(30., 0.)];
    let samples = [0.5; 4];
    let bed = [[0.125; 4]; 6];
    let bed_refs: Vec<_> = bed.iter().map(|p| &p[..]).collect();
    let mut output = [[9.; 7]; 6];
    let mut refs: Vec<_> = output.iter_mut().map(|p| &mut p[..]).collect();
    r.render(
        &[block(5, &samples, &points, 0.)],
        Some(&bed_refs),
        4,
        &mut refs,
    )
    .unwrap();
    for (i, p) in output.iter().enumerate() {
        assert_eq!(&p[..4], &[if i < 2 { 0.625 } else { 0.125 }; 4]);
        assert_eq!(&p[4..], &[9.; 3]);
    }
}

#[test]
fn removal_reset_and_id_reuse_have_no_stale_gain() {
    let mut r = ObjectRenderer::new(OutputLayout::Stereo);
    let samples = [1.; 4];
    let left = [point(-30., 0.)];
    let right = [point(30., 0.)];
    render(&mut r, &[block(1, &samples, &left, 0.)], 4);
    assert!(render(&mut r, &[], 4).iter().flatten().all(|s| *s == 0.));
    let a = render(&mut r, &[block(1, &samples, &right, 0.5)], 4);
    assert_eq!(a[0], [0.; 4]);
    near(a[1][0], 0.5);
    r.reset();
    assert_eq!(a, render(&mut r, &[block(1, &samples, &right, 0.5)], 4));
}

#[test]
fn rejected_block_preserves_pcm_and_history_even_after_valid_object() {
    let mut r = ObjectRenderer::new(OutputLayout::Stereo);
    let samples = [1.; 4];
    let good = [point(-30., 0.)];
    let bad = [point(f32::NAN, 0.)];
    render(&mut r, &[block(1, &samples, &good, 0.5)], 4);
    let mut control = r.clone();
    let mut output = [[7.; 4]; 2];
    assert_eq!(
        r.render(
            &[block(1, &samples, &good, 0.5), block(2, &samples, &bad, 0.)],
            None,
            4,
            &mut output.iter_mut().map(|p| &mut p[..]).collect::<Vec<_>>()
        ),
        Err(ObjectRenderError::InvalidPosition)
    );
    assert_eq!(output, [[7.; 4]; 2]);
    assert_eq!(
        render(&mut r, &[block(1, &samples, &good, 0.5)], 4),
        render(&mut control, &[block(1, &samples, &good, 0.5)], 4)
    );
}

#[test]
fn duplicate_capacity_and_nonfinite_data_are_rejected() {
    let mut r = ObjectRenderer::new(OutputLayout::Stereo);
    let samples = [0.; 1];
    let points = [point(0., 0.)];
    let b = block(1, &samples, &points, 0.);
    let mut out = [[0.; 1]; 2];
    let mut run = |objects: &[ObjectBlock<'_>]| {
        r.render(
            objects,
            None,
            1,
            &mut out.iter_mut().map(|p| &mut p[..]).collect::<Vec<_>>(),
        )
    };
    assert_eq!(run(&[b, b]), Err(ObjectRenderError::DuplicateObject));
    assert_eq!(
        run(&vec![b; MAX_RENDER_OBJECTS + 1]),
        Err(ObjectRenderError::Capacity)
    );
    assert_eq!(
        run(&[ObjectBlock {
            smoothing: f32::NAN,
            ..b
        }]),
        Err(ObjectRenderError::InvalidSmoothing)
    );
    assert_eq!(
        run(&[ObjectBlock {
            gain: f32::INFINITY,
            ..b
        }]),
        Err(ObjectRenderError::InvalidGain)
    );
    assert_eq!(
        run(&[ObjectBlock {
            samples: &[f32::NAN],
            ..b
        }]),
        Err(ObjectRenderError::InvalidSamples)
    );
}

#[test]
fn sdk_millidegree_quantization_is_symmetric_and_rounds_ties_away() {
    let r = ObjectRenderer::new(OutputLayout::Surround514);
    for az in [-31., 31.] {
        let a = r.point_gains(point(az + 0.0001, 20.0001)).unwrap();
        let b = r.point_gains(point(az, 20.)).unwrap();
        assert_eq!(a, b);
    }
    for sign in [-1., 1.] {
        assert_eq!(
            r.point_gains(point(sign * 0.0005, 10.)).unwrap(),
            r.point_gains(point(sign * 0.001, 10.)).unwrap()
        );
    }
}

#[test]
fn capacity_boundary_replaces_entire_active_set_without_history_leaks() {
    let mut r = ObjectRenderer::new(OutputLayout::Stereo);
    let samples = [1.];
    let points = [point(-30., 0.)];
    let mut objects: Vec<_> = (0..MAX_RENDER_OBJECTS)
        .map(|id| block(id as u32, &samples, &points, 0.5))
        .collect();
    let a = render(&mut r, &objects, 1);
    assert_eq!(a[0], [112.]);
    for object in &mut objects {
        object.id += MAX_RENDER_OBJECTS as u32;
    }
    assert_eq!(a, render(&mut r, &objects, 1));
    assert_eq!(render(&mut r, &objects, 1)[0], [168.]);
}
