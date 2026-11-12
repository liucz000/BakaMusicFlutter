//! Bounded MP4 metadata indexing and on-demand compressed sample reads.
//! No network, decryption, or audio decoding. The source must expose a stable
//! entity length and implement Read + Seek (a file or a range-backed adapter).
#![forbid(unsafe_code)]

mod atoms;
mod config;
mod index;
mod tables;
mod timeline;

pub use config::DtsConfig;
use std::fmt;
use std::io::{self, Read, Seek, SeekFrom};
use std::ops::Range;
pub use timeline::{PcmTimeline, PresentationSpan, SeekTarget};

#[derive(Debug)]
pub enum Error {
    Io(io::Error),
    Invalid(&'static str),
    Unsupported(&'static str),
    Limit(&'static str),
    TrackNotFound,
    AmbiguousTracks,
    BufferTooSmall { needed: usize },
}
impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io(e) => e.fmt(f),
            Self::Invalid(s) => write!(f, "invalid MP4: {s}"),
            Self::Unsupported(s) => write!(f, "unsupported MP4: {s}"),
            Self::Limit(s) => write!(f, "MP4 resource limit: {s}"),
            Self::TrackNotFound => f.write_str("supported dtsx audio track not found"),
            Self::AmbiguousTracks => f.write_str("multiple DTS UHD tracks; select a track ID"),
            Self::BufferTooSmall { needed } => write!(f, "sample buffer needs {needed} bytes"),
        }
    }
}
impl std::error::Error for Error {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::Io(e) => Some(e),
            _ => None,
        }
    }
}
impl From<io::Error> for Error {
    fn from(e: io::Error) -> Self {
        Self::Io(e)
    }
}
type Result<T> = std::result::Result<T, Error>;

#[derive(Debug, Clone, Copy)]
pub struct Limits {
    pub max_moov_bytes: usize,
    /// Accounts for moov storage, sample index, and temporary range vectors.
    pub max_metadata_bytes: usize,
    pub max_samples: usize,
    pub max_sample_bytes: usize,
    pub max_boxes: usize,
    pub max_tracks: usize,
}
impl Default for Limits {
    fn default() -> Self {
        Self {
            max_moov_bytes: 16 * 1024 * 1024,
            max_metadata_bytes: 64 * 1024 * 1024,
            max_samples: 1_000_000,
            max_sample_bytes: 1024 * 1024,
            max_boxes: 50_000,
            max_tracks: 64,
        }
    }
}

