//! ACE access-unit headers and stream boundaries for the validated UHD P2 path.
//! Payloads are still compressed.

use crate::bits::Bits;
use std::fmt;

const MAX_STREAMS: usize = 6;
const MAX_FRAME_BYTES: usize = 65535;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AceStreamKind {
    Lfe,
    Mono,
    Stereo,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AceStream<'a> {
    pub kind: AceStreamKind,
    /// None for LFE. Other modes are transmitted two-bit values, not Hz.
    pub bandwidth_mode: Option<u8>,
    pub payload: &'a [u8],
}

impl AceStream<'_> {
    pub fn channels(&self) -> u8 {
        if self.kind == AceStreamKind::Stereo {
            2
        } else {
            1
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AceFrameInfo {
    pub is_sync: bool,
    pub sample_rate_hz: u32,
    pub samples_per_frame: u32,
    pub deemphasis: bool,
    pub streamset_id: u32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AceFrame<'a> {
    pub info: AceFrameInfo,
    /// Header bits before byte alignment. Payloads begin at ceil(bits / 8).
    pub header_bits: usize,
    pub has_padding: bool,
    pub padding: &'a [u8],
    streams: [AceStream<'a>; MAX_STREAMS],
    stream_count: usize,
}

impl<'a> AceFrame<'a> {
    pub fn streams(&self) -> &[AceStream<'a>] {
        &self.streams[..self.stream_count]
    }
    pub fn channels(&self) -> u8 {
        self.streams().iter().map(AceStream::channels).sum()
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AceError {
    NeedMoreData { minimum_bytes: usize },
    NeedRandomAccess,
    InvalidField(&'static str),
    UnsupportedField { field: &'static str, value: u32 },
}

impl fmt::Display for AceError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NeedMoreData { minimum_bytes } => {
                write!(f, "ACE needs at least {minimum_bytes} bytes")
            }
            Self::NeedRandomAccess => f.write_str("ACE sync frame required"),
            Self::InvalidField(field) => write!(f, "invalid ACE {field}"),
            Self::UnsupportedField { field, value } => {
                write!(f, "unsupported ACE {field}: {value}")
            }
        }
    }
}
impl std::error::Error for AceError {}
impl From<usize> for AceError {
    fn from(minimum_bytes: usize) -> Self {
        Self::NeedMoreData { minimum_bytes }
    }
}

#[derive(Debug, Clone, Copy)]
struct Config {
    kind: AceStreamKind,
    bandwidth_mode: Option<u8>,
}
const EMPTY_CONFIG: Config = Config {
    kind: AceStreamKind::Mono,
    bandwidth_mode: None,
};

#[derive(Debug, Clone, Copy)]
struct State {
    info: AceFrameInfo,
    configs: [Config; MAX_STREAMS],
    count: usize,
}

/// One parser per playback session. Does not allocate during parsing.
#[derive(Debug, Clone, Default)]
pub struct AceFrameParser {
    previous: Option<State>,
}

#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(Config {
    kind,
    bandwidth_mode
});
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(State {
    info,
    configs,
    count
});
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(AceFrameParser { previous });

impl AceFrameParser {
    pub fn new() -> Self {
        Self::default()
    }
    pub fn reset(&mut self) {
        self.previous = None;
    }

    /// Parse one complete ACE access unit supplied by the UHD frame parser.
    /// Extra bytes, when permitted by has_padding, are its opaque trailer.
    /// Do not pass concatenated units or use padding to locate the next unit.
    /// Incomplete required payload preserves previous state for a retry;
    /// invalid/unsupported input invalidates inherited stream configuration.
    pub fn parse<'a>(&mut self, input: &'a [u8]) -> Result<AceFrame<'a>, AceError> {
        match parse(input, self.previous) {
            Ok((frame, state)) => {
                self.previous = Some(state);
                Ok(frame)
            }
            Err(error) => {
                if !matches!(error, AceError::NeedMoreData { .. }) {
                    self.reset();
                }
                Err(error)
            }
        }
    }
}

