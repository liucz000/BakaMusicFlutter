use super::*;

#[test]
fn declared_rate_controls_delay_conversion_and_legacy_constructor_stays_48k() {
    let build = |rate| {
        ReverbProfile::with_sample_rate(
            0.,
            1.,
            [[0., 0., 0.5, 0., 0.]; 9],
            [0.2; 4],
            [7, 11, 19, 37],
            rate,
        )
    };
    let a = build(44100).unwrap();
    let b = build(48000).unwrap();
    assert_eq!(a.sample_rate(), 44100);
    assert_eq!(a.output_delay, 37);
    assert_eq!(b.sample_rate(), 48000);
    assert_eq!(b.output_delay, 41);
    assert_eq!(
        ReverbProfile::new(
            0.,
            1.,
            [[0., 0., 0.5, 0., 0.]; 9],
            [0.2; 4],
            [7, 11, 19, 37]
        )
        .unwrap()
        .sample_rate(),
        48000
    );
    for rate in [0, 32000, 88200, 96000] {
        assert!(build(rate).is_err());
    }
}

fn profile(early: bool) -> ReverbProfile {
    let mut filters = [[0.0, 0.0, 1.0, 0.0, 0.0]; 9];
    filters[0] = [-0.2, 0.05, 0.7, 0.1, 0.02];
    filters[1] = [-0.3, 0.01, 0.8, -0.2, 0.01];
    filters[2] = [0.1, 0.04, 0.7, 0.1, 0.05];
    for (i, f) in filters[3..7].iter_mut().enumerate() {
        *f = [-0.25, 0.01, 0.4 + i as f32 * 0.02, 0.02, 0.01];
    }
    filters[7] = [-0.15, 0.04, 0.5, 0.2, 0.1];
    filters[8] = [-0.1, 0.03, 0.6, 0.1, 0.02];
    ReverbProfile::new(
        -3.0,
        if early { 0.25 } else { 2.0 },
        filters,
        [0.7, 0.8, 0.6, 0.9],
        [31, 47, 59, 71],
    )
    .unwrap()
}
fn input(n: usize) -> Vec<f32> {
    let mut seed = 491_u32;
    (0..n * 2)
        .map(|i| {
            seed ^= seed << 13;
            seed ^= seed >> 17;
            seed ^= seed << 5;
            if i < 6000 {
                (seed as i32 as f32 / i32::MAX as f32) * 0.15
            } else {
                0.0
            }
        })
        .collect()
}
fn process(r: &mut RoomReverb, samples: &[f32], block: usize) -> Vec<f32> {
    let mut out = vec![0.0; samples.len()];
    for (x, y) in samples.chunks(block * 2).zip(out.chunks_mut(block * 2)) {
        r.process_into(x, y).unwrap();
    }
    out
}

