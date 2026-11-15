//! Sequential full-channel-mix UHD to stereo or discrete PCM at 48 kHz.
use crate::{
    AceAudioDecoder, AceAudioError, AceAudioPlanes, AceFrameParser, FrameParser,
    FullChannelMixMetadata, MetadataError, ParseError, Representation, Speaker, SpeakerLayout,
    SpeakerRouting,
};
use std::fmt;

mod limiter;
mod output;
pub use output::{MultichannelPcm, OutputLayout};
#[cfg(feature = "seek-research")]
pub mod research;
type Block = [[f32; 256]; 2];
// The specified default matrix uses decimal 0.7071, not sqrt(1/2).
const DOWNMIX_GAIN: f32 = f32::from_bits(0x3f350481);
pub type StereoPcm = [[f32; 1024]; 2];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PcmError {
    NeedReset,
    Transport(ParseError),
    Audio(AceAudioError),
    Metadata(MetadataError),
    UnsupportedConfiguration,
    UnsupportedMetadata,
    ConfigurationChanged,
    IncompletePacket,
    NonFiniteAudio,
    OutputBuffer,
}
impl fmt::Display for PcmError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "PCM {self:?}")
    }
}
impl std::error::Error for PcmError {}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PcmFrame {
    /// Successful input call count since reset, not a presentation timestamp.
    pub index: u64,
    pub sample_rate_hz: u32,
    pub samples_per_channel: usize,
    pub source_layout: SpeakerLayout,
    pub output_layout: OutputLayout,
    pub is_sync: bool,
}

#[derive(Debug, Clone)]
struct Mixer {
    weights: [[f32; 2]; 10],
    gain: f32,
    previous_gain: f32,
    delayed: Block,
    limiter: limiter::Limiter,
    #[cfg(feature = "seek-research")]
    captured: StereoPcm,
    #[cfg(feature = "seek-research")]
    capture_only: bool,
}
// Only these fields affect future limiter inputs. The limiter is replayed
// separately in order; captured is scratch and capture_only selects the tap.
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(Mixer { weights, gain, previous_gain, delayed }
    ignore { limiter, captured, capture_only });
impl Mixer {
    fn new(layout: SpeakerLayout) -> Result<Self, PcmError> {
        if !matches!(layout.mask(), 0xf | 0x802f) {
            return Err(PcmError::UnsupportedConfiguration);
        }
        let mut weights = [[0.; 2]; 10];
        for (row, speaker) in weights.iter_mut().zip(layout.speakers()) {
            use Speaker::*;
            *row = match speaker {
                C => [DOWNMIX_GAIN, DOWNMIX_GAIN],
                L => [1., 0.],
                R => [0., 1.],
                Ls | Lh | Lhr => [DOWNMIX_GAIN, 0.],
                Rs | Rh | Rhr => [0., DOWNMIX_GAIN],
                Lfe1 => [0., 0.],
                _ => return Err(PcmError::UnsupportedConfiguration),
            };
        }
        let power = (0..2)
            .map(|c| {
                weights
                    .iter()
                    .fold(0.0_f32, |sum, row| sum + row[c] * row[c])
            })
            .fold(1.0_f32, f32::max);
        let normalization = libm::sqrtf(power);
        for row in &mut weights {
            for value in row {
                *value /= normalization;
            }
        }
        let db = libm::log10f(normalization + 1e-10) * 20.0;
        Ok(Self {
            weights,
            gain: libm::powf(10., db * 0.05),
            previous_gain: 0.,
            delayed: [[0.; 256]; 2],
            limiter: limiter::Limiter::default(),
            #[cfg(feature = "seek-research")]
            captured: [[0.; 1024]; 2],
            #[cfg(feature = "seek-research")]
            capture_only: false,
        })
    }