// ACE unary codes count the selected bit to an opposite terminator, with no
// terminator for the maximum value. This differs from the UHD length selector.
fn unary(bits: &mut Bits<'_>, alphabet: u32, counted_bit: u32) -> Result<u32, AceError> {
    let mut value = 0;
    while value + 1 < alphabet && bits.read(1)? == counted_bit {
        value += 1;
    }
    Ok(value)
}

fn vlc(bits: &mut Bits<'_>, widths: &[u8], field: &'static str) -> Result<u32, AceError> {
    let index = unary(bits, widths.len() as u32, 0)? as usize;
    let lower: u32 = widths[..index].iter().map(|&n| 1_u32 << n).sum();
    let total: u32 = widths.iter().map(|&n| 1_u32 << n).sum();
    let value = lower + bits.read(widths[index])?;
    // The final two values are reserved escape selectors and are unsupported.
    if value >= total - 2 {
        return Err(AceError::UnsupportedField { field, value });
    }
    Ok(value)
}

fn limits(bits: &mut Bits<'_>) -> Result<u32, AceError> {
    let mut value = 0;
    for width in [1, 1, 2, 2, 2, 4, 4, 16] {
        let part = bits.read(width)?;
        value += part;
        if part < (1 << width) - 1 {
            break;
        }
    }
    Ok(value)
}

fn lfe_size(bits: &mut Bits<'_>) -> Result<usize, AceError> {
    let first = bits.read(5)?;
    let mut value = first;
    if first >= 24 {
        value = 24 + ((first - 24) << 5) + bits.read(5)?;
    }
    if value == 279 {
        value += bits.read(22)?;
    }
    Ok(value as usize)
}

fn composition(bits: &mut Bits<'_>) -> Result<([Config; MAX_STREAMS], usize), AceError> {
    // LFE, mono and stereo stream counts. Explicit compositions
    // need separate LFE channel-count validation and are not enabled yet.
    const COUNTS: [(usize, usize, usize); 10] = [
        (0, 1, 0),
        (0, 0, 1),
        (1, 1, 2),
        (1, 1, 3),
        (1, 1, 5),
        (0, 1, 2),
        (0, 0, 4),
        (1, 1, 4),
        (1, 2, 3),
        (1, 2, 4),
    ];
    let code = limits(bits)?;
    if code == 10 {
        return Err(AceError::UnsupportedField {
            field: "explicit_composition",
            value: code,
        });
    }
    let &(lfe, mono, stereo) = COUNTS
        .get(code as usize)
        .ok_or(AceError::InvalidField("composition"))?;
    let count = lfe + mono + stereo;
    if count > MAX_STREAMS {
        return Err(AceError::UnsupportedField {
            field: "stream_count",
            value: count as u32,
        });
    }
    let mut configs = [EMPTY_CONFIG; MAX_STREAMS];
    for (i, config) in configs[..count].iter_mut().enumerate() {
        config.kind = if i < lfe {
            AceStreamKind::Lfe
        } else if i < lfe + mono {
            AceStreamKind::Mono
        } else {
            AceStreamKind::Stereo
        };
    }
    if mono + stereo == 1 {
        let mode = bits.read(2)? as u8;
        configs[lfe].bandwidth_mode = Some(mode);
    } else if bits.read(1)? == 0 {
        let mono_mode = bits.read(2)? as u8;
        let stereo_mode = bits.read(2)? as u8;
        for (i, config) in configs[lfe..count].iter_mut().enumerate() {
            config.bandwidth_mode = Some(if i < mono { mono_mode } else { stereo_mode });
        }
    } else {
        for config in &mut configs[lfe..count] {
            config.bandwidth_mode = Some(bits.read(2)? as u8);
        }
    }
    Ok((configs, count))
}

