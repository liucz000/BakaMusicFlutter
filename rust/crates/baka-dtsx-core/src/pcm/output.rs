use super::{PcmError, limiter::Limiter, round_i24, truncate_i24};
use crate::{AceAudioPlanes, Speaker, SpeakerLayout, SpeakerRouting};

/// Planar storage for up to ten discrete channels; only `layout.channels()`
/// planes are audio. All unused planes are cleared on successful decode.
pub type MultichannelPcm = [[f32; 1024]; 10];

/// Output selection, retained by resets and captured in decoder checkpoints.
/// A session keeps this selection for its entire lifetime.
/// Native modes require the matching source layout; they never up/downmix.
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub enum OutputLayout {
    #[default]
    Stereo,
    Surround51,
    /// External 7.1 PCM for HPX: L R C LFE Lsr Rsr Lss Rss.
    /// Compressed source decoding into this layout is not yet supported.
    Surround71,
    Surround514,
}

impl OutputLayout {
    /// Interleaving order. These are DTS speaker identities, not OS mask bits.
    /// The four height channels retain Lh/Rh/Lhr/Rhr semantics.
    pub const fn speakers(self) -> &'static [Speaker] {
        use Speaker::*;
        match self {
            Self::Stereo => &[L, R],
            Self::Surround51 => &[L, R, C, Lfe1, Ls, Rs],
            Self::Surround71 => &[L, R, C, Lfe1, Lsr, Rsr, Lss, Rss],
            Self::Surround514 => &[L, R, C, Lfe1, Ls, Rs, Lh, Rh, Lhr, Rhr],
        }
    }

    pub const fn channels(self) -> usize {
        self.speakers().len()
    }

    /// Additional output-stage latency after ACE synthesis, for all layouts:
    /// 256 samples of block buffering plus 32 samples of limiter lookahead.
    pub const fn processing_delay_samples(self) -> usize {
        288
    }

    pub(super) fn validate_source(self, source: SpeakerLayout) -> Result<(), PcmError> {
        let supported = match self {
            Self::Stereo => matches!(source.mask(), 0xf | 0x802f),
            Self::Surround51 => source.mask() == 0xf,
            Self::Surround71 => false,
            Self::Surround514 => source.mask() == 0x802f,
        };
        if supported {
            Ok(())
        } else {
            Err(PcmError::UnsupportedConfiguration)
        }
    }
}

#[cfg(test)]
mod layout_tests {
    use super::*;
    #[test]
    fn external_seven_one_does_not_enable_unimplemented_compressed_decoding() {
        let layout = OutputLayout::Surround71;
        assert_eq!(layout.channels(), 8);
        use Speaker::*;
        assert_eq!(layout.speakers(), &[L, R, C, Lfe1, Lsr, Rsr, Lss, Rss]);
        for mask in [0xf, 0x802f] {
            assert_eq!(
                layout.validate_source(SpeakerLayout::new(mask).unwrap()),
                Err(PcmError::UnsupportedConfiguration)
            );
        }
    }
}

/// Establish every route before publishing samples. No up/downmix is inferred.
pub(super) fn native_order(
    layout: OutputLayout,
    routing: &SpeakerRouting,
) -> Result<[usize; 10], PcmError> {
    let mut order = [0; 10];
    for (destination, speaker) in layout.speakers().iter().enumerate() {
        order[destination] = routing
            .routes()
            .iter()
            .position(|route| route.speaker == *speaker)
            .ok_or(PcmError::UnsupportedConfiguration)?;
    }
    Ok(order)
}

/// SDK output processing without a downmix matrix. Native output uses limiter
/// mode 0: independent channel envelopes (DTSX2_ApplyLimiter -> DTSLimiter).
#[derive(Debug, Clone)]
pub(super) struct NativeOutput {
    delayed: [[f32; 256]; 10],
    limiters: [Limiter<1>; 10],
}
impl Default for NativeOutput {
    fn default() -> Self {
        Self {
            delayed: [[0.; 256]; 10],
            limiters: std::array::from_fn(|_| Limiter::default()),
        }
    }
}
#[cfg(feature = "seek-research")]
impl crate::capture_eq::CaptureEq for NativeOutput {
    fn capture_eq(&self, other: &Self) -> bool {
        self.delayed.capture_eq(&other.delayed)
            && self
                .limiters
                .iter()
                .zip(&other.limiters)
                .all(|(a, b)| a.same_state(b))
    }
}
impl NativeOutput {
    pub(super) fn process(
        &mut self,
        planes: &AceAudioPlanes,
        order: &[usize],
        output: &mut [[f32; 1024]],
    ) {
        for offset in (0..1024).step_by(256) {
            for (c, &source) in order.iter().enumerate() {
                let mut limited = [[0.; 256]; 1];
                self.limiters[c].process(&[self.delayed[c]], &mut limited);
                for i in 0..256 {
                    self.delayed[c][i] = round_i24(planes[source][offset + i]);
                    output[c][offset + i] = truncate_i24(limited[0][i]);
                }
            }
        }
        output[order.len()..].fill([0.; 1024]);
    }
}
