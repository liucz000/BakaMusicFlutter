//! DTS UHD packet parsing, audio reconstruction and bounded decoder sessions.
//!
//! [`PcmDecoder`] produces stereo or discrete 5.1/5.1.4 PCM at 48 kHz.
//! [`DecoderSession`] adds fragmented input, PCM backpressure, EOF and source-bound
//! checkpoints. The caller owns transport, source identity and audio-device output.
//! [`FrameParser`] and [`AceFrameParser`] expose borrowed packet metadata.

#![forbid(unsafe_code)]

mod ace;
mod ace_audio;
mod allocation;
mod allocation_tables;
mod bits;
#[cfg(feature = "seek-research")]
mod capture_eq;
mod frame;
mod fullband;
mod fullband_tables;
pub mod hpx;
mod lfe;
mod lfe_tables;
mod metadata;
mod noise_sequence;
mod object_renderer;
mod pcm;
mod refinement;
mod session;
mod spectral;
mod spectral_tables;
mod synthesis;
mod time_domain;

/// Validation over complete sample planes. A non-short-circuiting reduction
/// allows SIMD classification without touching sample values or FP ordering.
pub(crate) fn all_finite(values: &[f32]) -> bool {
    // With the sign removed, every finite IEEE-754 encoding is below infinity;
    // both infinities and all NaN payloads are at or above that boundary.
    values.iter().fold(0, |maximum, value| {
        maximum.max(value.to_bits() & 0x7fff_ffff)
    }) < 0x7f80_0000
}

pub use ace::{AceError, AceFrame, AceFrameInfo, AceFrameParser, AceStream, AceStreamKind};
pub use ace_audio::{
    ACE_AUDIO_CHANNELS, ACE_AUDIO_SAMPLES, AceAudioChannel, AceAudioDecoder, AceAudioError,
    AceAudioFrame, AceAudioPlanes,
};
pub use allocation::{AllocationFrame, AllocationParser};
pub use frame::{
    AudioChunk, Corruption, EncodedObjectMask, Frame, FrameParser, MetadataChunk, NavigationFrame,
    NavigationParameters, NavigationParser, ParseError, Presentation, StreamParameters,
    StreamVersion, Unsupported,
};
pub use fullband::{
    ACE_BANDS, CodingMode, FullBandError, FullBandPrefix, FullBandPrefixParser, LongTermParameters,
};
pub use lfe::{LFE_SAMPLES, LfeDecoder, LfeError, LfeFrame, LfeMode};
pub use metadata::{
    DrcCurve, DrcProfile, FullChannelMixMetadata, MetadataError, MetadataObjectList, ObjectGain,
    PresentationScales, RenderingException, Representation, Speaker, SpeakerLayout, SpeakerRoute,
    SpeakerRouting, StaticLoudness,
};
pub use noise_sequence::AceNoiseSequence;
pub use object_renderer::{
    CoherentWaveformBlock, ControlledObjectBlock, ExtendedSource, ExtendedSourceControl,
    MAX_OBJECT_POINTS, MAX_RENDER_OBJECTS, MAX_RENDER_SAMPLES, MAX_RENDER_WAVEFORMS, ObjectBlock,
    ObjectRenderError, ObjectRenderer, PointSource, PointSourceControl, SourceNormalization,
    SpatialObjectBlock, WaveformId,
};
#[cfg(feature = "seek-research")]
pub use pcm::research::{
    CaptureCheckpoint, CaptureDecoder, LimiterSummary, ProbeDecoder, ReplayLimiter,
};
pub use pcm::{
    MultichannelPcm, OutputLayout, PcmCheckpoint, PcmDecoder, PcmError, PcmFrame, StereoPcm,
};
pub use refinement::LognormRefinement;
pub use session::{
    DecoderSession, FeedResult, FeedState, PcmChunk, ReadResult, SESSION_MAX_PACKET_BYTES,
    SessionCheckpoint, SessionError, SessionState,
};
pub use spectral::{
    EnergyScaledSpectrum, HoleFillCounts, NormalizedSpectrum, PulseReconstruction,
    PulseReconstructionEvent, SpectralEvent, SpectralFrame, SplitRatio, TemporalHistory,
    TemporalHoleFill, TemporalSpectrum,
};
pub use synthesis::{ImdctSynthesis, SynthesisFrame, SynthesisWindow};
pub use time_domain::{TimeDomainFrame, TimeDomainSynthesis};

#[cfg(test)]
mod sample_validation_tests {
    use super::all_finite;

    #[test]
    fn finite_reduction_matches_scalar_for_all_exponents_signs_and_slice_tails() {
        assert!(all_finite(&[]));
        for exponent in 0..=255 {
            for sign in [0, 1_u32 << 31] {
                for mantissa in [0, 1, 0x3fffff, 0x7fffff] {
                    let bits = sign | (exponent << 23) | mantissa;
                    for len in 1..=65 {
                        for position in 0..len {
                            let mut values = [f32::MAX; 65];
                            values[position] = f32::from_bits(bits);
                            let expected = exponent != 255;
                            assert_eq!(all_finite(&values[..len]), expected);
                            assert_eq!(values[position].to_bits(), bits);
                        }
                    }
                }
            }
        }
    }
}