fn parse(input: &[u8], previous: Option<State>) -> Result<(AceFrame<'_>, State), AceError> {
    if input.len() > MAX_FRAME_BYTES {
        return Err(AceError::InvalidField("frame_size"));
    }
    let mut bits = Bits::new(input, 0);
    let is_sync = bits.read(1)? != 0;
    let (sample_rate_hz, samples_per_frame, deemphasis) = if is_sync {
        let emphasis = unary(&mut bits, 4, 1)?;
        if emphasis > 1 {
            return Err(AceError::UnsupportedField {
                field: "deemphasis",
                value: emphasis,
            });
        }
        let duration_index = unary(&mut bits, 3, 0)?;
        if duration_index != 0 {
            return Err(AceError::UnsupportedField {
                field: "duration_index",
                value: duration_index,
            });
        }
        let rate_index = unary(&mut bits, 3, 0)?;
        let rate = match rate_index {
            0 => 48000,
            1 => 44100,
            _ => {
                return Err(AceError::UnsupportedField {
                    field: "rate_index",
                    value: rate_index,
                });
            }
        };
        (rate, 1024, emphasis == 0)
    } else {
        let p = previous.ok_or(AceError::NeedRandomAccess)?.info;
        (p.sample_rate_hz, p.samples_per_frame, p.deemphasis)
    };
    let set_count = vlc(&mut bits, &[0, 4, 10], "streamset_count_escape")? + 1;
    if set_count != 1 {
        return Err(AceError::UnsupportedField {
            field: "streamset_count",
            value: set_count,
        });
    }
    let has_padding = bits.read(1)? != 0;
    let streamset_id = vlc(&mut bits, &[0, 2, 4], "streamset_id_escape")?;
    let (configs, count) =
        match previous.filter(|p| !is_sync && p.info.streamset_id == streamset_id) {
            Some(p) => (p.configs, p.count),
            None => composition(&mut bits)?,
        };
    let mut sizes = [0_usize; MAX_STREAMS];
    for (config, size) in configs[..count].iter().zip(&mut sizes[..count]) {
        *size = if config.kind == AceStreamKind::Lfe {
            lfe_size(&mut bits)?
        } else {
            vlc(&mut bits, &[2, 7, 9, 13], "payload_size_escape")? as usize
        };
    }
    let header_bits = bits.position;
    let mut offset = header_bits.div_ceil(8);
    let mut streams = [AceStream {
        kind: AceStreamKind::Mono,
        bandwidth_mode: None,
        payload: &[],
    }; MAX_STREAMS];
    for i in 0..count {
        let end = offset
            .checked_add(sizes[i])
            .filter(|&n| n <= MAX_FRAME_BYTES)
            .ok_or(AceError::InvalidField("payload_size"))?;
        let payload = input
            .get(offset..end)
            .ok_or(AceError::NeedMoreData { minimum_bytes: end })?;
        streams[i] = AceStream {
            kind: configs[i].kind,
            bandwidth_mode: configs[i].bandwidth_mode,
            payload,
        };
        offset = end;
    }
    let padding = &input[offset..];
    if !has_padding && !padding.is_empty() {
        return Err(AceError::InvalidField("unflagged_trailer"));
    }
    let info = AceFrameInfo {
        is_sync,
        sample_rate_hz,
        samples_per_frame,
        deemphasis,
        streamset_id,
    };
    Ok((
        AceFrame {
            info,
            header_bits,
            has_padding,
            padding,
            streams,
            stream_count: count,
        },
        State {
            info,
            configs,
            count,
        },
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lfe_size_boundaries_include_the_base_offset() {
        for (bytes, expected) in [
            ([0x00, 0, 0, 0], 0),
            ([0xb8, 0, 0, 0], 23),
            ([0xc0, 0, 0, 0], 24),
            ([0xff, 0x80, 0, 0], 278),
            ([0xff, 0xc0, 0, 0], 279),
            ([0xff, 0xc0, 0, 5], 284),
        ] {
            assert_eq!(lfe_size(&mut Bits::new(&bytes, 0)), Ok(expected));
        }
        assert!(matches!(
            lfe_size(&mut Bits::new(&[0xff, 0xc0], 0)),
            Err(AceError::NeedMoreData { minimum_bytes: 4 })
        ));
    }
}
