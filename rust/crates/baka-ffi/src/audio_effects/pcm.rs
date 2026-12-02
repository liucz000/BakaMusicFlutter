//! Sample conversion preserves channel count, sample order and float bit patterns.
pub(super) fn sample_bytes(encoding: i32) -> Option<usize> {
    match encoding {
        3 => Some(1),
        2 | 0x10000000 => Some(2),
        21 | 0x50000000 => Some(3),
        4 | 22 | 0x60000000 | 0x71000000 => Some(4),
        _ => None,
    }
}
pub(super) fn normalize(input: &[u8], output: &mut [f32], encoding: i32) -> Result<(), String> {
    let n = sample_bytes(encoding).ok_or("audio_effects_unsupported_encoding")?;
    if input.len() % n != 0 || output.len() != input.len() / n {
        return Err("audio_effects_invalid_samples".into());
    }
    match encoding {
        3 => convert::<1>(input, output, |b| (b[0] as f32 - 128.) / 128.),
        2 => convert::<2>(input, output, |b| i16::from_le_bytes(b) as f32 / 32768.),
        0x10000000 => convert::<2>(input, output, |b| i16::from_be_bytes(b) as f32 / 32768.),
        21 => convert::<3>(input, output, |b| {
            i32::from_le_bytes([0, b[0], b[1], b[2]]) as f32 / 2147483648.
        }),
        0x50000000 => convert::<3>(input, output, |b| {
            i32::from_be_bytes([b[0], b[1], b[2], 0]) as f32 / 2147483648.
        }),
        22 => convert::<4>(input, output, |b| {
            i32::from_le_bytes(b) as f32 / 2147483648.
        }),
        0x60000000 => convert::<4>(input, output, |b| {
            i32::from_be_bytes(b) as f32 / 2147483648.
        }),
        4 => convert::<4>(input, output, f32::from_le_bytes),
        0x71000000 => convert::<4>(input, output, f32::from_be_bytes),
        _ => unreachable!(),
    }
}
fn convert<const N: usize>(
    input: &[u8],
    output: &mut [f32],
    decode: impl Fn([u8; N]) -> f32,
) -> Result<(), String> {
    for (b, v) in input.as_chunks::<N>().0.iter().zip(output) {
        let value = decode(*b);
        if !value.is_finite() || value.abs() > 8192. {
            return Err("audio_effects_invalid_samples".into());
        }
        *v = value;
    }
    Ok(())
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn all_encodings_preserve_sample_values_and_channel_order() {
        for (e, bytes) in [
            (3, vec![0, 128, 192]),
            (2, vec![0, 128, 0, 0, 0, 64]),
            (0x10000000, vec![128, 0, 0, 0, 64, 0]),
            (21, vec![0, 0, 128, 0, 0, 0, 0, 0, 64]),
            (0x50000000, vec![128, 0, 0, 0, 0, 0, 64, 0, 0]),
            (22, vec![0, 0, 0, 128, 0, 0, 0, 0, 0, 0, 0, 64]),
            (0x60000000, vec![128, 0, 0, 0, 0, 0, 0, 0, 64, 0, 0, 0]),
        ] {
            let mut out = vec![0.; 3];
            normalize(&bytes, &mut out, e).unwrap();
            assert_eq!(out, [-1., 0., 0.5]);
        }
    }
    #[test]
    fn float_endian_conversion_preserves_signed_zero_subnormals_and_mono_length() {
        let source = [0., -0., f32::from_bits(1), -0.5];
        for e in [4, 0x71000000] {
            let raw: Vec<_> = source
                .iter()
                .flat_map(|v| {
                    if e == 4 {
                        v.to_le_bytes()
                    } else {
                        v.to_be_bytes()
                    }
                })
                .collect();
            let mut out = vec![0.; 4];
            normalize(&raw, &mut out, e).unwrap();
            assert_eq!(
                out.iter().map(|v| v.to_bits()).collect::<Vec<_>>(),
                source.iter().map(|v| v.to_bits()).collect::<Vec<_>>()
            );
        }
    }
    #[test]
    fn invalid_lengths_and_nonfinite_input_are_rejected() {
        assert!(normalize(&[0], &mut [0.], 2).is_err());
        assert!(normalize(&[0; 4], &mut [0.; 2], 4).is_err());
        for v in [f32::NAN, f32::INFINITY, 8193.] {
            assert!(normalize(&v.to_le_bytes(), &mut [0.], 4).is_err());
        }
    }
}
