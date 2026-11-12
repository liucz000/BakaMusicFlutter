//! Foundation allocation (model 5), with a zero or generated reference curve.
use super::{Limits, model_parameter, search};
use crate::FullBandError;
use crate::bits::Bits;
use crate::fullband::{golomb, negative_map, unary, uniform};

pub(super) fn decode(
    bits: &mut Bits<'_>,
    l: &Limits,
    coded: usize,
    sync: bool,
    previous: i8,
    total: usize,
) -> Result<([i32; 22], i8), FullBandError> {
    let quant = unary(bits, 7)? as u8;
    // Reserve the foundation description before reading the choose-basic flag
    // and model parameter.
    let budget = total as i32 - bits.position as i32;
    let basic = bits.read(1)? != 0;
    let parameter = if basic {
        model_parameter(bits, sync, previous)?
    } else {
        0
    };
    let reference = if basic {
        let estimate = ([60, 72][l.channels as usize - 1] - coded as i32 * i32::from(quant)).max(0);
        if budget < estimate {
            return Err(FullBandError::Invalid("foundation estimate exceeds budget"));
        }
        search(l, coded, parameter, budget - estimate, &[0; 22]).map(|v| v - l.channels)
    } else {
        [0; 22]
    };
    let alphabet = l.maximum.map(|v| ((v - l.channels) >> quant) as u32 + 1);
    let largest = alphabet[..coded].iter().copied().max().unwrap_or(1);
    let k_range = 32 - (largest - 1).leading_zeros();
    if k_range < 2 {
        return Err(FullBandError::Invalid("foundation Golomb alphabet"));
    }
    let mut k = uniform(bits, k_range)? as u8;
    // The final uniform symbol selects direct uniform coding, skipping the
    // otherwise redundant penultimate Golomb parameter.
    if u32::from(k) + 1 == k_range {
        k += 1;
    }
    let mut out = [0; 22];
    for band in 0..coded {
        let symbol = golomb(bits, alphabet[band], k)?;
        let delta = if basic {
            negative_map(symbol)
        } else {
            symbol as i32
        };
        out[band] = ((reference[band] >> quant) + delta).rem_euclid(alphabet[band] as i32) << quant;
    }
    for value in &mut out[..l.bands] {
        *value += l.channels;
    }
    Ok((out, parameter))
}
