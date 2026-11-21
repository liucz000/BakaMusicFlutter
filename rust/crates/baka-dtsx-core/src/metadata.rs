//! Full-channel-mix metadata. Parsing preserves controls; it does not apply them.
use crate::bits::Bits;
use std::fmt;

mod routing;
pub use routing::{Speaker, SpeakerLayout, SpeakerRoute, SpeakerRouting};
mod object_list;
pub use object_list::MetadataObjectList;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MetadataError {
    NeedMoreData { minimum_bytes: usize },
    InvalidField(&'static str),
    UnsupportedField { field: &'static str, value: u32 },
    ChannelMismatch,
}
impl From<usize> for MetadataError {
    fn from(minimum_bytes: usize) -> Self {
        Self::NeedMoreData { minimum_bytes }
    }
}
impl fmt::Display for MetadataError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "full-channel-mix metadata: {self:?}")
    }
}
impl std::error::Error for MetadataError {}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Representation {
    Channels,
    Matrix2d,
    Matrix3d,
    Binaural,
}

/// Transmitted values in 2.x, 5.x, 7.x, 11.x order. None means inherit the next
/// larger layout; all absent means renderer-derived scaling, NOT forced unity.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PresentationScales(pub [Option<i8>; 4]);
impl PresentationScales {
    /// Resolved dB, retaining None for the default/derived-scale sentinel.
    pub fn inherited_db(self) -> [Option<i8>; 4] {
        let mut result = self.0;
        for i in (0..3).rev() {
            result[i] = result[i].or(result[i + 1]);
        }
        result
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DrcCurve {
    Preset(u8),
    /// Packed 15-bit custom curve; retained for the later dynamics processor.
    Custom(u16),
}
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct DrcProfile {
    pub curve: Option<DrcCurve>,
    /// Six transmitted table indices, not time constants in milliseconds.
    pub smoothing: Option<[u8; 6]>,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct StaticLoudness {
    pub measurement_code: u8,
    pub measurement_type: u8,
    pub profiles: [DrcProfile; 3],
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ObjectGain {
    pub present: bool,
    /// None means no update; Some(0) is a transmitted zero scale. These differ.
    pub update: Option<u8>,
}

/// One exception matrix, in ascending mask order with left before right.
/// Coefficients are signed SCALE TABLE INDICES (-60..60), not linear gains.
/// Index zero denotes no contribution. Source rows exclude both LFE groups.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RenderingException {
    pub destination: SpeakerLayout,
    pub extend_to_superset: bool,
    pub signed: bool,
    coefficients: [[i8; 32]; 10],
    source_channels: usize,
}
impl RenderingException {
    pub fn coefficients(&self, source: usize) -> Option<&[i8]> {
        (source < self.source_channels)
            .then(|| &self.coefficients[source][..self.destination.channels()])
    }
    pub fn source_channels(&self) -> usize {
        self.source_channels
    }
}

/// One sync-frame metadata chunk for presentation 0 / full mix object 256.
/// Supports up to 10 input channels, one LFE. It owns bounded metadata only;
/// it performs no gain, dynamics, matrix decoding, or object rendering.
/// Non-sync frames inherit the last successfully parsed metadata in the caller.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FullChannelMixMetadata {
    pub representation: Representation,
    pub layout_index: u8,
    pub layout: SpeakerLayout,
    pub scales: PresentationScales,
    pub loudness: Option<StaticLoudness>,
    pub gain: ObjectGain,
    pub reuse_exceptions_for_same_mask: bool,
    pub smoothing_present: bool,
    pub smoothing_update: Option<u8>,
    /// End of known syntax. Remaining chunk bits are reserved/alignment/CRC,
    /// skipped as specified, not interpreted as additional audio or metadata.
    pub syntax_bits: usize,
    exceptions: [Option<RenderingException>; 4],
    exception_count: usize,
}
impl FullChannelMixMetadata {
    pub fn exceptions(&self) -> impl ExactSizeIterator<Item = &RenderingException> {
        self.exceptions[..self.exception_count]
            .iter()
            .map(|entry| entry.as_ref().unwrap())
    }

    /// Parse an entire metadata chunk extracted by FrameParser on a sync frame.
    /// Errors publish no partial metadata. Layout 8 is unsupported;
    /// use an explicit speaker mask when available.
    pub fn parse(input: &[u8]) -> Result<Self, MetadataError> {
        if input.len() > 32767 {
            return Err(MetadataError::InvalidField("chunk size"));
        }
        let mut bits = Bits::new(input, 0);
        let id = bits.read(8)?;
        if id != 1 {
            return Err(unsupported("chunk ID", id));
        }
        let presentation = bits.variable([0, 2, 4, 4])?;
        if presentation != 0 {
            return Err(unsupported("presentation", presentation));
        }
        let mut scales = PresentationScales([None; 4]);
        for scale in scales.0.iter_mut().rev() {
            if bits.read(1)? != 0 {
                *scale = Some(bits.read(5)? as i8 - 25);
            }
        }
        let loudness = if bits.read(1)? != 0 {
            Some(read_loudness(&mut bits)?)
        } else {
            None
        };
        let representation = match bits.read(3)? {
            0 => Representation::Channels,
            1 => Representation::Matrix2d,
            2 => Representation::Matrix3d,
            3 => Representation::Binaural,
            value => return Err(unsupported("representation", value)),
        };
        let layout_index = if representation == Representation::Binaural {
            1
        } else {
            bits.read(4)? as u8
        };
        let layout = match layout_index {
            14 => SpeakerLayout::new(bits.read(16)?)?,
            15 => SpeakerLayout::new(bits.read(32)?)?,
            index => SpeakerLayout::from_index(index)?,
        };
        if layout.channels() > 10 || (layout.mask() & 0x1008).count_ones() > 1 {
            return Err(unsupported("input speaker mask", layout.mask()));
        }
        let has_exceptions = layout_index > 1 && bits.read(1)? != 0;
        let present = bits.read(1)? != 0;
        let gain = ObjectGain {
            present,
            update: if present && bits.read(1)? != 0 {
                Some(read_scale(&mut bits)?)
            } else {
                None
            },
        };
        let mut result = Self {
            representation,
            layout_index,
            layout,
            scales,
            loudness,
            gain,
            reuse_exceptions_for_same_mask: false,
            smoothing_present: false,
            smoothing_update: None,
            syntax_bits: 0,
            exceptions: std::array::from_fn(|_| None),
            exception_count: 0,
        };
        if has_exceptions {
            result.read_exceptions(&mut bits)?;
            result.smoothing_present = bits.read(1)? != 0;
            if result.smoothing_present && bits.read(1)? != 0 {
                result.smoothing_update = Some(bits.read(5)? as u8);
            }
        }
        result.syntax_bits = bits.position;
        if input.len() * 8 - bits.position > 256 {
            return Err(MetadataError::InvalidField(
                "reserved tail exceeds 256 bits",
            ));
        }
        Ok(result)
    }

    fn read_exceptions(&mut self, bits: &mut Bits<'_>) -> Result<(), MetadataError> {
        let fullband_mask = self.layout.mask() & !0x1008;
        self.reuse_exceptions_for_same_mask = fullband_mask != 0 && bits.read(1)? != 0;
        self.exception_count = bits.read(2)? as usize + 1;
        let source_channels =
            self.layout.channels() - (self.layout.mask() & 0x1008).count_ones() as usize;
        for target in &mut self.exceptions[..self.exception_count] {
            let signed = bits.read(1)? != 0;
            // The selector chooses a width without a cumulative numeric base.
            let mut index = 0;
            while index < 3 && bits.read(1)? != 0 {
                index += 1;
            }
            let destination = SpeakerLayout::new(bits.read([12, 16, 20, 32][index])?)?;
            if destination.mask() & 0x1008 != 0 {
                return Err(unsupported("LFE rendering exception", destination.mask()));
            }
            let extend_to_superset = bits.read(1)? != 0;
            let mut exception = RenderingException {
                destination,
                extend_to_superset,
                signed,
                coefficients: [[0; 32]; 10],
                source_channels,
            };
            for row in &mut exception.coefficients[..source_channels] {
                let contributions = bits.read(destination.channels() as u8)?;
                for (channel, coefficient) in row[..destination.channels()].iter_mut().enumerate() {
                    if contributions & (1 << channel) != 0 {
                        let negative = signed && bits.read(1)? != 0;
                        let code = read_scale(bits)? as i8;
                        *coefficient = if negative { -code } else { code };
                    }
                }
            }
            *target = Some(exception);
        }
        Ok(())
    }
}

fn read_scale(bits: &mut Bits<'_>) -> Result<u8, MetadataError> {
    let code = bits.read(6)? as u8;
    if code > 60 {
        return Err(MetadataError::InvalidField("scale index"));
    }
    Ok(code)
}
fn read_loudness(bits: &mut Bits<'_>) -> Result<StaticLoudness, MetadataError> {
    let mut result = StaticLoudness {
        measurement_code: bits.read(6)? as u8,
        measurement_type: bits.read(2)? as u8,
        profiles: [DrcProfile::default(); 3],
    };
    for profile in &mut result.profiles {
        if bits.read(1)? != 0 {
            profile.curve = Some(match bits.read(4)? as u8 {
                15 => DrcCurve::Custom(bits.read(15)? as u16),
                index => DrcCurve::Preset(index),
            });
        }
        if bits.read(1)? != 0 {
            let mut values = [0; 6];
            for value in &mut values {
                *value = bits.read(6)? as u8;
            }
            profile.smoothing = Some(values);
        }
    }
    Ok(result)
}
fn unsupported(field: &'static str, value: u32) -> MetadataError {
    MetadataError::UnsupportedField { field, value }
}

#[cfg(test)]
mod tests;
