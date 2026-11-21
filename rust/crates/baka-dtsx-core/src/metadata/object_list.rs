use super::{MetadataError, unsupported};
use crate::bits::Bits;

/// The presentation and packed object IDs at the beginning of a type-1 metadata
/// chunk. This is a prefix, not parsed object representations, activity or
/// positions. Static objects absent from this list may still exist in the
/// presentation; no object lifetime is inferred here.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MetadataObjectList {
    pub presentation_index: u8,
    /// First bit of the remaining chunk body, relative to the ID byte.
    pub syntax_bits: usize,
    objects: [u16; 256],
    count: usize,
}

impl MetadataObjectList {
    pub fn object_ids(&self) -> &[u16] {
        &self.objects[..self.count]
    }

    pub(crate) fn parse(
        input: &[u8],
        full_mix: bool,
        presentations: usize,
    ) -> Result<Self, MetadataError> {
        let mut bits = Bits::new(input, 0);
        let id = bits.read(8)?;
        if id != 1 {
            return Err(unsupported("chunk ID", id));
        }
        let presentation = bits.variable([0, 2, 4, 4])? as usize;
        if presentation >= presentations {
            return Err(MetadataError::InvalidField("presentation index"));
        }
        let mut result = Self {
            presentation_index: presentation as u8,
            syntax_bits: 0,
            objects: [0; 256],
            count: 1,
        };
        if full_mix {
            result.objects[0] = 256;
        } else {
            result.count = bits.variable([3, 4, 6, 8])? as usize + 1;
            if result.count > result.objects.len() {
                return Err(MetadataError::InvalidField("object count"));
            }
            let mut seen = [0u64; 4];
            for object in &mut result.objects[..result.count] {
                let width = if bits.read(1)? != 0 { 8 } else { 4 };
                let id = bits.read(width)? as usize;
                let flag = 1u64 << (id % 64);
                if seen[id / 64] & flag != 0 {
                    return Err(MetadataError::InvalidField("duplicate object ID"));
                }
                seen[id / 64] |= flag;
                *object = id as u16;
            }
        }
        result.syntax_bits = bits.position;
        Ok(result)
    }
}
