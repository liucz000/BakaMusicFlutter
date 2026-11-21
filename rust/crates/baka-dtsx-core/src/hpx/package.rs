//! Bounded caller-owned model packages. V1 retains native 48 kHz Default;
//! V2 adds complete preset banks. Metadata never grants distribution rights.
use super::{
    Error,
    headphone::spatial::{SpatialMode, SpatialProcessor},
};
use crate::OutputLayout;
use sha2::{Digest, Sha256};
use std::io::Read;

#[cfg(test)]
pub(in crate::hpx) mod capture_tests;
pub mod catalog;
mod prepare;
pub mod selection;
mod spatial;
pub use spatial::{PresetData, encode_bank};
#[cfg(test)]
mod tests;

pub const MAX_PACKAGE_BYTES: usize = 1024 * 1024;
pub const MAX_SPATIAL_PACKAGE_BYTES: usize = 16 * 1024 * 1024;
const HEADER: usize = 40;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Metadata {
    pub id: String,
    pub title: String,
    /// Caller-declared model source/attribution, not a verified license grant.
    pub attribution: String,
}

/// Wire IDs are stable. Sections must appear once, in ascending ID order.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u32)]
pub enum Kind {
    Room = 1,
    RoomControls = 2,
    Aeq = 3,
    Mbhl = 4,
    Loudness = 5,
    Device = 6,
    DeviceControls = 7,
    Peak = 8,
    Geq = 9,
    Balance = 10,
    Upmix = 11,
    SpatialBank = 12,
    Sampling96 = 13,
}

#[derive(Debug, Clone)]
pub struct Package {
    metadata: Metadata,
    processor: SpatialProcessor,
    sha256: [u8; 32],
}
impl Package {
    pub fn metadata(&self) -> &Metadata {
        &self.metadata
    }
    /// Hash of the exact validated bytes, including metadata. Content identity,
    /// not a signature or proof of trusted origin. Computed once during loading.
    pub fn sha256(&self) -> [u8; 32] {
        self.sha256
    }
    pub fn input_layout(&self) -> OutputLayout {
        self.processor.input_layout()
    }
    pub fn sample_rate(&self) -> u32 {
        self.processor.sample_rate()
    }
    /// A fresh prepared chain. Processing one returned chain cannot alter another.
    pub fn processor(&self) -> SpatialProcessor {
        self.processor.clone()
    }
    /// Prepare a fresh initial mode without playing a fade or retaining history.
    /// Unsupported modes fail without modifying this package or another chain.
    pub fn processor_for(&self, mode: SpatialMode) -> Result<SpatialProcessor, Error> {
        self.processor.clone().prepare_initial(mode)
    }

    /// Reads at most the declared extent plus one byte. Rejects trailing data;
    /// never follows paths or loads code referenced by package contents.
    pub fn read(mut reader: impl Read) -> Result<Self, std::io::Error> {
        let invalid =
            || std::io::Error::new(std::io::ErrorKind::InvalidData, "invalid HPX package");
        let mut header = [0; HEADER];
        reader.read_exact(&mut header)?;
        let size = word(&header, 8) as usize;
        let limit = package_limit(&header)?;
        if !(HEADER..=limit).contains(&size) {
            return Err(invalid());
        }
        let mut raw = vec![0; size];
        raw[..HEADER].copy_from_slice(&header);
        reader.read_exact(&mut raw[HEADER..])?;
        if reader.read(&mut [0])? != 0 {
            return Err(invalid());
        }
        Self::from_bytes(&raw).map_err(|_| invalid())
    }

    pub fn from_bytes(raw: &[u8]) -> Result<Self, Error> {
        if raw.len() < HEADER {
            return Err(Error::Profile);
        }
        let v2 = &raw[..8] == b"BHPXPK02";
        let limit = package_limit(raw).map_err(|_| Error::Profile)?;
        if raw.len() > limit
            || word(raw, 8) as usize != raw.len()
            || !(if v2 {
                matches!(word(raw, 12), 44100 | 48000 | 96000)
            } else {
                word(raw, 12) == 48000
            })
            || word(raw, 36) != 0
        {
            return Err(Error::Profile);
        }
        let layout = match word(raw, 16) {
            2 if v2 => OutputLayout::Stereo,
            6 => OutputLayout::Surround51,
            8 if v2 => OutputLayout::Surround71,
            10 => OutputLayout::Surround514,
            _ => return Err(Error::Profile),
        };
        let count = word(raw, 20) as usize;
        if !(if v2 { 2..=9 } else { 5..=10 }).contains(&count) {
            return Err(Error::Profile);
        }
        let mut cursor = HEADER;
        let id = text(take(raw, &mut cursor, word(raw, 24) as usize)?, 64)?;
        if !id
            .bytes()
            .all(|c| c.is_ascii_alphanumeric() || b"._-".contains(&c))
        {
            return Err(Error::Profile);
        }
        let title = text(take(raw, &mut cursor, word(raw, 28) as usize)?, 128)?;
        let attribution = text(take(raw, &mut cursor, word(raw, 32) as usize)?, 1024)?;
        let mut sections = [None; 13];
        let mut previous = 0;
        for _ in 0..count {
            let header = take(raw, &mut cursor, 8)?;
            let kind = word(header, 0) as usize;
            if kind <= previous || kind > if v2 { 13 } else { 10 } {
                return Err(Error::Profile);
            }
            previous = kind;
            sections[kind - 1] = Some(take(raw, &mut cursor, word(header, 4) as usize)?);
        }
        if cursor != raw.len()
            || (!v2 && sections[..5].iter().any(Option::is_none))
            || (v2
                && (sections[..4].iter().any(Option::is_some)
                    || sections[4].is_none()
                    || sections[11].is_none()))
            || sections[5].is_some() != sections[6].is_some()
        {
            return Err(Error::Profile);
        }
        let processor = if v2 {
            spatial::processor(word(raw, 12), layout, &sections)?
        } else {
            prepare::processor(layout, sections[..10].try_into().unwrap())?
        };
        Ok(Self {
            metadata: Metadata {
                id,
                title,
                attribution,
            },
            processor,
            sha256: Sha256::digest(raw).into(),
        })
    }

