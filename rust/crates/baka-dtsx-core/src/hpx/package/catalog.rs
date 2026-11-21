//! Caller-owned model revisions, resolved before playback. No filesystem lookup,
//! authenticity claim or automatic downgrade is implied by registration.
use super::Package;
use crate::OutputLayout;
use std::fmt;

pub const MAX_ENTRIES: usize = 32;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Version {
    Latest,
    Pinned(u32),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    InvalidRevision,
    Duplicate,
    Full,
    NotFound,
    Incompatible,
}
impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::InvalidRevision => "HPX model revision must be positive",
            Self::Duplicate => "duplicate HPX model revision and topology",
            Self::Full => "HPX model catalog is full",
            Self::NotFound => "HPX model ID or revision not found",
            Self::Incompatible => "HPX model revision has no matching rate/layout",
        })
    }
}
impl std::error::Error for Error {}

#[derive(Debug)]
pub struct Entry {
    revision: u32,
    package: Package,
}
impl Entry {
    pub fn revision(&self) -> u32 {
        self.revision
    }
    pub fn package(&self) -> &Package {
        &self.package
    }
}

/// At most 32 already-validated packages. Registration/preparation can allocate;
/// do not perform them in an audio callback. Entries cannot be replaced in place.
#[derive(Debug, Default)]
pub struct Catalog {
    entries: Vec<Entry>,
}
impl Catalog {
    pub fn entries(&self) -> &[Entry] {
        &self.entries
    }

    /// Revisions are caller-declared positive integers, separate from wire format
    /// versions. A revision may have one package per rate/layout. Failed inserts
    /// leave all registered packages and their order unchanged.
    pub fn insert(&mut self, revision: u32, package: Package) -> Result<(), Error> {
        if revision == 0 {
            return Err(Error::InvalidRevision);
        }
        if self.entries.iter().any(|entry| {
            entry.revision == revision
                && entry.package.metadata().id == package.metadata().id
                && entry.package.sample_rate() == package.sample_rate()
                && entry.package.input_layout() == package.input_layout()
        }) {
            return Err(Error::Duplicate);
        }
        if self.entries.len() == MAX_ENTRIES {
            return Err(Error::Full);
        }
        self.entries.push(Entry { revision, package });
        Ok(())
    }

    /// Latest first chooses the highest revision for the exact ID, then requires
    /// its exact rate/layout. Missing topology never selects an older revision.
    /// Pinning allows an explicit rollback. No alias, resampling or layout fallback.
    pub fn select(
        &self,
        id: &str,
        version: Version,
        sample_rate: u32,
        layout: OutputLayout,
    ) -> Result<&Entry, Error> {
        let revision = match version {
            Version::Pinned(0) => return Err(Error::InvalidRevision),
            Version::Pinned(revision) => revision,
            Version::Latest => self
                .entries
                .iter()
                .filter(|entry| entry.package.metadata().id == id)
                .map(|entry| entry.revision)
                .max()
                .ok_or(Error::NotFound)?,
        };
        let mut found = false;
        for entry in &self.entries {
            if entry.package.metadata().id == id && entry.revision == revision {
                found = true;
                if entry.package.sample_rate() == sample_rate
                    && entry.package.input_layout() == layout
                {
                    return Ok(entry);
                }
            }
        }
        Err(if found {
            Error::Incompatible
        } else {
            Error::NotFound
        })
    }
}
