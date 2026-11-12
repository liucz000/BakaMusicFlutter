//! Integer split-ratio reconstruction, before floating-point norm synthesis.
use crate::FullBandError;
use crate::bits::Bits;
use crate::fullband::uniform;
use crate::spectral_tables::EXPONENTIAL;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SplitRatio {
    pub left_size: u16,
    pub right_size: u16,
    pub log_size_q4: i32,
    pub blocks: u8,
    pub allocated: u32,
    pub stereo: bool,
    pub force_mono: bool,
    /// Signed Q11; +/-32767 are the exact zero-norm endpoints.
    pub beta_q11: i32,
    pub allocation_delta: i32,
    pub start_bit: usize,
    pub end_bit: usize,
}

fn quantization(bits: u32, n: u16, log_size: i32) -> u32 {
    let exponent = ((bits as i32 * 16 + ((log_size >> 1) - 16) * (i32::from(n) - 1))
        / (i32::from(n) - 1))
        .min(bits as i32 * 16 - 32);
    if exponent < 8 {
        return 1;
    }
    if exponent > 128 {
        return 256;
    }
    let fraction = u32::from(EXPONENTIAL[((exponent & 15) << 3) as usize]);
    let scaled = if exponent >= 96 {
        fraction << ((exponent >> 4) - 5)
    } else {
        fraction >> (5 - (exponent >> 4))
    };
    ((scaled >> 4) + 1) & !1
}

fn centered(symbol: u32, alphabet: u32, center: u32) -> u32 {
    if center > (alphabet - 1) / 2 {
        return alphabet - 1 - centered(symbol, alphabet, alphabet - 1 - center);
    }
    if symbol > 2 * center {
        symbol
    } else if symbol & 1 != 0 {
        center + symbol.div_ceil(2)
    } else {
        center - symbol / 2
    }
}

fn dequantize(index: u32, quant: u32) -> i32 {
    if index == 0 {
        return -32767;
    }
    if index == quant {
        return 32767;
    }
    let half = quant as i32 / 2;
    let displacement = index as i32 - half;
    let magnitude = displacement.abs();
    let x = ((magnitude << 11) / half) >> 3;
    // Piecewise fixed-point approximation with arithmetic shifts and explicit endpoints.
    let beta = if magnitude <= quant as i32 / 4 {
        if magnitude <= quant as i32 / 8 {
            (x * 597) >> 5
        } else {
            -221 + ((x * 708) >> 5)
        }
    } else {
        let (offset, slope, exp_offset, exp_slope) = if magnitude <= (half * 3) >> 2 {
            (-558, 776, -24274, 3498)
        } else if magnitude <= (half * 7) >> 3 {
            (-3915, 1435, -51631, 6930)
        } else {
            (-19788, 3792, -157627, 20165)
        };
        let exponent = exp_offset + ((exp_slope * x) >> 5);
        let fractional = i32::from(EXPONENTIAL[((exponent >> 4) & 127) as usize]);
        let shift = (exponent >> 11) + 2;
        let exp = if shift >= 0 {
            fractional << shift
        } else {
            fractional >> -shift
        };
        offset + ((slope * x) >> 5) + exp
    };
    if displacement < 0 { -beta } else { beta }
}

pub(super) fn delta(beta: i32, right_size: u16) -> i32 {
    match beta {
        -32767 => 16384,
        32767 => -16384,
        _ => ((i32::from(right_size) - 1) * -beta + 1024) >> 11,
    }
}

impl SplitRatio {
    /// Unit-norm gains of the two components, with exact zero endpoints.
    /// The integer allocation delta remains independent of floating arithmetic.
    pub fn norms(&self) -> Result<[f32; 2], FullBandError> {
        super::reconstruction::split_norms(self.beta_q11)
    }

    pub(super) fn read(mut self, reader: &mut Bits<'_>) -> Result<Self, FullBandError> {
        self.start_bit = reader.position;
        let quant = if self.force_mono {
            1
        } else {
            quantization(
                self.allocated,
                self.left_size + self.right_size,
                self.log_size_q4,
            )
        };
        let mut index = uniform(reader, quant + 1)?;
        if !self.stereo && self.blocks < 2 {
            index = centered(index, quant + 1, quant.div_ceil(2));
        }
        self.beta_q11 = dequantize(index, quant);
        self.allocation_delta = delta(self.beta_q11, self.right_size);
        self.end_bit = reader.position;
        Ok(self)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn centered_mapping_and_beta_endpoints_symmetry() {
        assert_eq!(
            (0..2).map(|v| centered(v, 2, 1)).collect::<Vec<_>>(),
            [1, 0]
        );
        assert_eq!(
            (0..5).map(|v| centered(v, 5, 2)).collect::<Vec<_>>(),
            [2, 3, 1, 4, 0]
        );
        for quant in (2..=256).step_by(2) {
            assert_eq!(dequantize(0, quant), -32767);
            assert_eq!(dequantize(quant, quant), 32767);
            let mut previous = -32767;
            for index in 0..=quant {
                let beta = dequantize(index, quant);
                assert_eq!(beta, -dequantize(quant - index, quant));
                assert!(beta >= previous);
                previous = beta;
            }
        }
        assert_eq!(delta(32767, 4), -16384);
        assert_eq!(delta(-32767, 4), 16384);
        assert_eq!(delta(2048, 4), -3);
        assert_eq!(delta(-1024, 4), 2);
    }
}