    /// Authoring helper. Validates the complete configuration before returning
    /// bytes; no file is written and no caller processor is changed on rejection.
    pub fn encode(
        metadata: &Metadata,
        layout: OutputLayout,
        sections: &[(Kind, &[u8])],
    ) -> Result<Vec<u8>, Error> {
        Self::encode_version(metadata, 48000, layout, sections, false)
    }
    /// V2: explicit rate and complete preset bank. No rate conversion or fallback.
    pub fn encode_spatial(
        metadata: &Metadata,
        rate: u32,
        layout: OutputLayout,
        sections: &[(Kind, &[u8])],
    ) -> Result<Vec<u8>, Error> {
        Self::encode_version(metadata, rate, layout, sections, true)
    }
    fn encode_version(
        metadata: &Metadata,
        rate: u32,
        layout: OutputLayout,
        sections: &[(Kind, &[u8])],
        v2: bool,
    ) -> Result<Vec<u8>, Error> {
        let limit = if v2 {
            MAX_SPATIAL_PACKAGE_BYTES
        } else {
            MAX_PACKAGE_BYTES
        };
        let mut raw = if v2 { b"BHPXPK02" } else { b"BHPXPK01" }.to_vec();
        for value in [
            0,
            rate as usize,
            layout.channels(),
            sections.len(),
            metadata.id.len(),
            metadata.title.len(),
            metadata.attribution.len(),
            0,
        ] {
            raw.extend(
                u32::try_from(value)
                    .map_err(|_| Error::Profile)?
                    .to_le_bytes(),
            );
        }
        for value in [&metadata.id, &metadata.title, &metadata.attribution] {
            extend_limit(&mut raw, value.as_bytes(), limit)?;
        }
        for (kind, data) in sections {
            extend_limit(&mut raw, &(*kind as u32).to_le_bytes(), limit)?;
            extend_limit(
                &mut raw,
                &u32::try_from(data.len())
                    .map_err(|_| Error::Profile)?
                    .to_le_bytes(),
                limit,
            )?;
            extend_limit(&mut raw, data, limit)?;
        }
        let size = raw.len() as u32;
        raw[8..12].copy_from_slice(&size.to_le_bytes());
        Self::from_bytes(&raw)?;
        Ok(raw)
    }
}
fn extend(raw: &mut Vec<u8>, data: &[u8]) -> Result<(), Error> {
    extend_limit(raw, data, MAX_SPATIAL_PACKAGE_BYTES)
}
fn extend_limit(raw: &mut Vec<u8>, data: &[u8], limit: usize) -> Result<(), Error> {
    if data.len() > limit.saturating_sub(raw.len()) {
        return Err(Error::Profile);
    }
    raw.extend_from_slice(data);
    Ok(())
}
fn package_limit(header: &[u8]) -> Result<usize, std::io::Error> {
    match &header[..8] {
        b"BHPXPK01" => Ok(MAX_PACKAGE_BYTES),
        b"BHPXPK02" => Ok(MAX_SPATIAL_PACKAGE_BYTES),
        _ => Err(std::io::Error::new(
            std::io::ErrorKind::InvalidData,
            "invalid HPX package version",
        )),
    }
}
fn word(raw: &[u8], at: usize) -> u32 {
    u32::from_le_bytes(raw[at..at + 4].try_into().unwrap())
}
fn take<'a>(raw: &'a [u8], cursor: &mut usize, len: usize) -> Result<&'a [u8], Error> {
    let end = cursor.checked_add(len).ok_or(Error::Profile)?;
    let result = raw.get(*cursor..end).ok_or(Error::Profile)?;
    *cursor = end;
    Ok(result)
}
fn text(raw: &[u8], max: usize) -> Result<String, Error> {
    let value = std::str::from_utf8(raw).map_err(|_| Error::Profile)?;
    if raw.is_empty()
        || raw.len() > max
        || value.trim() != value
        || value.chars().any(char::is_control)
    {
        return Err(Error::Profile);
    }
    Ok(value.to_owned())
}
