use super::*;

fn signal(n: usize) -> Vec<f32> {
    let mut state = 491_u32;
    (0..n)
        .map(|_| {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            ((state >> 8) as f32 / 16777216. - 0.5) * 0.1
        })
        .collect()
}
fn run(c: &mut BrirConvolver, input: &[f32], chunk: usize) -> Vec<f32> {
    let mut result = Vec::new();
    let mut output = [0.; 2048];
    for block in input.chunks(chunk * c.input_layout().channels()) {
        let n = c.process_into(block, &mut output).unwrap();
        result.extend_from_slice(&output[..2 * n]);
    }
    c.finish();
    loop {
        let n = c.drain_into(&mut output[..chunk * 2]).unwrap();
        if n == 0 {
            break;
        }
        result.extend_from_slice(&output[..2 * n]);
    }
    result
}

#[test]
fn arbitrary_chunks_match_independent_time_domain_convolution_and_full_tail() {
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround71,
        OutputLayout::Surround514,
    ] {
        let channels = layout.channels();
        for taps in [1, 255, 256, 257, 701] {
            let ir = signal(channels * 2 * taps);
            let input = signal(583 * channels);
            let mut reference = vec![0_f64; (583 + BLOCK_FRAMES + taps - 1) * 2];
            for (frame, values) in input.chunks_exact(channels).enumerate() {
                for c in 0..channels {
                    for ear in 0..2 {
                        for t in 0..taps {
                            reference[(frame + BLOCK_FRAMES + t) * 2 + ear] +=
                                f64::from(values[c]) * f64::from(ir[(c * 2 + ear) * taps + t]);
                        }
                    }
                }
            }
            let profile = BrirProfile::new(layout, taps, &ir).unwrap();
            let mut baseline = None;
            for chunk in [1, 17, 256, 1024] {
                let actual = run(&mut BrirConvolver::new(profile.clone()), &input, chunk);
                assert_eq!(actual.len(), reference.len());
                assert!(
                    actual
                        .iter()
                        .zip(&reference)
                        .all(|(a, b)| (f64::from(*a) - b).abs() < 0.000002)
                );
                if let Some(ref previous) = baseline {
                    assert_eq!(&actual, previous);
                }
                baseline = Some(actual);
            }
        }
    }
}

#[test]
fn every_channel_including_lfe_and_heights_keeps_its_two_ear_filters() {
    let channels = 10;
    let taps = 513;
    let mut ir = vec![0.; channels * 2 * taps];
    for c in 0..channels {
        ir[c * 2 * taps + c] = 0.5;
        ir[(c * 2 + 1) * taps + 512 - c] = -0.25;
    }
    let profile = BrirProfile::new(OutputLayout::Surround514, taps, &ir).unwrap();
    for c in 0..channels {
        let mut input = vec![0.; channels];
        input[c] = 1.;
        let actual = run(&mut BrirConvolver::new(profile.clone()), &input, 17);
        for (i, &value) in actual.iter().enumerate() {
            let expected = if i == 2 * (BLOCK_FRAMES + c) {
                0.5
            } else if i == 2 * (BLOCK_FRAMES + 512 - c) + 1 {
                -0.25
            } else {
                0.
            };
            assert!((value - expected).abs() < 0.000001);
        }
    }
}

#[test]
fn invalid_input_is_atomic_and_clone_reset_isolate_partial_block_history() {
    let profile = BrirProfile::new(OutputLayout::Surround51, 700, &signal(8400)).unwrap();
    let mut decoder = BrirConvolver::new(profile.clone());
    let input = signal(6 * 313);
    let mut output = [19.; 1024];
    decoder.process_into(&input[..6 * 73], &mut output).unwrap();
    assert!(output[146..].iter().all(|v| *v == 19.));
    let checkpoint = decoder.clone();
    output.fill(19.);
    assert_eq!(
        decoder.process_into(&[f32::NAN; 6], &mut output),
        Err(Error::Samples)
    );
    assert_eq!(
        decoder.process_into(&[0.; 5], &mut output),
        Err(Error::Buffer)
    );
    assert_eq!(
        decoder.process_into(&input, &mut output[..2]),
        Err(Error::Buffer)
    );
    assert!(output.iter().all(|v| *v == 19.));
    assert_eq!(
        run(&mut decoder, &input[6 * 73..], 17),
        run(&mut checkpoint.clone(), &input[6 * 73..], 256)
    );
    decoder.reset();
    assert_eq!(
        run(&mut decoder, &input, 1),
        run(&mut BrirConvolver::new(profile), &input, 1024)
    );
}

#[test]
fn eof_empty_repeated_finish_and_reset_have_exact_boundaries() {
    let profile = BrirProfile::new(OutputLayout::Stereo, 1, &[1., 0., 0., 1.]).unwrap();
    let mut c = BrirConvolver::new(profile);
    let mut out = [17.; 600];
    c.finish();
    assert_eq!(c.drain_into(&mut out).unwrap(), 0);
    assert_eq!(c.process_into(&[0., 0.], &mut out), Err(Error::Finished));
    c.reset();
    c.process_into(&[1., -1.], &mut out).unwrap();
    c.finish();
    assert_eq!(c.drain_into(&mut out[..2]).unwrap(), 1);
    c.finish();
    assert_eq!(c.drain_into(&mut out).unwrap(), 255);
    assert_eq!(c.drain_into(&mut out).unwrap(), 0);
    assert_eq!(c.drain_into(&mut []).unwrap(), 0);
}

#[test]
fn profiles_reject_truncation_trailing_data_nonfinite_and_excess_capacity() {
    let mut bytes = b"BHPXIR01".to_vec();
    for word in [6_u32, 1, 48000] {
        bytes.extend(word.to_le_bytes());
    }
    for _ in 0..12 {
        bytes.extend(0.5_f32.to_le_bytes());
    }
    assert_eq!(
        BrirProfile::from_bytes(&bytes).unwrap().input_layout(),
        OutputLayout::Surround51
    );
    for n in 0..bytes.len() {
        assert!(BrirProfile::from_bytes(&bytes[..n]).is_err());
    }
    let mut extra = bytes.clone();
    extra.push(0);
    assert!(BrirProfile::from_bytes(&extra).is_err());
    for offset in [8, 12, 16] {
        let mut bad = bytes.clone();
        bad[offset..offset + 4].copy_from_slice(&u32::MAX.to_le_bytes());
        assert!(BrirProfile::from_bytes(&bad).is_err());
    }
    bytes[20..24].copy_from_slice(&f32::NAN.to_le_bytes());
    assert!(BrirProfile::from_bytes(&bytes).is_err());
    assert!(BrirProfile::new(OutputLayout::Stereo, MAX_IR_FRAMES + 1, &[]).is_err());
}

#[test]
fn maximum_impulse_length_keeps_last_sample_and_bounded_tail() {
    let mut ir = vec![0.; 4 * MAX_IR_FRAMES];
    ir[MAX_IR_FRAMES - 1] = 1.;
    let actual = run(
        &mut BrirConvolver::new(
            BrirProfile::new(OutputLayout::Stereo, MAX_IR_FRAMES, &ir).unwrap(),
        ),
        &[1., 0.],
        1024,
    );
    assert_eq!(actual.len(), (BLOCK_FRAMES + MAX_IR_FRAMES) * 2);
    assert!((actual[actual.len() - 2] - 1.).abs() < 0.000001);
}