    fn process(&mut self, planes: &AceAudioPlanes, order: &[usize], output: &mut StereoPcm) {
        for offset in (0..1024).step_by(256) {
            let mut mixed = [[0.; 256]; 2];
            for (&source, weights) in order.iter().zip(&self.weights) {
                for i in 0..256 {
                    let value = round_i24(planes[source][offset + i]);
                    for channel in 0..2 {
                        if weights[channel] != 0. {
                            mixed[channel][i] += value * weights[channel];
                        }
                    }
                }
            }
            apply_gain(&mut self.delayed, self.previous_gain, self.gain);
            self.previous_gain = self.gain;
            #[cfg(feature = "seek-research")]
            for (capture, input) in self.captured.iter_mut().zip(&self.delayed) {
                capture[offset..offset + 256].copy_from_slice(input);
            }
            #[cfg(feature = "seek-research")]
            if self.capture_only {
                self.delayed = mixed;
                continue;
            }
            let mut limited = [[0.; 256]; 2];
            self.limiter.process(&self.delayed, &mut limited);
            self.delayed = mixed;
            for (destination, plane) in output.iter_mut().zip(limited) {
                for (sample, value) in destination[offset..offset + 256].iter_mut().zip(plane) {
                    *sample = truncate_i24(value);
                }
            }
        }
    }
}

// Decompose the scaled f32 into its integer and fractional parts, then round
// half away from zero. Clipping to integer endpoints first is equivalent to
// the original f64 half-unit bias followed by clipping, without f64 arithmetic.
fn round_i24(value: f32) -> f32 {
    let scaled = (value * 8_388_608.).clamp(-8_388_608., 8_388_607.);
    let integer = scaled as i32;
    let fraction = scaled - integer as f32;
    let rounded = integer + i32::from(fraction >= 0.5) - i32::from(fraction <= -0.5);
    rounded as f32 * (1. / 8_388_608.)
}
fn truncate_i24(value: f32) -> f32 {
    ((value * 8_388_608.) as i32).clamp(-8_388_608, 8_388_607) as f32 * (1. / 8_388_608.)
}
fn apply_gain(block: &mut Block, old: f32, new: f32) {
    let step = (new - old) / 256.;
    let twice = step + step;
    let four = twice + twice;
    let first = old + step;
    let initial = [first, old + twice, first + twice, old + four];
    for plane in block {
        let mut gains = initial;
        for group in plane.as_chunks_mut::<4>().0.iter_mut() {
            for (value, gain) in group.iter_mut().zip(&mut gains) {
                *value *= *gain;
                *gain += four;
            }
        }
    }
}

/// One stable 5.1 or 5.1.4 full mix, virtualizer/loudness/DRC disabled.
/// Consumes complete original UHD packets only. Includes synthesis, metadata
/// routing. Default stereo adds 24-bit conversion, mixing, block delay and the
/// look-ahead limiter. Native output preserves discrete channels with the same
/// Q23 conversion and delay, with independent per-channel limiting.
/// Histories are retained across sync frames. Reset clears every history but
/// does not make an arbitrary sync frame an accurate seek point.
///
/// Output retains 1024 samples per packet, including startup delay;
/// there is no trimming, timestamp assignment or EOF/drain contract here yet.
/// Optional gain/scaling/rendering metadata is rejected, never silently ignored.
#[derive(Debug)]
pub struct PcmDecoder {
    output_layout: OutputLayout,
    transport: FrameParser,
    headers: AceFrameParser,
    audio: AceAudioDecoder,
    metadata: Option<FullChannelMixMetadata>,
    mixer: Option<Mixer>,
    native: Option<output::NativeOutput>,
    failed: bool,
}

