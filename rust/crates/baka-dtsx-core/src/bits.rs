//! MSB-first reader. Failure reports the minimum total byte count required.

pub(crate) struct Bits<'a> {
    bytes: &'a [u8],
    pub(crate) position: usize,
}

impl<'a> Bits<'a> {
    pub(crate) fn new(bytes: &'a [u8], position: usize) -> Self {
        Self { bytes, position }
    }

    // Widths and positions are bounded by the internal syntax tables.
    pub(crate) fn read(&mut self, width: u8) -> Result<u32, usize> {
        debug_assert!(width <= 32);
        let end = self.position + usize::from(width);
        let needed = end.div_ceil(8);
        if needed > self.bytes.len() {
            return Err(needed);
        }
        let mut value = 0;
        for bit in self.position..end {
            value = (value << 1) | u32::from((self.bytes[bit / 8] >> (7 - bit % 8)) & 1);
        }
        self.position = end;
        Ok(value)
    }

    // Three leading ones select the
    // fourth width without an additional terminating selector bit.
    pub(crate) fn variable(&mut self, widths: [u8; 4]) -> Result<u32, usize> {
        let mut index = 0;
        let mut base = 0;
        while index < 3 && self.read(1)? != 0 {
            base += 1 << widths[index];
            index += 1;
        }
        Ok(base + self.read(widths[index])?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unaligned_and_bounded_reads() {
        let mut bits = Bits::new(&[0xb3, 0x65], 0);
        assert_eq!(bits.read(3), Ok(5));
        assert_eq!(bits.read(7), Ok(77));
        assert_eq!(bits.read(7), Err(3));
        assert_eq!(bits.position, 10);
        assert_eq!(bits.read(6), Ok(37));
    }

    #[test]
    fn variable_integer_selector_boundaries() {
        // Table {2,4,6,8}: 0/3, 4/19, 20/83, 84/339.
        for (bytes, expected) in [
            ([0x00, 0x00], 0),
            ([0x60, 0x00], 3),
            ([0x80, 0x00], 4),
            ([0xbc, 0x00], 19),
            ([0xc0, 0x00], 20),
            ([0xdf, 0x80], 83),
            ([0xe0, 0x00], 84),
            ([0xff, 0xe0], 339),
        ] {
            assert_eq!(Bits::new(&bytes, 0).variable([2, 4, 6, 8]), Ok(expected));
        }
    }
}
