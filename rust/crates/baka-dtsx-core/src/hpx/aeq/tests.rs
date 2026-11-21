use super::*;
#[test]
fn explicit_rate_is_retained_and_unsupported_rates_are_rejected() {
    let build =
        |rate| AeqProfile::with_sample_rate([vec![], vec![]], [true; 2], [[1.; 4]; 2], false, rate);
    assert_eq!(
        AeqProcessor::new(build(44100).unwrap()).sample_rate(),
        44100
    );
    assert_eq!(build(48000).unwrap().sample_rate(), 48000);
    for rate in [0, 32000, 88200, 96000] {
        assert!(build(rate).is_err());
    }
}
#[test]
fn independent_difference_equation_and_state_lifecycle() {
    let c = [-0.5, 0.125, 0.75, 0.2, -0.1];
    let profile = AeqProfile::new(
        [vec![c], vec![c]],
        [true, true],
        [[0.5, 0.75, 0.8, 1.]; 2],
        false,
    )
    .unwrap();
    let mut p = AeqProcessor::new(profile);
    let mut reference = [[0_f64; 4]; 2];
    let mut input: Vec<f32> = (0..2048)
        .map(|i| ((i * 13 % 67) as f32 - 33.) / 50.)
        .collect();
    let original = input.clone();
    p.process_in_place(&mut input).unwrap();
    for (src, dst) in original
        .as_chunks::<2>()
        .0
        .iter()
        .zip(input.as_chunks::<2>().0.iter())
    {
        for e in 0..2 {
            let x = f64::from(src[e]) * 0.5;
            let s = &mut reference[e];
            let y = f64::from(c[2]) * x + f64::from(c[3]) * s[0] + f64::from(c[4]) * s[1]
                - f64::from(c[0]) * s[2]
                - f64::from(c[1]) * s[3];
            *s = [x, s[0], y, s[2]];
            assert!((f64::from(dst[e]) - y * 0.75 * 0.8).abs() < 2e-7);
        }
    }
    let mut clone = p.clone();
    let mut bad = vec![0.; 2048];
    bad[2000] = f32::INFINITY;
    assert!(p.process_in_place(&mut bad).is_err());
    let mut a = vec![0.; 2048];
    let mut b = a.clone();
    p.process_in_place(&mut a).unwrap();
    clone.process_in_place(&mut b).unwrap();
    assert_eq!(a, b);
    p.reset();
    let mut replay = original;
    p.process_in_place(&mut replay).unwrap();
    assert_eq!(replay, input);
}
#[test]
fn asymmetric_enable_and_invalid_profiles() {
    let c = [0., 0., 1., 0., 0.];
    assert!(AeqProfile::new([vec![c; 13], vec![c; 13]], [true; 2], [[1.; 4]; 2], false).is_err());
    assert!(AeqProfile::new([vec![c], vec![]], [true; 2], [[1.; 4]; 2], false).is_err());
    let mut p = AeqProcessor::new(
        AeqProfile::new(
            [vec![c], vec![c]],
            [false, true],
            [[0.5, 0.5, 0.5, 0.25], [0.5, 0.5, 0.5, 0.25]],
            false,
        )
        .unwrap(),
    );
    let mut x = [1.; 14];
    p.process_in_place(&mut x).unwrap();
    for pair in x.as_chunks::<2>().0.iter() {
        assert_eq!(*pair, [0.25, 0.125]);
    }
}