/// Opaque in-memory state before the next UHD unit. Includes the limiter and all
/// prediction/filter histories, but no compressed input or completed PCM.
/// Bind this to the source entity in the caller, or use DecoderSession's checked
/// checkpoint API. It is not a portable/persistent serialization format.
#[derive(Debug, Clone)]
pub struct PcmCheckpoint {
    output_layout: OutputLayout,
    transport: FrameParser,
    headers: AceFrameParser,
    audio: crate::ace_audio::AceAudioCheckpoint,
    metadata: Option<FullChannelMixMetadata>,
    mixer: Option<Mixer>,
    native: Option<output::NativeOutput>,
    frame_index: u64,
}
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(PcmCheckpoint {
    output_layout,
    transport,
    headers,
    audio,
    metadata,
    mixer,
    native,
    frame_index
});
impl PcmCheckpoint {
    pub fn output_layout(&self) -> OutputLayout {
        self.output_layout
    }
    #[cfg(feature = "seek-research")]
    pub(crate) fn packetizer(&self) -> FrameParser {
        self.transport.clone()
    }
    /// Conservative logical upper bound, for reserving a checkpoint cache before
    /// decoding. Excludes allocator bookkeeping, as does storage_bytes().
    pub const fn maximum_storage_bytes() -> usize {
        std::mem::size_of::<Self>() + crate::ace_audio::AceAudioCheckpoint::maximum_heap_bytes()
    }
    pub fn frame_index(&self) -> u64 {
        self.frame_index
    }
    /// Logical retained storage, including active substream histories, excluding
    /// allocator bookkeeping. Scratch planes are not retained.
    pub fn storage_bytes(&self) -> usize {
        std::mem::size_of::<Self>() + self.audio.heap_bytes()
    }
}
impl Default for PcmDecoder {
    fn default() -> Self {
        Self {
            output_layout: OutputLayout::Stereo,
            transport: FrameParser::new(),
            headers: AceFrameParser::new(),
            audio: AceAudioDecoder::new(),
            metadata: None,
            mixer: None,
            native: None,
            failed: false,
        }
    }
}
impl PcmDecoder {
    pub fn new() -> Self {
        Self::default()
    }
    pub fn with_output_layout(output_layout: OutputLayout) -> Self {
        Self {
            output_layout,
            ..Self::default()
        }
    }
    pub fn output_layout(&self) -> OutputLayout {
        self.output_layout
    }
    pub fn reset(&mut self) {
        *self = Self::with_output_layout(self.output_layout);
    }
    pub fn needs_reset(&self) -> bool {
        self.failed
    }
    pub fn checkpoint(&self) -> Result<PcmCheckpoint, PcmError> {
        if self.failed {
            return Err(PcmError::NeedReset);
        }
        Ok(PcmCheckpoint {
            output_layout: self.output_layout,
            transport: self.transport.clone(),
            headers: self.headers.clone(),
            audio: self.audio.checkpoint(),
            metadata: self.metadata.clone(),
            mixer: self.mixer.clone(),
            native: self.native.clone(),
            frame_index: self.audio.frame_index(),
        })
    }
    /// Restore a checkpoint from the same unchanged source, clearing any failed
    /// state and restoring its output layout. The caller must resume exactly at
    /// its next compressed unit and use a buffer for that layout.
    pub fn restore(&mut self, checkpoint: &PcmCheckpoint) {
        self.output_layout = checkpoint.output_layout;
        self.transport = checkpoint.transport.clone();
        self.headers = checkpoint.headers.clone();
        self.audio.restore(&checkpoint.audio);
        self.metadata = checkpoint.metadata.clone();
        self.mixer = checkpoint.mixer.clone();
        self.native = checkpoint.native.clone();
        self.failed = false;
    }
    /// Legacy stereo buffer. Native decoders return OutputBuffer without
    /// consuming input; use decode_planar_into for a native output layout.
    pub fn decode_into(
        &mut self,
        input: &[u8],
        output: &mut StereoPcm,
    ) -> Result<PcmFrame, PcmError> {
        self.decode_to(input, output)
    }
    /// On decode errors output remains unchanged and reset is required.
    /// The returned output_layout identifies the active planes and their order.
    pub fn decode_planar_into(
        &mut self,
        input: &[u8],
        output: &mut MultichannelPcm,
    ) -> Result<PcmFrame, PcmError> {
        self.decode_to(input, output)
    }
    pub(crate) fn decode_to(
        &mut self,
        input: &[u8],
        output: &mut [[f32; 1024]],
    ) -> Result<PcmFrame, PcmError> {
        if self.failed {
            return Err(PcmError::NeedReset);
        }
        if output.len() < self.output_layout.channels() {
            return Err(PcmError::OutputBuffer);
        }
        match self.decode(input, output) {
            Ok(frame) => Ok(frame),
            Err(error) => {
                self.failed = true;
                Err(error)
            }
        }
    }
    fn decode(&mut self, input: &[u8], output: &mut [[f32; 1024]]) -> Result<PcmFrame, PcmError> {
        let frame = self.transport.parse(input).map_err(PcmError::Transport)?;
        if frame.consumed != input.len() {
            return Err(PcmError::IncompletePacket);
        }
        if frame.parameters.sample_rate_hz != 48000 || frame.parameters.samples_per_frame != 1024 {
            return Err(PcmError::UnsupportedConfiguration);
        }
        if frame.is_sync {
            let metadata =
                FullChannelMixMetadata::parse(frame.metadata).map_err(PcmError::Metadata)?;
            validate_metadata(&metadata)?;
            if self
                .metadata
                .as_ref()
                .is_some_and(|old| old.layout != metadata.layout)
            {
                return Err(PcmError::ConfigurationChanged);
            }
            self.metadata = Some(metadata);
        } else if !frame.metadata.is_empty() {
            return Err(PcmError::UnsupportedMetadata);
        }
        let metadata = self
            .metadata
            .as_ref()
            .ok_or(PcmError::UnsupportedMetadata)?;
        let ace = self
            .headers
            .parse(frame.audio)
            .map_err(|e| PcmError::Audio(AceAudioError::Header(e)))?;
        if ace.info.sample_rate_hz != frame.parameters.sample_rate_hz
            || ace.info.samples_per_frame != frame.parameters.samples_per_frame
        {
            return Err(PcmError::UnsupportedConfiguration);
        }
        let routing = SpeakerRouting::new(metadata, &ace).map_err(PcmError::Metadata)?;
        self.output_layout.validate_source(metadata.layout)?;
        let native_order = output::native_order(self.output_layout, &routing)?;
        if self.output_layout == OutputLayout::Stereo && self.mixer.is_none() {
            self.mixer = Some(Mixer::new(metadata.layout)?);
        }
        let (decoded, planes) = self
            .audio
            .decode_borrowed(frame.audio)
            .map_err(PcmError::Audio)?;
        if !crate::all_finite(planes.as_flattened()) {
            return Err(PcmError::NonFiniteAudio);
        }
        let mut order = [0; 10];
        for (source, route) in routing.routes().iter().enumerate() {
            order[usize::from(route.destination)] = source;
        }
        if self.output_layout == OutputLayout::Stereo {
            self.mixer.as_mut().unwrap().process(
                planes,
                &order[..routing.routes().len()],
                (&mut output[..2]).try_into().unwrap(),
            );
            output[2..].fill([0.; 1024]);
        } else {
            self.native
                .get_or_insert_with(output::NativeOutput::default)
                .process(
                    planes,
                    &native_order[..self.output_layout.channels()],
                    output,
                );
        }
        Ok(PcmFrame {
            index: decoded.index,
            sample_rate_hz: 48000,
            samples_per_channel: 1024,
            source_layout: metadata.layout,
            output_layout: self.output_layout,
            is_sync: frame.is_sync,
        })
    }
}
fn validate_metadata(metadata: &FullChannelMixMetadata) -> Result<(), PcmError> {
    if metadata.representation != Representation::Channels
        || metadata.scales.0.iter().any(Option::is_some)
        || metadata.loudness.is_some()
        || metadata.gain.present
        || metadata.exceptions().len() != 0
        || metadata.smoothing_present
    {
        return Err(PcmError::UnsupportedMetadata);
    }
    Ok(())
}

#[cfg(test)]
mod multichannel_tests;
#[cfg(test)]
pub(crate) mod tests;
