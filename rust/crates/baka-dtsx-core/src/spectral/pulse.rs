//! Unsigned pyramid enumeration followed by independent nonzero signs.
use crate::FullBandError;
use crate::bits::Bits;
use crate::fullband::uniform;
use crate::spectral_tables::{EXPONENTIAL, K_COEFFICIENTS, MAX_BITS, MAX_K};

pub(super) const LOWRES_MAX_BITS: [u16; 5] = [10, 17, 23, 29, 35];

/// C(N+K-1,K), evaluated only while constructing the read-only lookup table.
/// Each product fits u64 while the previous partial result fits u32.
const fn pyramid_value(n: usize, k: u16) -> Option<u32> {
    if n == 0 || n > 208 || k > 256 {
        return None;
    }
    let top = n + k as usize - 1;
    let count = if n - 1 < k as usize {
        n - 1
    } else {
        k as usize
    };
    let mut value = 1_u64;
    let mut i = 1;
    while i <= count {
        value = value * (top + 1 - i) as u64 / i as u64;
        if value > u32::MAX as u64 {
            return None;
        }
        i += 1;
    }
    Some(value as u32)
}

/// All representable entries for N=1..208, K=0..256. Row lengths shrink as N
/// grows; storing only the valid prefix uses 14,120 bytes rather than 213,824.
/// Values are binomial coefficients independent of per-stream state.
struct Pyramids {
    offsets: [u16; 209],
    values: [u32; 3425],
}
const fn build_pyramids() -> Pyramids {
    let mut table = Pyramids {
        offsets: [0; 209],
        values: [0; 3425],
    };
    let mut count = 0;
    let mut n = 1;
    while n <= 208 {
        table.offsets[n - 1] = count as u16;
        let mut k = 0;
        while k <= 256 {
            match pyramid_value(n, k) {
                Some(value) => {
                    table.values[count] = value;
                    count += 1;
                }
                None => break,
            }
            k += 1;
        }
        n += 1;
    }
    assert!(count == 3425);
    table.offsets[208] = count as u16;
    table
}
static PYRAMIDS: Pyramids = build_pyramids();

/// Reject oversized alphabets exactly as the direct binomial calculation did.
/// No initialization, division, allocation, or mutable cache in the hot path.
fn pyramid(n: usize, k: u16) -> Option<u32> {
    if n == 0 || n > 208 {
        return None;
    }
    let start = usize::from(PYRAMIDS.offsets[n - 1]);
    let end = usize::from(PYRAMIDS.offsets[n]);
    let index = start + usize::from(k);
    if index < end {
        Some(PYRAMIDS.values[index])
    } else {
        None
    }
}

pub(super) fn select_k(n: usize, bits: u32, remaining: u32, highres: bool) -> u16 {
    debug_assert!((2..=208).contains(&n));
    let mut bits = bits.min(remaining);
    if bits < 2 {
        return 0;
    }
    let maximum = MAX_K[n - 1].min(if highres { 256 } else { 128 });
    let maximum_bits = if !highres && n < 7 {
        u32::from(LOWRES_MAX_BITS[n - 2])
    } else if n < 6 {
        u32::from(MAX_BITS[n - 2])
    } else {
        32 + (n as u32).min(u32::from(maximum))
    };
    bits = bits.min(maximum_bits);
    let exponent = (bits << 9) / (n as u32 - 1);
    let [c0, c1] = K_COEFFICIENTS[n - 2];
    let term = u32::from(EXPONENTIAL[((exponent >> 2) & 127) as usize]) * u32::from(c1);
    let term = if exponent >= 9 * 512 {
        term << ((exponent >> 9) - 9)
    } else {
        term >> (9 - (exponent >> 9))
    };
    let mut k = ((i64::from(term) - i64::from(c0) + 256) >> 9).clamp(1, i64::from(maximum)) as u16;
    let gap = remaining - bits;
    let may_exceed = gap < 8
        && if bits >= 6 {
            gap <= (bits * 78 + 1249) >> 9
        } else {
            n >= 8 || gap <= (n as u32 - 1) / 2
        };
    if may_exceed {
        // Reserve the worst possible number of signs. This is equivalent to
        // the specification's shifting index mask, without a 32-bit shift.
        if (n as u32).min(u32::from(k)) >= remaining {
            k = (remaining - 1) as u16;
        }
        while k > 0 {
            let alphabet = pyramid(n, k).expect("K bounded by public MAX_K table");
            let index_bits = 32 - (alphabet - 1).leading_zeros();
            if index_bits + (n as u32).min(u32::from(k)) <= remaining {
                break;
            }
            k -= 1;
        }
    }
    k
}

