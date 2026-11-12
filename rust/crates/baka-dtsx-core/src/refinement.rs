//! Scalar lognorm refinement; allocation and spectral decoding are separate.
use crate::bits::Bits;
use crate::{ACE_BANDS, CodingMode, FullBandError, FullBandPrefix};

/// Refinement symbols for one stage, read band-first then channel-first.
/// The allocation stage (first pass) or spectral decoder (late pass) must supply
/// the widths and start position. This type does not derive those parameters.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LognormRefinement {
    pub bits_per_band: [u8; ACE_BANDS],
    pub values: [[u16; ACE_BANDS]; 2],
    pub end_bit: usize,
}

impl LognormRefinement {
    pub fn read(
        prefix: &FullBandPrefix,
        payload: &[u8],
        start_bit: usize,
        bits_per_band: [u8; ACE_BANDS],
    ) -> Result<Self, FullBandError> {
        prefix.validate()?;
        if payload.len() > 65535 || start_bit > 65535 * 8 {
            return Err(FullBandError::Invalid("refinement input limit"));
        }
        if bits_per_band.iter().any(|&n| n > 8) {
            return Err(FullBandError::Invalid("refinement width"));
        }
        if start_bit > payload.len() * 8 {
            return Err(FullBandError::NeedMoreData {
                minimum_bytes: start_bit.div_ceil(8),
            });
        }
        let mut result = Self {
            bits_per_band,
            values: [[0; ACE_BANDS]; 2],
            end_bit: start_bit,
        };
        if prefix.coding_mode == CodingMode::Silent {
            return Ok(result);
        }
        let mut bits = Bits::new(payload, start_bit);
        for (band, &width) in bits_per_band[..prefix.effective_bands as usize]
            .iter()
            .enumerate()
        {
            for channel in prefix.first_effective_channel
                ..prefix.first_effective_channel + prefix.effective_channels
            {
                result.values[channel as usize][band] = bits.read(width)? as u16;
            }
        }
        result.end_bit = bits.position;
        Ok(result)
    }

