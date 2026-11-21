use super::*;

fn profile() -> ResampleProfile {
    ResampleProfile::new([[0.125, 0.625, 0.375], [0.25, 0.875, 0.5]]).unwrap()
}
fn signal(frames: usize, channels: usize) -> Vec<f32> {
    (0..frames * channels)
        .map(|i| ((i * 43 % 257) as f32 - 128.) / 512.)
        .collect()
}
fn down_state(p: &Downsampler) -> Vec<u32> {
    p.filters
        .iter()
        .enumerate()
        .flat_map(|(c, f)| f.iter().flat_map(|f| f.history).chain([p.odd[c]]))
        .map(f32::to_bits)
        .collect()
}
fn up_state(p: &Upsampler) -> Vec<u32> {
    p.filters
        .iter()
        .flatten()
        .flat_map(|f| f.history)
        .map(f32::to_bits)
        .collect()
}

#[test]
fn profile_bounds_and_rate_identity() {
    let mut bytes = b"BHPXRS01".to_vec();
    bytes.extend(96000u32.to_le_bytes());
    bytes.extend(48000u32.to_le_bytes());
    for v in profile().coefficients.into_iter().flatten() {
        bytes.extend(v.to_le_bytes());
    }
    assert!(ResampleProfile::from_bytes(&bytes).is_ok());
    for n in 0..PROFILE_BYTES {
        assert!(ResampleProfile::from_bytes(&bytes[..n]).is_err());
    }
    let mut extra = bytes.clone();
    extra.push(0);
    assert!(ResampleProfile::from_bytes(&extra).is_err());
    for i in [0, 8, 12] {
        let mut invalid = bytes.clone();
        invalid[i] ^= 1;
        assert!(ResampleProfile::from_bytes(&invalid).is_err());
    }
    for i in 0..6 {
        for invalid in [f32::NAN, f32::INFINITY, 1., -1., 1.1] {
            let mut b = bytes.clone();
            b[16 + i * 4..20 + i * 4].copy_from_slice(&invalid.to_le_bytes());
            assert!(ResampleProfile::from_bytes(&b).is_err());
        }
    }
    for channels in [0, 1, 13, usize::MAX] {
        assert!(Downsampler::new(profile(), channels).is_err());
        assert!(Upsampler::new(profile(), channels).is_err());
    }
}

#[test]
fn matches_independent_first_order_cascade() {
    // A different realization checks the combined third-order state equations.
    for coefficients in profile().coefficients {
        let mut actual = Allpass::default();
        let mut z = [0_f64; 3];
        for i in 0..8192 {
            let x = if i == 0 { 1. } else { 0. };
            let mut reference = x as f64;
            for (k, s) in coefficients.into_iter().zip(&mut z) {
                let next = k as f64 * reference + *s;
                *s = reference - k as f64 * next;
                reference = next;
            }
            assert!((actual.step(x, coefficients) as f64 - reference).abs() < 0.000001);
        }
    }
}

#[test]
fn segmentation_clone_reset_and_channel_isolation() {
    for channels in [2, 6, 8, 10, 12] {
        let input = signal(512, channels);
        let mut a = Downsampler::new(profile(), channels).unwrap();
        let mut b = a.clone();
        let mut full = vec![123.; 256 * channels + 3];
        a.process_into(&input, &mut full).unwrap();
        let mut split = vec![0.; 256 * channels];
        for (x, y) in input
            .chunks(14 * channels)
            .zip(split.chunks_mut(7 * channels))
        {
            b.process_into(x, y).unwrap();
        }
        assert_eq!(full[..split.len()], split);
        assert_eq!(full[split.len()..], [123.; 3]);
        assert_eq!(down_state(&a), down_state(&b));
        let mut cloned = a.clone();
        a.process_into(&input, &mut full).unwrap();
        cloned.process_into(&input, &mut split).unwrap();
        assert_eq!(full[..split.len()], split);
        a.reset();
        b.reset();
        assert_eq!(
            down_state(&a),
            down_state(&Downsampler::new(profile(), channels).unwrap())
        );
        let mut u = Upsampler::new(profile(), channels).unwrap();
        let mut v = u.clone();
        let mut full = vec![123.; 512 * channels + 3];
        let mut split = vec![0.; 512 * channels];
        u.process_into(&input[..256 * channels], &mut full).unwrap();
        for (x, y) in input[..256 * channels]
            .chunks(7 * channels)
            .zip(split.chunks_mut(14 * channels))
        {
            v.process_into(x, y).unwrap();
        }
        assert_eq!(full[..split.len()], split);
        assert_eq!(full[split.len()..], [123.; 3]);
        assert_eq!(up_state(&u), up_state(&v));
        let mut cloned = u.clone();
        u.process_into(&input[..256 * channels], &mut full).unwrap();
        cloned
            .process_into(&input[..256 * channels], &mut split)
            .unwrap();
        assert_eq!(full[..split.len()], split);
        u.reset();
        assert_eq!(
            up_state(&u),
            up_state(&Upsampler::new(profile(), channels).unwrap())
        );
        let mut isolated = vec![0.; 512 * channels];
        isolated[channels - 1] = 1.;
        a.process_into(&isolated, &mut full).unwrap();
        for frame in full[..256 * channels].chunks_exact(channels) {
            assert!(frame[..channels - 1].iter().all(|&v| v == 0.));
        }
    }
}

