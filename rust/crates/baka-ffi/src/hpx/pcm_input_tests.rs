use super::*;

// Frozen original normalization, including validation and mono duplication.
fn original(
    input: &[u8],
    output: &mut [f32],
    channels: usize,
    encoding: i32,
) -> Result<(), String> {
    let bytes = sample_bytes(encoding).unwrap();
    for (frame, values) in input
        .chunks_exact(bytes * channels)
        .zip(output.chunks_exact_mut(channels.max(2)))
    {
        for (i, dst) in values.iter_mut().enumerate() {
            let src = if channels == 1 {
                &frame[..bytes]
            } else {
                &frame[i * bytes..(i + 1) * bytes]
            };
            *dst = sample(src, encoding);
            if !dst.is_finite() || dst.abs() > 8192. {
                return Err("hpx_invalid_samples".into());
            }
        }
    }
    Ok(())
}

const ENCODINGS: [i32; 9] = [
    3, 2, 0x10000000, 21, 0x50000000, 22, 0x60000000, 4, 0x71000000,
];

#[test]
fn conversion_matches_original_bits_for_all_encodings_and_layouts() {
    for encoding in ENCODINGS {
        for channels in [1, 2, 6, 8, 10] {
            for frames in [1, 37, 1024] {
                let len = frames * channels * sample_bytes(encoding).unwrap();
                let input: Vec<_> = (0..len).map(|i| ((i * 73 + 19) % 256) as u8).collect();
                let mut expected = vec![123.; frames * channels.max(2) + 16];
                let mut actual = expected.clone();
                let before = original(&input, &mut expected, channels, encoding);
                let after = normalize(&input, &mut actual, channels, encoding);
                assert_eq!(before, after, "encoding={encoding} channels={channels}");
                if before.is_ok() {
                    assert!(
                        expected
                            .iter()
                            .zip(&actual)
                            .all(|(a, b)| a.to_bits() == b.to_bits())
                    );
                }
                assert_eq!(&actual[frames * channels.max(2)..], &[123.; 16]);
            }
        }
    }
}

#[test]
fn float_boundaries_signed_zero_subnormals_and_rejected_values() {
    for encoding in [4, 0x71000000] {
        for channels in [1, 2, 10] {
            for value in [
                0.,
                -0.,
                f32::from_bits(1),
                -1.,
                1.,
                -8192.,
                8192.,
                8192.01,
                f32::NAN,
                f32::INFINITY,
                f32::NEG_INFINITY,
            ] {
                let bytes = if encoding == 4 {
                    value.to_le_bytes()
                } else {
                    value.to_be_bytes()
                };
                let input = bytes.repeat(channels * 37);
                let mut expected = vec![0.; channels.max(2) * 37];
                let mut actual = expected.clone();
                let before = original(&input, &mut expected, channels, encoding);
                assert_eq!(before, normalize(&input, &mut actual, channels, encoding));
                if before.is_ok() {
                    assert!(
                        expected
                            .iter()
                            .zip(&actual)
                            .all(|(a, b)| a.to_bits() == b.to_bits())
                    );
                }
            }
        }
    }
}

#[test]
#[ignore = "manual optimized host timing; not a device benchmark"]
fn normalization_measurement() {
    use std::{hint::black_box, time::Instant};
    for encoding in [2, 21, 4] {
        for channels in [1, 2, 10] {
            let bytes = sample_bytes(encoding).unwrap();
            let input: Vec<_> = if encoding == 4 {
                (0..1024 * channels)
                    .flat_map(|i| (i as f32 / 32768.).to_le_bytes())
                    .collect()
            } else {
                (0..1024 * channels * bytes).map(|i| i as u8).collect()
            };
            let mut output = vec![0.; 1024 * channels.max(2)];
            let mut measure = |optimized| {
                let watch = Instant::now();
                for _ in 0..1000 {
                    if optimized {
                        normalize(
                            black_box(&input),
                            black_box(&mut output),
                            black_box(channels),
                            black_box(encoding),
                        )
                        .unwrap();
                    } else {
                        original(
                            black_box(&input),
                            black_box(&mut output),
                            black_box(channels),
                            black_box(encoding),
                        )
                        .unwrap();
                    }
                    black_box(&output);
                }
                watch.elapsed().as_micros()
            };
            let mut before = Vec::new();
            let mut after = Vec::new();
            for round in 0..10 {
                let (a, b) = if round % 2 == 0 {
                    (measure(false), measure(true))
                } else {
                    let b = measure(true);
                    (measure(false), b)
                };
                if round >= 3 {
                    before.push(a);
                    after.push(b);
                }
            }
            before.sort();
            after.sort();
            println!(
                "PCM {encoding:#x} ch={channels}: original={} us optimized={} us (1000 x 1024 frames)",
                before[3], after[3]
            );
        }
    }
}
