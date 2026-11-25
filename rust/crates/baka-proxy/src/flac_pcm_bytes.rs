//! Exact WAV byte ranges from left-aligned decoder samples.
//! The caller validates bit depth and packet bounds before publication.
pub(super) fn range(samples: &[i32], bits: u16, start: usize, end: usize) -> Vec<u8> {
    match bits {
        8 => pack::<1>(samples, start, end),
        16 => pack::<2>(samples, start, end),
        24 => pack::<3>(samples, start, end),
        32 => pack::<4>(samples, start, end),
        _ => unreachable!("validated FLAC PCM bit depth"),
    }
}

fn sample_bytes<const N: usize>(sample: i32) -> [u8; N] {
    let mut bytes = [0; N];
    bytes.copy_from_slice(&sample.to_le_bytes()[4 - N..]);
    if N == 1 {
        bytes[0] ^= 0x80; // WAV PCM8 is unsigned.
    }
    bytes
}

fn pack<const N: usize>(samples: &[i32], start: usize, end: usize) -> Vec<u8> {
    debug_assert!(start <= end && end <= samples.len() * N);
    let mut output = Vec::with_capacity(end - start);
    if start == end {
        return output;
    }
    let mut first = start / N;
    let last = end / N;
    if first == last {
        output.extend_from_slice(&sample_bytes::<N>(samples[first])[start % N..end % N]);
        return output;
    }
    if !start.is_multiple_of(N) {
        output.extend_from_slice(&sample_bytes::<N>(samples[first])[start % N..]);
        first += 1;
    }
    for &sample in &samples[first..last] {
        output.extend_from_slice(&sample_bytes::<N>(sample));
    }
    if !end.is_multiple_of(N) {
        output.extend_from_slice(&sample_bytes::<N>(samples[last])[..end % N]);
    }
    output
}

#[cfg(test)]
mod tests {
    use super::*;

    fn original(samples: &[i32], bits: u16, start: usize, end: usize) -> Vec<u8> {
        let mut pcm = Vec::with_capacity(samples.len() * usize::from(bits / 8));
        for sample in samples {
            let bytes = sample.to_le_bytes();
            if bits == 8 {
                pcm.push(bytes[3] ^ 0x80);
            } else {
                pcm.extend_from_slice(&bytes[4 - usize::from(bits / 8)..]);
            }
        }
        pcm[start..end].to_vec()
    }

    #[test]
    fn every_short_unaligned_range_matches_original_for_all_integer_depths() {
        let samples = [
            i32::MIN,
            i32::MAX,
            -1,
            0,
            1,
            0x12345678,
            -0x12345678,
            0x7fff,
            -0x8000,
        ];
        for bits in [8, 16, 24, 32] {
            let len = samples.len() * usize::from(bits / 8);
            for start in 0..=len {
                for end in start..=len {
                    assert_eq!(
                        range(&samples, bits, start, end),
                        original(&samples, bits, start, end),
                        "bits={bits} range={start}..{end}"
                    );
                }
            }
        }
    }

    #[test]
    fn large_packet_ranges_preserve_byte_order_and_partial_sample_edges() {
        let samples: Vec<_> = (0i32..16384 * 8).map(|i| i.wrapping_mul(76543)).collect();
        for bits in [8, 16, 24, 32] {
            let len = samples.len() * usize::from(bits / 8);
            for (start, end) in [
                (0, len),
                (1, len - 1),
                (len - 19, len),
                (len / 2 + 1, len / 2 + 18),
            ] {
                assert_eq!(
                    range(&samples, bits, start, end),
                    original(&samples, bits, start, end)
                );
            }
        }
    }

    #[test]
    #[ignore = "manual optimized host timing, not device decode throughput"]
    fn packing_measurement() {
        use std::{hint::black_box, time::Instant};
        let samples: Vec<_> = (0i32..16384 * 2).map(|i| i.wrapping_mul(76543)).collect();
        for bits in [8, 16, 24, 32] {
            let len = samples.len() * usize::from(bits / 8);
            for (name, start, end) in [("full", 0, len), ("tail17", len - 17, len)] {
                let expected = original(&samples, bits, start, end);
                let measure = |operation: fn(&[i32], u16, usize, usize) -> Vec<u8>| {
                    let watch = Instant::now();
                    for _ in 0..200 {
                        let bytes = operation(
                            black_box(&samples),
                            black_box(bits),
                            black_box(start),
                            black_box(end),
                        );
                        black_box(bytes);
                    }
                    watch.elapsed().as_micros()
                };
                assert_eq!(range(&samples, bits, start, end), expected);
                let mut before = Vec::new();
                let mut after = Vec::new();
                for round in 0..10 {
                    let (a, b) = if round % 2 == 0 {
                        (measure(original), measure(range))
                    } else {
                        let b = measure(range);
                        (measure(original), b)
                    };
                    if round >= 3 {
                        before.push(a);
                        after.push(b);
                    }
                }
                before.sort();
                after.sort();
                println!(
                    "PCM{bits} {name}: original={} us direct={} us (200 packets)",
                    before[3], after[3]
                );
            }
        }
    }
}