// Independent f64 difference equations with shift registers, no production
// ring, biquad, Hadamard helper or block routines. All coefficients synthetic.
fn reference(p: &ReverbProfile, input: &[f32]) -> Vec<f64> {
    fn filter(x: f64, c: [f32; 5], h: &mut [f64; 4]) -> f64 {
        let c = c.map(f64::from);
        let y = c[2] * x + c[3] * h[0] + c[4] * h[1] - c[0] * h[2] - c[1] * h[3];
        *h = [x, h[0], y, h[2]];
        y
    }
    fn delay(x: f64, history: &mut [f64]) -> f64 {
        let y = history[history.len() - 1];
        history.rotate_right(1);
        history[0] = x;
        y
    }
    let matrix = [
        [1.0, 1.0, 1.0, 1.0],
        [1.0, -1.0, 1.0, -1.0],
        [1.0, 1.0, -1.0, -1.0],
        [1.0, -1.0, -1.0, 1.0],
    ];
    let mix = [[0.5, 0.5, -0.5, 0.5], [0.5, -0.5, 0.5, 0.5]];
    let mut histories = [[0.0; 4]; 11];
    let mut allpass = [7, 11, 19, 37].map(|n| vec![0.0; n]);
    let mut lines = p.delays.map(|n| vec![0.0; n]);
    let mut output_delay = [vec![0.0; p.output_delay], vec![0.0; p.output_delay]];
    let mut feedback = [0.0; 4];
    let mut result = Vec::new();
    for frame in input.as_chunks::<2>().0.iter() {
        let mut shaped = [0.0; 2];
        for ear in 0..2 {
            let a = filter(
                f64::from(frame[ear]) * f64::from(p.gain),
                p.filters[1],
                &mut histories[ear],
            );
            shaped[ear] = filter(a, p.filters[0], &mut histories[2 + ear]);
        }
        let mut early = [0.0; 4];
        for i in 0..4 {
            let fb: f64 = (0..4).map(|j| matrix[i][j] * feedback[j] * 0.5).sum();
            let decor: f64 = (0..4)
                .map(|j| matrix[i][j] * allpass[j][allpass[j].len() - 1] * 0.5)
                .sum();
            let x = mix[0][i] * shaped[0] + mix[1][i] * shaped[1] + fb;
            let v = x + f64::from(0.62_f32) * decor;
            early[i] = decor - f64::from(0.62_f32) * v;
        }
        // Update all decorrelator rings together, after reading all four.
        let mut writes = [0.0; 4];
        for i in 0..4 {
            let fb: f64 = (0..4).map(|j| matrix[i][j] * feedback[j] * 0.5).sum();
            let decor: f64 = (0..4)
                .map(|j| matrix[i][j] * allpass[j][allpass[j].len() - 1] * 0.5)
                .sum();
            writes[i] = f64::from(p.attenuation[i])
                * (mix[0][i] * shaped[0]
                    + mix[1][i] * shaped[1]
                    + fb
                    + f64::from(0.62_f32) * decor);
        }
        for i in 0..4 {
            delay(writes[i], &mut allpass[i]);
            let absorbed = filter(early[i], p.filters[3 + i], &mut histories[4 + i]);
            feedback[i] = delay(absorbed, &mut lines[i]);
        }
        let source = if p.early { early } else { feedback };
        let mut wet = [0.0; 2];
        for ear in 0..2 {
            let sum = (0..4).map(|i| source[i] * mix[ear][i]).sum();
            let y = filter(sum, p.filters[7 + ear], &mut histories[8 + ear]);
            wet[ear] = delay(y, &mut output_delay[ear]);
        }
        let side = filter(wet[0] - wet[1], p.filters[2], &mut histories[10]);
        result.extend([
            (wet[0] + wet[1] + side) * 0.5,
            (wet[0] + wet[1] - side) * 0.5,
        ]);
    }
    result
}

#[test]
fn independent_recursive_reference_and_chunking() {
    let x = input(12003);
    for early in [false, true] {
        let p = profile(early);
        let expected = reference(&p, &x);
        for block in [1, 7, 256, 1024] {
            let out = process(&mut RoomReverb::new(p.clone()), &x, block);
            let max = out
                .iter()
                .zip(&expected)
                .map(|(&a, &b)| (f64::from(a) - b).abs())
                .fold(0.0, f64::max);
            assert!(max < 2e-7, "{early} {block} {max}");
            assert!(
                out[8000..].iter().any(|&s| s != 0.0),
                "tail must survive input silence"
            );
        }
    }
}