#[test]
fn invalid_calls_preserve_output_and_history() {
    let mut d = Downsampler::new(profile(), 2).unwrap();
    let mut u = Upsampler::new(profile(), 2).unwrap();
    d.process_into(&signal(8, 2), &mut [0.; 8]).unwrap();
    u.process_into(&signal(8, 2), &mut [0.; 32]).unwrap();
    let before_d = down_state(&d);
    let before_u = up_state(&u);
    for invalid in [
        vec![],
        vec![0.],
        vec![0.; 1026],
        vec![f32::NAN; 4],
        vec![17.; 4],
    ] {
        let mut out = vec![123.; 4096];
        assert_eq!(d.process_into(&invalid, &mut out), Err(Error::Samples));
        assert_eq!(u.process_into(&invalid, &mut out), Err(Error::Samples));
        assert!(out.iter().all(|&v| v == 123.));
    }
    assert_eq!(d.process_into(&[0.; 6], &mut [0.; 20]), Err(Error::Samples));
    assert_eq!(
        u.process_into(&[0.; 514], &mut [0.; 2048]),
        Err(Error::Samples)
    );
    let mut out = [123.];
    assert_eq!(d.process_into(&[0.; 4], &mut out), Err(Error::Buffer));
    assert_eq!(u.process_into(&[0.; 4], &mut out), Err(Error::Buffer));
    assert_eq!(out, [123.]);
    assert_eq!(down_state(&d), before_d);
    assert_eq!(up_state(&u), before_u);
}

#[test]
fn output_gain_clamp_and_tail() {
    let mut up = Upsampler::new(profile(), 2).unwrap();
    let mut output = [0.; 1024];
    for _ in 0..16 {
        up.process_into(&[4.; 512], &mut output).unwrap();
    }
    assert!(output.iter().all(|&v| v == 1.));
    for _ in 0..16 {
        up.process_into(&[-4.; 512], &mut output).unwrap();
    }
    assert!(output.iter().all(|&v| v == -1.));
    up.process_into(&[0.; 512], &mut output).unwrap();
    assert!(output.iter().any(|&v| v != 0.));
    for _ in 0..16 {
        up.process_into(&[0.; 512], &mut output).unwrap();
    }
    assert!(output.iter().all(|v| v.abs() < 1e-10));
    let mut down = Downsampler::new(profile(), 2).unwrap();
    for _ in 0..16 {
        down.process_into(&[1.; 1024], &mut output).unwrap();
    }
    assert!(output[..512].iter().all(|v| (v - 0.5).abs() < 1e-6));
}

#[test]
fn private_sdk_sampler_history() {
    let Ok(base) = std::env::var("BAKA_HPX_RESAMPLE_TRACE") else {
        return;
    };
    for down in [true, false] {
        let bytes = std::fs::read(format!("{base}.{}", if down { "down" } else { "up" })).unwrap();
        assert!(bytes.len().is_multiple_of(4) && !bytes.is_empty());
        let words: Vec<_> = bytes
            .as_chunks::<4>()
            .0
            .iter()
            .map(|b| u32::from_le_bytes(*b))
            .collect();
        let mut pos = 0;
        let mut d = None;
        let mut u = None;
        let mut count = 0;
        while pos < words.len() {
            let ch = words[pos] as usize;
            let n = words[pos + 1] as usize;
            pos += 2;
            assert!((2..=12).contains(&ch) && (2..=512).contains(&n) && n.is_multiple_of(2));
            let k = std::array::from_fn(|b| {
                std::array::from_fn(|i| f32::from_bits(words[pos + b * 3 + i]))
            });
            pos += 6;
            let p = ResampleProfile::new(k).unwrap();
            let d = d.get_or_insert_with(|| Downsampler::new(p.clone(), ch).unwrap());
            let u = u.get_or_insert_with(|| Upsampler::new(p, ch).unwrap());
            assert_eq!(d.channels(), ch);
            assert_eq!(u.channels(), ch);
            assert_eq!(d.profile.coefficients, k);
            assert_eq!(u.profile.coefficients, k);
            let state = if down { down_state(d) } else { up_state(u) };
            assert_eq!(state, words[pos..pos + state.len()], "before {count}");
            pos += state.len();
            let len = if down { n * ch } else { n / 2 * ch };
            let input: Vec<_> = words[pos..pos + len]
                .iter()
                .map(|&v| f32::from_bits(v))
                .collect();
            pos += len;
            let len = if down { n / 2 * ch } else { n * ch };
            let mut output = vec![0.; len];
            let mut split = vec![0.; len];
            let chunk = [1, 7, 255][count % 3];
            if down {
                let mut cloned = d.clone();
                for (x, y) in input
                    .chunks(chunk * 2 * ch)
                    .zip(split.chunks_mut(chunk * ch))
                {
                    cloned.process_into(x, y).unwrap();
                }
                d.process_into(&input, &mut output).unwrap();
                assert_eq!(down_state(d), down_state(&cloned));
            } else {
                let mut cloned = u.clone();
                for (x, y) in input
                    .chunks(chunk * ch)
                    .zip(split.chunks_mut(chunk * 2 * ch))
                {
                    cloned.process_into(x, y).unwrap();
                }
                u.process_into(&input, &mut output).unwrap();
                assert_eq!(up_state(u), up_state(&cloned));
            }
            assert_eq!(
                output.iter().map(|v| v.to_bits()).collect::<Vec<_>>(),
                split.iter().map(|v| v.to_bits()).collect::<Vec<_>>()
            );
            assert_eq!(
                output.iter().map(|v| v.to_bits()).collect::<Vec<_>>(),
                words[pos..pos + len],
                "PCM {count}"
            );
            pos += len;
            let state = if down { down_state(d) } else { up_state(u) };
            assert_eq!(state, words[pos..pos + state.len()], "after {count}");
            pos += state.len();
            count += 1;
        }
        assert!(count > 0);
        assert_eq!(pos, words.len());
    }
}
