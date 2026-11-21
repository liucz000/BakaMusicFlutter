use super::{Corruption, ParseError, header};
use crate::bits::Bits;

pub(super) const MAX_PRESENTATIONS: usize = 32;

/// The literal payload of an explicit object-list field, before interpretation.
/// TS 103 491 Table 6-17 uses a cumulative integer helper for a field described
/// as a bit mask. Preserve both the payload and its width until object-coded
/// input establishes how to apply it; this type does not select objects.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct EncodedObjectMask {
    payload: u32,
    width: u8,
}

impl EncodedObjectMask {
    pub fn payload(self) -> u32 {
        self.payload
    }

    pub fn bit_width(self) -> u8 {
        self.width
    }

    /// Offset that the default cumulative integer helper would add. This is
    /// recorded separately, without overflowing or changing the raw payload.
    pub fn prefix_offset(self) -> u32 {
        match self.width {
            8 => 16,
            16 => 272,
            32 => 65_808,
            _ => 0,
        }
    }
}

/// FTOC presentation dependency data. Dependencies address lower presentation
/// indices, not selectable-presentation ordinals or encoded object IDs.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Presentation {
    pub selectable: bool,
    pub dependency_mask: u32,
    explicit_presentations: u32,
    masks: [EncodedObjectMask; MAX_PRESENTATIONS],
}

impl Presentation {
    pub fn explicit_list_presentations(&self) -> u32 {
        self.explicit_presentations
    }

    /// None means no explicit list was encoded for this index. A transmitted
    /// zero payload is Some and is kept distinct; dependencies are separate.
    pub fn explicit_object_list(&self, dependent: u8) -> Option<EncodedObjectMask> {
        let index = usize::from(dependent);
        (index < MAX_PRESENTATIONS && self.explicit_presentations & (1 << index) != 0)
            .then(|| self.masks[index])
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) struct Presentations {
    pub count: usize,
    pub entries: [Presentation; MAX_PRESENTATIONS],
}

impl Default for Presentations {
    fn default() -> Self {
        Self {
            count: 0,
            entries: [Presentation::default(); MAX_PRESENTATIONS],
        }
    }
}

impl Presentations {
    pub fn read(
        &mut self,
        bits: &mut Bits<'_>,
        is_sync: bool,
        full_mix: bool,
    ) -> Result<(), ParseError> {
        if is_sync {
            *self = Self::default();
            self.count = if full_mix {
                1
            } else {
                header(bits.variable([0, 2, 4, 5]))? as usize + 1
            };
            if self.count > MAX_PRESENTATIONS {
                return Err(ParseError::Corrupt(Corruption::PresentationCount));
            }
        }
        for (index, entry) in self.entries[..self.count].iter_mut().enumerate() {
            if is_sync {
                entry.selectable = full_mix || header(bits.read(1))? != 0;
                if entry.selectable && index != 0 {
                    entry.dependency_mask = header(bits.read(index as u8))?;
                    for dependent in 0..index {
                        if entry.dependency_mask & (1 << dependent) != 0
                            && header(bits.read(1))? != 0
                        {
                            entry.explicit_presentations |= 1 << dependent;
                        }
                    }
                }
            }
            if entry.selectable {
                read_lists(entry, bits, index, is_sync)?;
            }
        }
        Ok(())
    }
}

fn read_lists(
    entry: &mut Presentation,
    bits: &mut Bits<'_>,
    index: usize,
    is_sync: bool,
) -> Result<(), ParseError> {
    for dependent in 0..index {
        if entry.explicit_presentations & (1 << dependent) == 0 {
            continue;
        }
        if is_sync || header(bits.read(1))? != 0 {
            let mut selector = 0;
            while selector < 3 && header(bits.read(1))? != 0 {
                selector += 1;
            }
            let width = [4, 8, 16, 32][selector];
            entry.masks[dependent] = EncodedObjectMask {
                payload: header(bits.read(width))?,
                width,
            };
        }
    }
    Ok(())
}