#[test]
fn clone_reset_and_error_atomicity() {
    let p = profile(false);
    let mut r = RoomReverb::new(p.clone());
    let x = input(10013);
    process(&mut r, &x[..3334], 17);
    let checkpoint = r.clone();
    let mut untouched = [123.0; 8];
    for bad in [
        &[f32::NAN, 0.0][..],
        &[0.0, f32::INFINITY],
        &[16.01, 0.0],
        &[0.0],
        &[],
    ] {
        assert_eq!(r.process_into(bad, &mut untouched), Err(Error::Samples));
        assert_eq!(untouched, [123.0; 8]);
    }
    assert_eq!(r.process_into(&[0.0, 0.0], &mut []), Err(Error::Buffer));
    assert_eq!(
        process(&mut r, &x[3334..], 7),
        process(&mut checkpoint.clone(), &x[3334..], 7)
    );
    r.reset();
    assert_eq!(
        process(&mut r, &x, 256),
        process(&mut RoomReverb::new(p), &x, 256)
    );
    let mut suffix = [123.0; 8];
    r.process_into(&[0.0, 0.0], &mut suffix).unwrap();
    assert_eq!(&suffix[2..], &[123.0; 6]);
}

#[test]
fn reject_unstable_or_amplifying_models_and_delay_edges() {
    let p = profile(false);
    for f in [
        [-2.0, 1.0, 1.0, 0.0, 0.0],
        [0.0, -1.1, 0.01, 0.0, 0.0],
        [0.0, 0.0, 1.01, 0.0, 0.0],
        [f32::NAN, 0.0, 0.0, 0.0, 0.0],
    ] {
        let mut filters = p.filters;
        filters[3] = f;
        assert!(ReverbProfile::new(0.0, 2.0, filters, p.attenuation, p.delays).is_err());
    }
    // Peak lies inside (-1,1), not at DC/Nyquist; endpoint-only tests miss it.
    assert!(!valid_filter([0.0, 0.8, 0.5, 0.0, -0.5], 0.9999));
    for (db, ms, delays) in [
        (f32::NAN, 2.0, p.delays),
        (-50.0, 2.0, p.delays),
        (0.0, 0.0, p.delays),
        (0.0, 1.0, [48; 4]),
        (0.0, 10000.0, p.delays),
        (0.0, 2.0, [0; 4]),
        (0.0, 2.0, [MAX_DELAY_FRAMES + 1; 4]),
    ] {
        assert!(ReverbProfile::new(db, ms, p.filters, p.attenuation, delays).is_err());
    }
    assert!(ReverbProfile::new(0.0, 2.0, p.filters, [1.001; 4], p.delays).is_err());
    let max = ReverbProfile::new(50.0, 77.0, p.filters, [1.0; 4], [MAX_DELAY_FRAMES; 4]).unwrap();
    let mut r = RoomReverb::new(max);
    let mut pcm = [0.0; 2048];
    for i in 0..250 {
        r.process_into(&[if i < 100 { 16.0 } else { 0.0 }; 2048], &mut pcm)
            .unwrap();
        assert!(pcm.iter().all(|v| v.is_finite()));
    }
}

#[test]
fn strict_profile_extent_rate_and_controls() {
    let p = profile(false);
    let mut bytes = b"BHPRVB01".to_vec();
    bytes.extend(48000_u32.to_le_bytes());
    bytes.extend((-3.0_f32).to_le_bytes());
    bytes.extend(2.0_f32.to_le_bytes());
    bytes.extend(400_u32.to_le_bytes());
    for f in p.filters.iter().flatten().chain(&p.attenuation) {
        bytes.extend(f.to_le_bytes());
    }
    for d in p.delays {
        bytes.extend((d as u32).to_le_bytes());
    }
    assert_eq!(bytes.len(), PROFILE_BYTES);
    assert!(ReverbProfile::from_bytes(&bytes).is_ok());
    for n in 0..PROFILE_BYTES {
        assert!(ReverbProfile::from_bytes(&bytes[..n]).is_err());
    }
    let mut extra = bytes.clone();
    extra.push(0);
    assert!(ReverbProfile::from_bytes(&extra).is_err());
    for (offset, value) in [
        (0, 0),
        (8, 32000),
        (20, 0),
        (20, 24001),
        (24, f32::NAN.to_bits()),
        (220, 0),
    ] {
        let mut invalid = bytes.clone();
        invalid[offset..offset + 4].copy_from_slice(&value.to_le_bytes());
        assert!(ReverbProfile::from_bytes(&invalid).is_err());
    }
}