    /// Refine Q10 lognorms. For the first pass, `previous_bits` is all zero; for
    /// the late pass it contains the first pass widths. The combined precision
    /// is at most eight bits. Inputs stay unchanged on failure;
    /// the caller commits final history only after all frame stages succeed.
    pub fn apply(
        &self,
        prefix: &FullBandPrefix,
        lognorms: &[[i32; ACE_BANDS]; 2],
        previous_bits: &[u8; ACE_BANDS],
    ) -> Result<[[i32; ACE_BANDS]; 2], FullBandError> {
        prefix.validate()?;
        if self
            .bits_per_band
            .iter()
            .zip(previous_bits)
            .any(|(&now, &prior)| u16::from(now) + u16::from(prior) > 8)
        {
            return Err(FullBandError::Invalid("combined refinement width"));
        }
        let mut result = *lognorms;
        if prefix.coding_mode == CodingMode::Silent {
            return Ok(result);
        }
        for (band, &prior) in previous_bits[..prefix.effective_bands as usize]
            .iter()
            .enumerate()
        {
            let width = self.bits_per_band[band];
            for channel in prefix.first_effective_channel
                ..prefix.first_effective_channel + prefix.effective_channels
            {
                let value = i32::from(self.values[channel as usize][band]);
                if value >= 1 << width {
                    return Err(FullBandError::Invalid("refinement symbol"));
                }
                if width != 0 {
                    // Midpoint of the selected subinterval minus
                    // the previous interval midpoint, exactly represented in Q10.
                    let correction = ((2 * value + 1) << (9 - prior - width)) - (512 >> prior);
                    let sample = &mut result[channel as usize][band];
                    *sample = sample
                        .checked_add(correction)
                        .ok_or(FullBandError::Invalid("refined lognorm overflow"))?;
                }
            }
        }
        Ok(result)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::LongTermParameters;

    fn prefix() -> FullBandPrefix {
        FullBandPrefix {
            is_sync: false,
            coding_mode: CodingMode::Full,
            channels: 2,
            effective_bands: 22,
            first_effective_channel: 0,
            effective_channels: 2,
            long_term: LongTermParameters::default(),
            high_resolution: false,
            short_mdct: false,
            spectral_hole_fill: false,
            temporal_hole_fill: false,
            lognorm_boost: 0,
            coarse_residuals: [[0; 22]; 2],
            tf_changes: [0; 22],
            reconditioning: 0,
            prefix_bits: 0,
        }
    }

    #[test]
    fn golden_midpoints_and_two_pass_equivalence() {
        let p = prefix();
        for (width, value, expected) in [
            (1, 0, -256),
            (1, 1, 256),
            (2, 0, -384),
            (2, 3, 384),
            (8, 0, -510),
            (8, 255, 510),
        ] {
            let r = LognormRefinement {
                bits_per_band: [width; 22],
                values: [[value; 22]; 2],
                end_bit: 0,
            };
            assert_eq!(
                r.apply(&p, &[[0; 22]; 2], &[0; 22]).unwrap(),
                [[expected; 22]; 2]
            );
        }
        // Every valid pair of first/late symbols equals refinement with their
        // concatenation. This detects midpoint offset and precision errors.
        for first_width in 1..8 {
            for last_width in 1..=8 - first_width {
                for value in 0..1_u16 << (first_width + last_width) {
                    let first = LognormRefinement {
                        bits_per_band: [first_width; 22],
                        values: [[value >> last_width; 22]; 2],
                        end_bit: 0,
                    };
                    let last = LognormRefinement {
                        bits_per_band: [last_width; 22],
                        values: [[value & ((1 << last_width) - 1); 22]; 2],
                        end_bit: 0,
                    };
                    let combined = LognormRefinement {
                        bits_per_band: [first_width + last_width; 22],
                        values: [[value; 22]; 2],
                        end_bit: 0,
                    };
                    let a = first.apply(&p, &[[-9817; 22]; 2], &[0; 22]).unwrap();
                    assert_eq!(
                        last.apply(&p, &a, &first.bits_per_band).unwrap(),
                        combined.apply(&p, &[[-9817; 22]; 2], &[0; 22]).unwrap()
                    );
                }
            }
        }
    }

    #[test]
    fn unaligned_band_channel_order_and_zero_widths() {
        let mut p = prefix();
        p.effective_bands = 3;
        let mut widths = [0; 22];
        widths[..3].copy_from_slice(&[2, 0, 3]);
        // Prefix 101, band0=[01,10], band1=[], band2=[011,101], trailing 000.
        let r = LognormRefinement::read(&p, &[0xac, 0xe8], 3, widths).unwrap();
        assert_eq!(r.end_bit, 13);
        assert_eq!(&r.values[0][..3], &[1, 0, 3]);
        assert_eq!(&r.values[1][..3], &[2, 0, 5]);
        p.coding_mode = CodingMode::RightOnly;
        p.first_effective_channel = 1;
        p.effective_channels = 1;
        let r = LognormRefinement::read(&p, &[0x58], 0, widths).unwrap();
        assert_eq!(r.end_bit, 5);
        assert_eq!(r.values[0], [0; 22]);
        assert_eq!(&r.values[1][..3], &[1, 0, 3]);
    }

    #[test]
    fn truncation_dimensions_symbols_and_overflow_are_rejected() {
        let p = prefix();
        let data = [0; 44];
        for n in 0..44 {
            assert!(
                matches!(LognormRefinement::read(&p,&data[..n],0,[8;22]),Err(FullBandError::NeedMoreData {minimum_bytes}) if minimum_bytes>n)
            );
        }
        assert!(LognormRefinement::read(&p, &data, usize::MAX, [0; 22]).is_err());
        assert!(LognormRefinement::read(&p, &data, 0, [9; 22]).is_err());
        let mut bad = p.clone();
        bad.first_effective_channel = 255;
        assert!(LognormRefinement::read(&bad, &data, 0, [0; 22]).is_err());
        let mut r = LognormRefinement::read(&p, &data, 0, [8; 22]).unwrap();
        assert!(r.apply(&p, &[[0; 22]; 2], &[1; 22]).is_err());
        r.values[0][0] = 256;
        assert!(r.apply(&p, &[[0; 22]; 2], &[0; 22]).is_err());
        r.values[0][0] = 0;
        let input = [[i32::MIN; 22]; 2];
        assert!(r.apply(&p, &input, &[0; 22]).is_err());
        assert_eq!(input, [[i32::MIN; 22]; 2]);
        r.values = [[255; 22]; 2];
        assert!(r.apply(&p, &[[i32::MAX; 22]; 2], &[0; 22]).is_err());
    }

    #[test]
    fn silence_and_uncoded_channels_preserve_history() {
        let mut p = prefix();
        p.coding_mode = CodingMode::Silent;
        let r = LognormRefinement::read(&p, &[], 0, [8; 22]).unwrap();
        assert_eq!(r.end_bit, 0);
        assert_eq!(
            r.apply(&p, &[[123; 22]; 2], &[0; 22]).unwrap(),
            [[123; 22]; 2]
        );
        p.coding_mode = CodingMode::LeftOnly;
        p.effective_channels = 1;
        let r = LognormRefinement::read(&p, &[0; 22], 0, [8; 22]).unwrap();
        let result = r.apply(&p, &[[1000; 22]; 2], &[0; 22]).unwrap();
        assert_eq!(result[0], [490; 22]);
        assert_eq!(result[1], [1000; 22]);
        p.channels = 1;
        p.coding_mode = CodingMode::Full;
        assert_eq!(r.apply(&p, &[[1000; 22]; 2], &[0; 22]).unwrap(), result);
    }
}
