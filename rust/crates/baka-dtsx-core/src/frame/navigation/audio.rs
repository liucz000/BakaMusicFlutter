use super::{Corruption, ParseError, header};
use crate::bits::Bits;

const MAX_IDENTITIES: usize = 256;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
struct Identity {
    index: u8,
    id: Option<u8>,
    size: u16,
    present: bool,
}

/// Mirrors the bounded registry's lifetime rules in Tables 6-21..6-24.
/// Disappearance makes a slot reusable; an ID survives until its slot is reused
/// or a sync/reset clears it. Packing order is independent of registry order.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) struct AudioHistory {
    entries: [Identity; MAX_IDENTITIES],
    count: usize,
}

impl Default for AudioHistory {
    fn default() -> Self {
        Self {
            entries: [Identity::default(); MAX_IDENTITIES],
            count: 0,
        }
    }
}

impl AudioHistory {
    pub fn begin_frame(&mut self, is_sync: bool) {
        if is_sync {
            *self = Self::default();
        } else {
            for entry in &mut self.entries[..self.count] {
                entry.present = false;
            }
        }
    }

    pub fn read(
        &mut self,
        bits: &mut Bits<'_>,
        is_sync: bool,
        full_mix: bool,
    ) -> Result<(u8, u8, u16), ParseError> {
        let index = if full_mix {
            0
        } else {
            u8::try_from(header(bits.variable([2, 4, 6, 8]))?)
                .map_err(|_| ParseError::Corrupt(Corruption::ChunkIndex))?
        };
        let entry = self.locate(index)?;
        if entry.present {
            return Err(ParseError::Corrupt(Corruption::DuplicateChunkIndex));
        }
        entry.present = true;
        if is_sync || (!full_mix && header(bits.read(1))? != 0) {
            entry.id = Some(
                u8::try_from(header(bits.variable([2, 4, 6, 8]))?)
                    .map_err(|_| ParseError::Corrupt(Corruption::ChunkId))?,
            );
        }
        let id = entry
            .id
            .ok_or(ParseError::Corrupt(Corruption::UnknownChunkId))?;
        entry.size = if id == 0 {
            0
        } else {
            u16::try_from(header(bits.variable([9, 11, 13, 16]))?)
                .map_err(|_| ParseError::Corrupt(Corruption::ChunkSize))?
        };
        Ok((index, id, entry.size))
    }

    fn locate(&mut self, index: u8) -> Result<&mut Identity, ParseError> {
        let existing = self.entries[..self.count]
            .iter()
            .position(|entry| entry.index == index);
        let slot = if let Some(existing) = existing {
            existing
        } else {
            let slot = self.entries[..self.count]
                .iter()
                .position(|entry| !entry.present && entry.size == 0)
                .unwrap_or(self.count);
            if slot == MAX_IDENTITIES {
                return Err(ParseError::Corrupt(Corruption::ChunkCount));
            }
            self.count = self.count.max(slot + 1);
            self.entries[slot] = Identity {
                index,
                ..Identity::default()
            };
            slot
        };
        Ok(&mut self.entries[slot])
    }

    pub fn finish_frame(&mut self) {
        for entry in &mut self.entries[..self.count] {
            if !entry.present {
                entry.size = 0;
            }
        }
    }
}
