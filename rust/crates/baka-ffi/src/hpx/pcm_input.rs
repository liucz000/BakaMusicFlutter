//! PCM conversion dispatches once per buffer, preserving sample arithmetic.
pub(crate) fn sample_bytes(encoding: i32) -> Option<usize> {
    match encoding {
        3 => Some(1),
        2 | 0x10000000 => Some(2),
        21 | 0x50000000 => Some(3),
        4 | 22 | 0x60000000 | 0x71000000 => Some(4),
        _ => None,
    }
}

// Caller validates whole frames and destination capacity before conversion.
pub(super) fn normalize(
    input: &[u8],
    output: &mut [f32],
    channels: usize,
    encoding: i32,
) -> Result<(), String> {
    match encoding {
        3 => convert::<1>(input, output, channels, |b| (f32::from(b[0]) - 128.) / 128.),
        2 => convert::<2>(input, output, channels, |b| {
            f32::from(i16::from_le_bytes(b)) / 32768.
        }),
        0x10000000 => convert::<2>(input, output, channels, |b| {
            f32::from(i16::from_be_bytes(b)) / 32768.
        }),
        21 => convert::<3>(input, output, channels, |b| {
            i32::from_le_bytes([0, b[0], b[1], b[2]]) as f32 / 2147483648.
        }),
        0x50000000 => convert::<3>(input, output, channels, |b| {
            i32::from_be_bytes([b[0], b[1], b[2], 0]) as f32 / 2147483648.
        }),
        22 => convert::<4>(input, output, channels, |b| {
            i32::from_le_bytes(b) as f32 / 2147483648.
        }),
        0x60000000 => convert::<4>(input, output, channels, |b| {
            i32::from_be_bytes(b) as f32 / 2147483648.
        }),
        4 => convert::<4>(input, output, channels, f32::from_le_bytes),
        0x71000000 => convert::<4>(input, output, channels, f32::from_be_bytes),
        _ => Err("hpx_unsupported_encoding".into()),
    }
}

fn convert<const N: usize>(
    input: &[u8],
    output: &mut [f32],
    channels: usize,
    decode: impl Fn([u8; N]) -> f32,
) -> Result<(), String> {
    let samples = input.as_chunks::<N>().0;
    if channels == 1 {
        for (&bytes, pair) in samples.iter().zip(output.chunks_exact_mut(2)) {
            let value = decode(bytes);
            validate(value)?;
            pair.fill(value);
        }
    } else {
        for (&bytes, dst) in samples.iter().zip(output) {
            let value = decode(bytes);
            validate(value)?;
            *dst = value;
        }
    }
    Ok(())
}

fn validate(value: f32) -> Result<(), String> {
    if !value.is_finite() || value.abs() > 8192. {
        Err("hpx_invalid_samples".into())
    } else {
        Ok(())
    }
}

#[cfg(test)]
pub(super) fn sample(b: &[u8], encoding: i32) -> f32 {
    match encoding {
        3 => (f32::from(b[0]) - 128.) / 128.,
        2 => f32::from(i16::from_le_bytes(b.try_into().unwrap())) / 32768.,
        0x10000000 => f32::from(i16::from_be_bytes(b.try_into().unwrap())) / 32768.,
        21 => i32::from_le_bytes([0, b[0], b[1], b[2]]) as f32 / 2147483648.,
        0x50000000 => i32::from_be_bytes([b[0], b[1], b[2], 0]) as f32 / 2147483648.,
        22 => i32::from_le_bytes(b.try_into().unwrap()) as f32 / 2147483648.,
        0x60000000 => i32::from_be_bytes(b.try_into().unwrap()) as f32 / 2147483648.,
        4 => f32::from_le_bytes(b.try_into().unwrap()),
        0x71000000 => f32::from_be_bytes(b.try_into().unwrap()),
        _ => unreachable!(),
    }
}

#[cfg(test)]
#[path = "pcm_input_tests.rs"]
mod tests;