fn unsigned_vector(mut index: u32, mut k: u16, vector: &mut [i16]) {
    let n = vector.len();
    vector.fill(0);
    for (offset, value) in vector.iter_mut().enumerate() {
        let dimensions = n - offset;
        if index == 0 || dimensions == 1 {
            *value = k as i16;
            break;
        }
        if k == 1 {
            // The one pulse walks through the remaining dimensions in index
            // order. The vector is already zeroed; skip empty coefficients.
            vector[offset + index as usize] = 1;
            break;
        }
        if dimensions == 2 {
            *value = (u32::from(k) - index) as i16;
            // The final iteration writes the remaining index.
            k = index as u16;
            index = 0;
            continue;
        }
        // Find the largest j < K with pyramid(N,j) <= index. Its group
        // has K-j-1 pulses in the first coefficient and j+1 in the rest.
        let mut low = 0_u16;
        let mut high = k;
        // The caller validated pyramid(N,K). Every smaller dimension and
        // pulse count also fits, so reuse this bounded row throughout search.
        let start = usize::from(PYRAMIDS.offsets[dimensions - 1]);
        let row = &PYRAMIDS.values[start..start + usize::from(k)];
        while low + 1 < high {
            let middle = low + (high - low) / 2;
            if row[usize::from(middle)] <= index {
                low = middle;
            } else {
                high = middle;
            }
        }
        index -= row[usize::from(low)];
        *value = (k - low - 1) as i16;
        k = low + 1;
    }
}