#[derive(Debug, Default, Clone, Copy)]
pub struct Options {
    pub limits: Limits,
    pub track_id: Option<u32>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Sample {
    pub offset: u64,
    pub size: u32,
    /// Decode timestamp in the track timescale, before edits.
    pub dts: u64,
    /// Composition timestamp in track ticks, shifted by the supported edit.
    /// Negative values are preroll, not unsigned wraparound.
    pub pts: i64,
    pub duration: u32,
    /// Container sync candidate only. Codec random access must be verified.
    pub is_sync: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Edit {
    pub media_time: u64,
    pub duration_movie_ticks: u64,
}

#[derive(Debug)]
pub struct Mp4Index {
    pub track_id: u32,
    pub timescale: u32,
    pub movie_timescale: u32,
    pub sample_rate_hz: u32,
    pub channels: u16,
    pub config: DtsConfig,
    pub edit: Option<Edit>,
    pub media_duration_ticks: u64,
    pub source_bytes: u64,
    pub moov_range: Range<u64>,
    samples: Vec<Sample>,
}

impl Mp4Index {
    /// Reads top-level headers and a bounded moov only, never mdat payload.
    pub fn read<R: Read + Seek>(source: &mut R, options: Options) -> Result<Self> {
        let mut budget = Budget::new(options.limits);
        let length = source.seek(SeekFrom::End(0))?;
        let mut offset = 0;
        let mut moov = None;
        let mut mdats = Vec::new();
        while offset < length {
            budget.box_seen()?;
            if length - offset < 8 {
                return Err(Error::Invalid("trailing box header"));
            }
            source.seek(SeekFrom::Start(offset))?;
            let mut header = [0; 16];
            source.read_exact(&mut header[..8])?;
            let short = u32::from_be_bytes(header[..4].try_into().unwrap());
            let (size, header_size) = match short {
                0 => (length - offset, 8_u64),
                1 => {
                    if length - offset < 16 {
                        return Err(Error::Invalid("extended box header"));
                    }
                    source.read_exact(&mut header[8..])?;
                    (u64::from_be_bytes(header[8..].try_into().unwrap()), 16)
                }
                n => (u64::from(n), 8),
            };
            let end = offset
                .checked_add(size)
                .filter(|&n| n <= length && size >= header_size)
                .ok_or(Error::Invalid("top-level box bounds"))?;
            match &header[4..8] {
                b"moov" => {
                    if moov.replace((offset..end, offset + header_size)).is_some() {
                        return Err(Error::Invalid("duplicate moov"));
                    }
                }
                b"mdat" => {
                    budget.push(&mut mdats, offset + header_size..end)?;
                }
                b"moof" => return Err(Error::Unsupported("fragmented MP4")),
                _ => {}
            }
            offset = end;
        }
        let (moov_range, payload_start) = moov.ok_or(Error::Invalid("missing moov"))?;
        if mdats.is_empty() {
            return Err(Error::Invalid("missing mdat"));
        }
        let bytes = usize::try_from(moov_range.end - payload_start)
            .map_err(|_| Error::Limit("moov size"))?;
        if bytes > options.limits.max_moov_bytes {
            return Err(Error::Limit("moov size"));
        }
        let mut metadata = Vec::new();
        budget.reserve(&mut metadata, bytes)?;
        metadata.resize(bytes, 0);
        source.seek(SeekFrom::Start(payload_start))?;
        source.read_exact(&mut metadata)?;
        let mut result = index::parse(&metadata, &mdats, options.track_id, &mut budget)?;
        result.source_bytes = length;
        result.moov_range = moov_range;
        Ok(result)
    }

    pub fn samples(&self) -> &[Sample] {
        &self.samples
    }
    pub fn max_sample_bytes(&self) -> usize {
        self.samples
            .iter()
            .map(|s| s.size as usize)
            .max()
            .unwrap_or(0)
    }

    /// Does not allocate or read adjacent samples. Caller owns source identity,
    /// cancellation, and buffer lifetime. Rebuild the index if the entity changes.
    pub fn read_sample<R: Read + Seek>(
        &self,
        source: &mut R,
        index: usize,
        output: &mut [u8],
    ) -> Result<usize> {
        let sample = self
            .samples
            .get(index)
            .ok_or(Error::Invalid("sample index"))?;
        let needed = sample.size as usize;
        if output.len() < needed {
            return Err(Error::BufferTooSmall { needed });
        }
        source.seek(SeekFrom::Start(sample.offset))?;
        source.read_exact(&mut output[..needed])?;
        Ok(needed)
    }

    /// Selects the last container sync candidate at/before this decode index.
    /// This does not supply the codec's still-unverified seek preroll strategy.
    pub fn sync_before(&self, index: usize) -> Option<usize> {
        let end = index.checked_add(1)?.min(self.samples.len());
        self.samples[..end].iter().rposition(|s| s.is_sync)
    }
}

struct Budget {
    limits: Limits,
    bytes: usize,
    boxes: usize,
}
impl Budget {
    fn new(limits: Limits) -> Self {
        Self {
            limits,
            bytes: 0,
            boxes: 0,
        }
    }
    fn box_seen(&mut self) -> Result<()> {
        self.boxes = self.boxes.checked_add(1).ok_or(Error::Limit("box count"))?;
        if self.boxes > self.limits.max_boxes {
            return Err(Error::Limit("box count"));
        }
        Ok(())
    }
    fn reserve<T>(&mut self, vec: &mut Vec<T>, additional: usize) -> Result<()> {
        // Charge the requested element storage even if the allocator happens to
        // reuse capacity. This conservatively bounds all construction vectors.
        let bytes = additional
            .checked_mul(std::mem::size_of::<T>())
            .ok_or(Error::Limit("metadata size"))?;
        self.bytes = self
            .bytes
            .checked_add(bytes)
            .filter(|&n| n <= self.limits.max_metadata_bytes)
            .ok_or(Error::Limit("metadata size"))?;
        vec.try_reserve_exact(additional)
            .map_err(|_| Error::Limit("metadata allocation"))
    }

    fn push<T>(&mut self, vec: &mut Vec<T>, value: T) -> Result<()> {
        if vec.len() == vec.capacity() {
            // Charge each new capacity increment; geometric growth avoids a
            // reallocation for every top-level mdat or track.
            let additional = vec.capacity().max(4);
            self.reserve(vec, additional)?;
        }
        vec.push(value);
        Ok(())
    }
}
