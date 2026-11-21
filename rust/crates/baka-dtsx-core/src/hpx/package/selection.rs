//! Portable pinned user choice. Contains no paths, models or authenticity proof.
use super::{
    catalog::{Catalog, Entry, Version},
    text, word,
};
use crate::{
    OutputLayout,
    hpx::{
        Error,
        headphone::spatial::{SpatialMode, SpatialProcessor},
    },
};
use std::io::{self, Read};

pub const MAX_SELECTION_BYTES: usize = 128;
const HEADER: usize = 32;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Selection {
    id: String,
    revision: u32,
    rate: u32,
    layout: OutputLayout,
    mode: SpatialMode,
    sha256: Option<[u8; 32]>,
}
impl Selection {
    /// Freeze a resolved entry, including Latest, to a positive exact revision.
    /// Mode preparation is validated before returning a persistable choice.
    pub fn from_entry(entry: &Entry, mode: SpatialMode) -> Result<Self, Error> {
        entry.package().processor_for(mode)?;
        Ok(Self {
            id: entry.package().metadata().id.clone(),
            revision: entry.revision(),
            rate: entry.package().sample_rate(),
            layout: entry.package().input_layout(),
            mode,
            sha256: Some(entry.package().sha256()),
        })
    }
    pub fn id(&self) -> &str {
        &self.id
    }
    pub fn revision(&self) -> u32 {
        self.revision
    }
    pub fn sample_rate(&self) -> u32 {
        self.rate
    }
    pub fn input_layout(&self) -> OutputLayout {
        self.layout
    }
    pub fn mode(&self) -> SpatialMode {
        self.mode
    }
    /// None identifies a legacy record that must be explicitly bound before use.
    pub fn package_sha256(&self) -> Option<[u8; 32]> {
        self.sha256
    }

    /// Resolve only the stored revision/topology and prepare fresh DSP history.
    /// A missing or incompatible entry fails without changing the catalog or any
    /// running processor. Legacy unbound records reject; content equality does
    /// not authenticate the original model or this record's source.
    pub fn prepare(&self, catalog: &Catalog) -> Result<SpatialProcessor, Error> {
        let digest = self.sha256.ok_or(Error::Profile)?;
        let entry = self.entry(catalog)?;
        if entry.package().sha256() != digest {
            return Err(Error::Profile);
        }
        entry.package().processor_for(self.mode)
    }

    /// Explicit migration after the caller confirms which legacy package to use.
    /// Does not write files, alter the old record or overwrite a bound digest.
    pub fn bind_legacy(&self, catalog: &Catalog) -> Result<Self, Error> {
        if self.sha256.is_some() {
            return Err(Error::Profile);
        }
        Self::from_entry(self.entry(catalog)?, self.mode)
    }

    fn entry<'a>(&self, catalog: &'a Catalog) -> Result<&'a Entry, Error> {
        catalog
            .select(
                &self.id,
                Version::Pinned(self.revision),
                self.rate,
                self.layout,
            )
            .map_err(|_| Error::Profile)
    }

    pub fn encode(&self) -> Vec<u8> {
        let mut raw = if self.sha256.is_some() {
            b"BHPXSL02"
        } else {
            b"BHPXSL01"
        }
        .to_vec();
        for word in [
            self.revision,
            self.rate,
            self.layout.channels() as u32,
            self.mode as u32,
            self.id.len() as u32,
            0,
        ] {
            raw.extend(word.to_le_bytes());
        }
        if let Some(digest) = self.sha256 {
            raw.extend(digest);
        }
        raw.extend(self.id.as_bytes());
        raw
    }

    pub fn from_bytes(raw: &[u8]) -> Result<Self, Error> {
        if !(HEADER..=MAX_SELECTION_BYTES).contains(&raw.len()) {
            return Err(Error::Profile);
        }
        let (offset, limit) = match &raw[..8] {
            b"BHPXSL01" => (HEADER, 96),
            b"BHPXSL02" => (HEADER + 32, MAX_SELECTION_BYTES),
            _ => return Err(Error::Profile),
        };
        if raw.len() < offset
            || raw.len() > limit
            || word(raw, 8) == 0
            || !matches!(word(raw, 12), 44100 | 48000 | 96000)
            || word(raw, 24) as usize != raw.len() - offset
            || word(raw, 28) != 0
        {
            return Err(Error::Profile);
        }
        let layout = match word(raw, 16) {
            2 => OutputLayout::Stereo,
            6 => OutputLayout::Surround51,
            8 => OutputLayout::Surround71,
            10 => OutputLayout::Surround514,
            _ => return Err(Error::Profile),
        };
        let mode = match word(raw, 20) {
            0 => SpatialMode::Default,
            1 if layout == OutputLayout::Stereo => SpatialMode::Front,
            2 if layout == OutputLayout::Stereo => SpatialMode::Wide,
            3 if layout == OutputLayout::Stereo => SpatialMode::Upmix,
            _ => return Err(Error::Profile),
        };
        let id = text(&raw[offset..], 64)?;
        if !id
            .bytes()
            .all(|v| v.is_ascii_alphanumeric() || b"._-".contains(&v))
        {
            return Err(Error::Profile);
        }
        Ok(Self {
            id,
            revision: word(raw, 8),
            rate: word(raw, 12),
            layout,
            mode,
            sha256: if offset == HEADER {
                None
            } else {
                Some(raw[HEADER..offset].try_into().unwrap())
            },
        })
    }

    /// Bounded to 128 bytes plus one trailing-byte check, even for endless input.
    pub fn read(reader: impl Read) -> io::Result<Self> {
        let mut raw = Vec::new();
        reader
            .take((MAX_SELECTION_BYTES + 1) as u64)
            .read_to_end(&mut raw)?;
        Self::from_bytes(&raw)
            .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "invalid HPX selection"))
    }
}