pub(super) fn read_pulses(
    reader: &mut Bits<'_>,
    k: u16,
    vector: &mut [i16],
) -> Result<(), FullBandError> {
    let alphabet =
        pyramid(vector.len(), k).ok_or(FullBandError::Invalid("spectral pyramid dimensions"))?;
    let index = uniform(reader, alphabet)?;
    if k == 1 {
        // A one-pulse vector has exactly one sign, at the uniform index.
        // Avoid scanning all zero coefficients after placing that pulse.
        vector.fill(0);
        let value = &mut vector[index as usize];
        *value = 1;
        if reader.read(1)? != 0 {
            *value = -1;
        }
        return Ok(());
    }
    unsigned_vector(index, k, vector);
    for value in vector {
        if *value != 0 && reader.read(1)? != 0 {
            *value = -*value;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    #[test]
    fn lookup_matches_independent_pascal_recurrence_over_entire_domain() {
        // Pascal recurrence is independent of the multiplicative table builder.
        // Saturation only occurs above the accepted u32 alphabet domain.
        let mut row = [1_u64; 257];
        for n in 1..=208 {
            if n != 1 {
                for k in 1..=256 {
                    row[k] = row[k].saturating_add(row[k - 1]);
                }
            }
            for (k, &value) in row.iter().enumerate() {
                assert_eq!(
                    pyramid(n, k as u16),
                    u32::try_from(value).ok(),
                    "N={n} K={k}"
                );
            }
            assert_eq!(pyramid(n, 257), None);
            assert_eq!(pyramid(n, u16::MAX), None);
        }
        assert_eq!(pyramid(0, 0), None);
        assert_eq!(pyramid(209, 0), None);
        assert_eq!(pyramid(usize::MAX, 0), None);
        assert_eq!(std::mem::size_of::<Pyramids>(), 14_120);
    }

    #[test]
    fn pyramid_enumeration_is_complete_and_unique() {
        for n in 2..=7 {
            for k in 0..=8 {
                let count = pyramid(n, k).unwrap();
                let mut seen = HashSet::new();
                for index in 0..count {
                    let mut v = vec![0_i16; n];
                    unsigned_vector(index, k, &mut v);
                    assert_eq!(
                        v.iter().map(|&v| u32::from(v as u16)).sum::<u32>(),
                        u32::from(k)
                    );
                    assert!(seen.insert(v));
                }
            }
        }
        let mut v = [0; 3];
        unsigned_vector(4, 2, &mut v);
        assert_eq!(v, [0, 1, 1]);
        assert_eq!(pyramid(208, 256), None);
        assert_eq!(pyramid(0, 1), None);
    }

    #[test]
    fn expanded_vectors_rank_back_to_indices_across_representable_domain() {
        for n in 1..=208 {
            for k in 0..=256 {
                let Some(alphabet) = pyramid(n, k) else {
                    break;
                };
                for index in [0, 1.min(alphabet - 1), alphabet / 2, alphabet - 1] {
                    let mut vector = vec![0; n];
                    unsigned_vector(index, k, &mut vector);
                    assert!(vector.iter().all(|&value| value >= 0));
                    assert_eq!(vector.iter().map(|&v| v as u32).sum::<u32>(), u32::from(k));
                    // Rank with direct binomial arithmetic, independently of
                    // the decoder's lookup-row search and single-pulse path.
                    let mut remaining = k;
                    let mut rank = 0_u32;
                    for (offset, &value) in vector.iter().enumerate() {
                        let value = value as u16;
                        if value < remaining {
                            rank += pyramid_value(n - offset, remaining - value - 1).unwrap();
                        }
                        remaining -= value;
                    }
                    assert_eq!(rank, index, "N={n} K={k}");
                }
            }
            // Exercise every position of the direct one-pulse path.
            for index in 0..n {
                let mut vector = vec![0; n];
                unsigned_vector(index as u32, 1, &mut vector);
                assert_eq!(vector[index], 1);
                assert_eq!(vector.iter().filter(|&&v| v != 0).count(), 1);
            }
        }
    }

    #[test]
    fn single_pulse_reads_exactly_one_sign_at_every_index() {
        for n in 1_usize..=208 {
            let width = usize::BITS - (n - 1).leading_zeros();
            let gap = (1_usize << width) - n;
            for index in 0..n {
                for negative in [0, 1] {
                    let (code, bits) = if n == 1 {
                        (0, 0)
                    } else if index < gap {
                        (index, width - 1)
                    } else {
                        (index + gap, width)
                    };
                    let encoded = (((code << 1) | negative) as u16) << (15 - bits);
                    let bytes = encoded.to_be_bytes();
                    let mut reader = Bits::new(&bytes, 0);
                    let mut vector = vec![123; n];
                    read_pulses(&mut reader, 1, &mut vector).unwrap();
                    assert_eq!(reader.position, bits as usize + 1);
                    assert_eq!(vector[index], if negative == 0 { 1 } else { -1 });
                    assert_eq!(vector.iter().filter(|&&v| v != 0).count(), 1);
                }
            }
        }
        let mut vector = [123; 8];
        let mut reader = Bits::new(&[0], 5);
        assert!(read_pulses(&mut reader, 1, &mut vector).is_err());
        assert_eq!(reader.position, 8);
        assert_eq!(vector, [1, 0, 0, 0, 0, 0, 0, 0]);
    }

    #[test]
    fn selected_pyramid_fits_hard_budget() {
        for highres in [false, true] {
            for n in 2..=208 {
                for bits in 0..=80 {
                    for gap in 0..=9 {
                        let remaining = bits + gap;
                        let k = select_k(n, bits, remaining, highres);
                        let alphabet = pyramid(n, k).unwrap();
                        assert!(k <= if highres { 256 } else { 128 });
                        if k > 0 {
                            let worst =
                                32 - (alphabet - 1).leading_zeros() + (n as u32).min(u32::from(k));
                            assert!(worst <= remaining, "N={n} K={k} bits={bits} gap={gap}");
                        }
                    }
                }
            }
        }
    }

    #[test]
    fn wide_uniform_and_signed_vector() {
        for (bytes, alphabet, expected, consumed) in [
            ([0xff; 4], u32::MAX, u32::MAX - 1, 32),
            ([0; 4], u32::MAX, 0, 31),
            ([0xff; 4], 0x8000_0000, 0x7fff_ffff, 31),
        ] {
            let mut bits = Bits::new(&bytes, 0);
            assert_eq!(uniform(&mut bits, alphabet).unwrap(), expected);
            assert_eq!(bits.position, consumed);
        }
        // Uniform(6) index 4 is 110, then the two signs are 10.
        let mut bits = Bits::new(&[0xd0], 0);
        let mut v = [0; 3];
        read_pulses(&mut bits, 2, &mut v).unwrap();
        assert_eq!(v, [0, -1, 1]);
        assert_eq!(bits.position, 5);
    }
}
