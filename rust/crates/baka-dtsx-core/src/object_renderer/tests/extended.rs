use super::*;

fn source(az: f32, el: f32, width: f32, height: f32, rotation: f32) -> ExtendedSource {
    ExtendedSource {
        azimuth: az,
        elevation: el,
        width,
        height,
        rotation,
        gain: 1.,
    }
}

fn spatial<'a>(
    id: u32,
    samples: &'a [f32],
    extended: &'a [ExtendedSource],
) -> SpatialObjectBlock<'a> {
    SpatialObjectBlock {
        id,
        samples,
        points: &[],
        extended,
        gain: 1.,
        smoothing: 0.5,
    }
}

fn render_spatial(
    r: &mut ObjectRenderer,
    objects: &[SpatialObjectBlock<'_>],
    n: usize,
) -> Vec<Vec<f32>> {
    let mut output = vec![vec![99.; n]; r.layout.channels()];
    let mut planes: Vec<_> = output.iter_mut().map(Vec::as_mut_slice).collect();
    r.render_spatial(objects, None, n, &mut planes).unwrap();
    output
}

#[test]
fn zero_extent_and_quantization_preserve_the_point_contract() {
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround514,
    ] {
        let r = ObjectRenderer::new(layout);
        for (az, el) in [(0., 0.), (-45., 45.), (179.99, -89.99)] {
            let expected = r.point_gains(point(az, el)).unwrap();
            for rotation in [-180., -0.0005, 0., 180.] {
                assert_eq!(
                    r.extended_gains(source(az, el, 0., 0., rotation)).unwrap(),
                    expected
                );
                assert_eq!(
                    r.extended_gains(source(az, el, 0.000499, 0.000499, rotation))
                        .unwrap(),
                    expected
                );
            }
        }
        let a = source(33., -22., 8., 19., -3.);
        let b = ExtendedSource {
            width: 8.0001,
            height: 19.0001,
            rotation: -3.0001,
            gain: 16.,
            ..a
        };
        assert_eq!(r.extended_gains(a).unwrap(), r.extended_gains(b).unwrap());
    }
}

#[test]
fn hemisphere_adjustment_and_full_sphere_follow_the_observed_boundaries() {
    let r = ObjectRenderer::new(OutputLayout::Surround51);
    let base = source(23., -17., 179., 32., 13.);
    let expected = r.extended_gains(base).unwrap();
    for width in [179., 179.5, 180., 181., 240., 360.] {
        assert_eq!(
            r.extended_gains(ExtendedSource { width, ..base }).unwrap(),
            expected
        );
    }
    let base = source(23., -17., 32., 179., 13.);
    let expected = r.extended_gains(base).unwrap();
    for height in [179., 179.5, 180., 181., 240., 360.] {
        assert_eq!(
            r.extended_gains(ExtendedSource { height, ..base }).unwrap(),
            expected
        );
    }
    let r = ObjectRenderer::new(OutputLayout::Stereo);
    for (az, el, rot) in [(0., 0., 0.), (179., 89., -173.), (-81., -70., 19.)] {
        let gains = r.extended_gains(source(az, el, 360., 360., rot)).unwrap();
        near(gains[0], std::f32::consts::FRAC_1_SQRT_2);
        near(gains[1], std::f32::consts::FRAC_1_SQRT_2);
        assert!(gains[2..].iter().all(|g| *g == 0.));
    }
}

#[test]
fn rotated_arcs_and_narrow_rectangles_match_synthetic_sdk_regressions() {
    let r = ObjectRenderer::new(OutputLayout::Surround51);
    let cases = [
        (
            source(0., 0., 0.001, 179., 0.),
            [
                0.537_966_1,
                0.528_448_46,
                0.654_689_97,
                0.,
                0.036_850_207,
                0.036_850_203,
            ],
        ),
        (
            source(-45., 45., 240., 0., -45.),
            [
                0.58912617,
                0.16152035,
                0.310_094_4,
                0.,
                0.590_998_4,
                0.42591527,
            ],
        ),
        (
            source(151.42131, -73.49288, 291.46426, 8.774905, 172.31532),
            [0.13387467, 0.361_618_8, 0., 0., 0.64282435, 0.66188085],
        ),
        (
            source(180., 0., 180.001, 180.001, 90.),
            [
                0.21274796,
                0.21274428,
                0.000000368,
                0.,
                0.6743446,
                0.6743424,
            ],
        ),
    ];
    for (source, expected) in cases {
        let actual = r.extended_gains(source).unwrap();
        for (&a, e) in actual.iter().zip(expected) {
            assert!((a - e).abs() <= 1e-5, "{source:?}: {a} != {e}");
        }
        assert!(actual[6..].iter().all(|g| *g == 0.));
    }
}

#[test]
fn tiny_nonzero_sources_are_not_discarded_by_the_clipping_epsilon() {
    let r = ObjectRenderer::new(OutputLayout::Surround51);
    let gains = r.extended_gains(source(0., 0., 0.001, 0.001, 30.)).unwrap();
    near(gains[4], 0.6469431);
    near(gains[5], 0.646507);
    let power: f32 = gains.iter().map(|g| g * g).sum();
    assert!((0.8..0.9).contains(&power));
    assert_eq!(
        r.extended_gains(source(0., 0., 0., 0.001, 0.)).unwrap(),
        [0.; 10]
    );
    assert_eq!(
        r.extended_gains(source(180., 0., 120., 240., 0.)).unwrap(),
        [0.; 10]
    );
    assert!(
        r.extended_gains(source(-45., 45., 0., 0.005, -45.))
            .is_err()
    );
}

#[test]
fn mixed_sources_sum_once_with_object_gain_and_preserve_the_bed_and_suffix() {
    let mut r = ObjectRenderer::new(OutputLayout::Stereo);
    let samples = [0.5, -0.5];
    let points = [PointSource {
        gain: 0.25,
        ..point(-30., 0.)
    }];
    let extended = [
        ExtendedSource {
            gain: 0.5,
            ..source(30., 0., 0., 0., 0.)
        },
        ExtendedSource {
            gain: 0.75,
            ..source(0., 0., 360., 360., 0.)
        },
    ];
    let object = SpatialObjectBlock {
        points: &points,
        gain: 2.,
        smoothing: 0.,
        ..spatial(7, &samples, &extended)
    };
    let bed = [[0.125; 2], [-0.25; 2]];
    let bed_refs = [&bed[0][..], &bed[1][..]];
    let mut output = [[9.; 5]; 2];
    let mut refs = output.each_mut().map(|p| &mut p[..]);
    r.render_spatial(&[object], Some(&bed_refs), 2, &mut refs)
        .unwrap();
    let diffuse = 0.75 * std::f32::consts::FRAC_1_SQRT_2;
    near(output[0][0], 0.125 + 0.25 + diffuse);
    near(output[0][1], 0.125 - 0.25 - diffuse);
    near(output[1][0], -0.25 + 0.5 + diffuse);
    near(output[1][1], -0.25 - 0.5 - diffuse);
    assert_eq!(&output[0][2..], &[9.; 3]);
    assert_eq!(&output[1][2..], &[9.; 3]);
}

#[test]
fn point_and_spatial_apis_share_history_through_clone_split_reset_and_removal() {
    let mut whole = ObjectRenderer::new(OutputLayout::Surround514);
    let samples: Vec<_> = (0..33).map(|i| (i as f32 - 16.) / 32.).collect();
    let p = [point(-45., 45.)];
    render(&mut whole, &[block(7, &samples[..1], &p, 0.5)], 1);
    let mut split = whole.clone();
    let sources = [source(35., 18., 90., 35., -25.)];
    let expected = render_spatial(&mut whole, &[spatial(7, &samples, &sources)], 33);
    let a = render_spatial(&mut split, &[spatial(7, &samples[..13], &sources)], 13);
    let mut checkpoint = split.clone();
    let b = render_spatial(&mut split, &[spatial(7, &samples[13..], &sources)], 20);
    assert_eq!(
        b,
        render_spatial(&mut checkpoint, &[spatial(7, &samples[13..], &sources)], 20)
    );
    for c in 0..10 {
        assert_eq!(expected[c], [a[c].as_slice(), b[c].as_slice()].concat());
    }
    let mut fresh = ObjectRenderer::new(OutputLayout::Surround514);
    split.reset();
    let reset = render_spatial(&mut split, &[spatial(7, &samples, &sources)], 33);
    assert_eq!(
        reset,
        render_spatial(&mut fresh, &[spatial(7, &samples, &sources)], 33)
    );
    render_spatial(&mut split, &[], 1);
    assert_eq!(
        reset,
        render_spatial(&mut split, &[spatial(7, &samples, &sources)], 33)
    );
}

#[test]
fn invalid_extent_or_degenerate_integral_is_atomic_after_a_valid_prefix() {
    let mut r = ObjectRenderer::new(OutputLayout::Surround51);
    let samples = [1.; 4];
    let valid = [source(23., 17., 40., 60., 10.)];
    render_spatial(&mut r, &[spatial(1, &samples, &valid)], 4);
    for bad in [
        ExtendedSource {
            width: f32::NAN,
            ..valid[0]
        },
        ExtendedSource {
            height: 360.1,
            ..valid[0]
        },
        ExtendedSource {
            rotation: -180.1,
            ..valid[0]
        },
        ExtendedSource {
            gain: f32::INFINITY,
            ..valid[0]
        },
        source(-45., 45., 0., 0.005, -45.),
    ] {
        let mut control = r.clone();
        let bad = [bad];
        let objects = [spatial(1, &samples, &valid), spatial(2, &samples, &bad)];
        let mut output = [[7.; 6]; 6];
        let mut refs = output.each_mut().map(|p| &mut p[..]);
        assert!(r.render_spatial(&objects, None, 4, &mut refs).is_err());
        assert_eq!(output, [[7.; 6]; 6]);
        assert_eq!(
            render_spatial(&mut r, &objects[..1], 4),
            render_spatial(&mut control, &objects[..1], 4)
        );
    }
}

#[test]
fn combined_source_capacity_and_repeated_rendering_reuse_state_and_geometry() {
    let mut r = ObjectRenderer::new(OutputLayout::Surround51);
    let addresses = (r.states.as_ptr(), r.targets.as_ptr());
    let samples = [0.25; 64];
    let points = [point(-30., 0.); MAX_OBJECT_POINTS - 1];
    let sources = [source(70., 30., 20., 60., 45.)];
    let good = SpatialObjectBlock {
        points: &points,
        ..spatial(1, &samples, &sources)
    };
    let mut output = [[9.; 65]; 6];
    for _ in 0..3 {
        let mut refs = output.each_mut().map(|p| &mut p[..]);
        r.render_spatial(&[good], None, 64, &mut refs).unwrap();
    }
    let previous = output;
    let too_many = [sources[0]; 2];
    let bad = SpatialObjectBlock {
        extended: &too_many,
        ..good
    };
    let mut refs = output.each_mut().map(|p| &mut p[..]);
    assert_eq!(
        r.render_spatial(&[bad], None, 64, &mut refs),
        Err(ObjectRenderError::Capacity)
    );
    assert_eq!(output, previous);
    r.reset();
    assert_eq!(addresses, (r.states.as_ptr(), r.targets.as_ptr()));
    assert!(output.iter().all(|p| p[64] == 9.));
    assert!(output[3][..64].iter().all(|s| *s == 0.));
}
