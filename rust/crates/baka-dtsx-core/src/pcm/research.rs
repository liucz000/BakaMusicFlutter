//! Optional state capture and limiter replay for certified reconstruction.
//! The caller must bind captured state to the correct source and packet boundary.
use super::{Block, PcmDecoder, PcmError, PcmFrame, StereoPcm, limiter, truncate_i24};
use crate::capture_eq::CaptureEq;

/// Complete state needed for future pre-limiter samples and decode errors.
/// Does not certify a source entity or the separately replayed limiter state.
#[derive(Clone)]
pub struct CaptureCheckpoint {
    pcm: super::PcmCheckpoint,
    first: bool,
}
crate::capture_eq::fields!(CaptureCheckpoint { pcm, first });
impl CaptureCheckpoint {
    /// Exact field comparison, including all float bits and inactive histories.
    /// A matching seam permits deterministic reuse only for the same input bytes.
    pub fn same_history(&self, other: &Self) -> bool {
        self.capture_eq(other)
    }
    pub fn storage_bytes(&self) -> usize {
        std::mem::size_of::<Self>() + self.pcm.audio.heap_bytes()
    }
    pub const fn maximum_storage_bytes() -> usize {
        std::mem::size_of::<Self>() + crate::ace_audio::AceAudioCheckpoint::maximum_heap_bytes()
    }
    /// Join independently certified capture history with its ordered limiter.
    /// The caller must bind both states to the same source and packet boundary.
    pub fn resume(&self, replay: ReplayLimiter) -> Result<Box<PcmDecoder>, PcmError> {
        if self.first {
            return Err(PcmError::UnsupportedConfiguration);
        }
        let mut decoder = Box::new(PcmDecoder::new());
        decoder.restore(&self.pcm);
        let mixer = decoder
            .mixer
            .as_mut()
            .ok_or(PcmError::UnsupportedConfiguration)?;
        mixer.limiter = replay.limiter;
        mixer.capture_only = false;
        Ok(decoder)
    }
}

/// A fresh decoder with only the frame counter and streamset PRNG positioned.
/// All audio, mix and limiter histories start empty, deliberately exposing errors.
pub struct ProbeDecoder {
    decoder: Box<PcmDecoder>,
    first: bool,
    available: bool,
}

/// Worker reconstruction without redundant limiter or final i24 output work.
/// Only limiter_input() is exposed; no PCM may be played from this decoder.
pub struct CaptureDecoder {
    probe: ProbeDecoder,
    unused: StereoPcm,
}
impl CaptureDecoder {
    pub fn at_sync(packet: u64, skipped_substreams: u64) -> Self {
        Self {
            probe: ProbeDecoder::at_sync(packet, skipped_substreams),
            unused: [[0.; 1024]; 2],
        }
    }
    pub fn decode(&mut self, input: &[u8]) -> Result<PcmFrame, PcmError> {
        // The first call creates the mixer and can do ordinary limiter work;
        // every subsequent call advances only the independent mixing history.
        if let Some(mixer) = self.probe.decoder.mixer.as_mut() {
            mixer.capture_only = true;
        }
        self.probe.decode_into(input, &mut self.unused)
    }
    pub fn limiter_input(&self) -> Option<&StereoPcm> {
        self.probe.limiter_input()
    }
    pub fn checkpoint(&self) -> Result<CaptureCheckpoint, PcmError> {
        self.probe.checkpoint()
    }
    pub fn restore(&mut self, checkpoint: &CaptureCheckpoint) {
        self.probe.decoder.restore(&checkpoint.pcm);
        self.probe.first = checkpoint.first;
        self.probe.available = false;
    }
}
impl ProbeDecoder {
    fn checkpoint(&self) -> Result<CaptureCheckpoint, PcmError> {
        Ok(CaptureCheckpoint {
            pcm: self.decoder.checkpoint()?,
            first: self.first,
        })
    }

    /// Independent verification of every capture and limiter state bit.
    pub fn matches_reconstruction(
        &self,
        capture: &CaptureCheckpoint,
        replay: &ReplayLimiter,
    ) -> bool {
        self.checkpoint()
            .is_ok_and(|state| state.same_history(capture))
            && self
                .decoder
                .mixer
                .as_ref()
                .is_some_and(|m| m.limiter.same_state(&replay.limiter))
    }
    /// Counts must come from parsing the preceding packets, not a guessed
    /// streams-per-packet multiplier. This does not restore audio histories.
    pub fn at_sync(packet: u64, skipped_substreams: u64) -> Self {
        let mut decoder = Box::new(PcmDecoder::new());
        decoder.audio.research_position(packet, skipped_substreams);
        Self {
            decoder,
            first: true,
            available: false,
        }
    }

    pub fn decode_into(
        &mut self,
        input: &[u8],
        output: &mut StereoPcm,
    ) -> Result<PcmFrame, PcmError> {
        self.available = false;
        let frame = self.decoder.decode_into(input, output)?;
        if self.first && !frame.is_sync {
            return Err(PcmError::UnsupportedConfiguration);
        }
        self.first = false;
        self.available = true;
        Ok(frame)
    }

    /// The four gain-adjusted stereo blocks fed into the limiter for this call,
    /// including the mixer's existing 256-sample delay and gain ramp.
    pub fn limiter_input(&self) -> Option<&StereoPcm> {
        self.available
            .then(|| &self.decoder.mixer.as_ref().unwrap().captured)
    }
}

/// Serial limiter replay over already reconstructed, ordered stereo blocks.
/// It preserves every f32 update, lookahead sample and i24 output conversion.
#[derive(Default, Clone)]
pub struct ReplayLimiter {
    limiter: limiter::Limiter,
}
impl ReplayLimiter {
    pub fn advance(&mut self, summary: &LimiterSummary) {
        self.limiter.advance_peaks(&summary.peaks, &summary.tail);
    }

    pub fn process_into(&mut self, input: &StereoPcm, output: &mut StereoPcm) {
        let mut block: Block = [[0.; 256]; 2];
        let mut limited = block;
        for offset in (0..1024).step_by(256) {
            for (target, plane) in block.iter_mut().zip(input) {
                target.copy_from_slice(&plane[offset..offset + 256]);
            }
            self.limiter.process(&block, &mut limited);
            for (target, plane) in output.iter_mut().zip(&limited) {
                for (sample, &value) in target[offset..offset + 256].iter_mut().zip(plane) {
                    *sample = truncate_i24(value);
                }
            }
        }
    }
}

/// 384 bytes per packet: exact maxima and final lookahead samples. This is a
/// temporary bounded worker message, not a persistent seek index or full PCM.
#[derive(Clone)]
pub struct LimiterSummary {
    peaks: [f32; 32],
    tail: [[f32; 32]; 2],
}
impl LimiterSummary {
    pub fn same_bits(&self, other: &Self) -> bool {
        self.values()
            .zip(other.values())
            .all(|(a, b)| a.to_bits() == b.to_bits())
    }

    pub fn fingerprint(&self, mut state: u64) -> u64 {
        for value in self.values() {
            state = (state ^ u64::from(value.to_bits())).wrapping_mul(0x100000001b3);
        }
        state
    }

    fn values(&self) -> impl Iterator<Item = &f32> {
        self.peaks.iter().chain(self.tail.iter().flatten())
    }

    pub fn from_input(input: &StereoPcm) -> Self {
        Self {
            peaks: std::array::from_fn(|group| {
                input
                    .iter()
                    .flat_map(|p| &p[group * 32..group * 32 + 32])
                    .fold(0.0_f32, |peak, value| peak.max(value.abs()))
            }),
            tail: std::array::from_fn(|c| input[c][992..].try_into().unwrap()),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::SpeakerLayout;

    #[test]
    fn capture_restore_isolates_failed_and_stale_state_and_preserves_first_call() {
        let mut capture = CaptureDecoder::at_sync(0, 0);
        let origin = capture.checkpoint().unwrap();
        assert!(origin.resume(ReplayLimiter::default()).is_err());
        assert!(
            capture
                .decode(&super::super::tests::synthetic(false))
                .is_err()
        );
        assert!(capture.checkpoint().is_err());
        capture.restore(&origin);
        capture
            .decode(&super::super::tests::synthetic(true))
            .unwrap();
        let state = capture.checkpoint().unwrap();
        assert!(!state.same_history(&origin));
        assert!(state.storage_bytes() <= CaptureCheckpoint::maximum_storage_bytes());
        assert!(capture.decode(&[]).is_err());
        assert!(capture.limiter_input().is_none());
        assert!(capture.checkpoint().is_err());
        capture.restore(&state);
        assert!(capture.limiter_input().is_none());
        assert!(state.same_history(&capture.checkpoint().unwrap()));
        capture
            .decode(&super::super::tests::synthetic(false))
            .unwrap();
        let next = capture.checkpoint().unwrap();
        let expected = *capture.limiter_input().unwrap();
        capture.restore(&state);
        capture
            .decode(&super::super::tests::synthetic(false))
            .unwrap();
        assert!(next.same_history(&capture.checkpoint().unwrap()));
        assert!(expected.capture_eq(capture.limiter_input().unwrap()));
        assert!(!origin.same_history(&CaptureDecoder::at_sync(0, 1).checkpoint().unwrap()));
    }

    #[test]
    fn capture_comparison_includes_mix_float_bits_and_excludes_only_output_state() {
        let mut capture = CaptureDecoder::at_sync(0, 0);
        capture
            .decode(&super::super::tests::synthetic(true))
            .unwrap();
        let state = capture.checkpoint().unwrap();
        for field in 0..4 {
            let mut changed = state.clone();
            let mixer = changed.pcm.mixer.as_mut().unwrap();
            let value = match field {
                0 => &mut mixer.weights[9][1],
                1 => &mut mixer.gain,
                2 => &mut mixer.previous_gain,
                _ => &mut mixer.delayed[1][255],
            };
            *value = f32::from_bits(value.to_bits() ^ 0x8000_0000);
            assert!(!state.same_history(&changed));
        }
        let mut changed = state.clone();
        let mixer = changed.pcm.mixer.as_mut().unwrap();
        mixer.captured.fill([3.; 1024]);
        mixer.capture_only = !mixer.capture_only;
        mixer.limiter.process(&[[4.; 256]; 2], &mut [[0.; 256]; 2]);
        assert!(state.same_history(&changed));
        assert!(
            !state
                .pcm
                .mixer
                .as_ref()
                .unwrap()
                .limiter
                .same_state(&changed.pcm.mixer.as_ref().unwrap().limiter)
        );
    }

    #[test]
    fn joining_capture_and_serial_limiter_preserves_complete_state_and_future_pcm() {
        let packet = super::super::tests::synthetic(true);
        let mut full = ProbeDecoder::at_sync(0, 0);
        let mut capture = CaptureDecoder::at_sync(0, 0);
        let mut replay = ReplayLimiter::default();
        let mut expected = [[0.; 1024]; 2];
        full.decode_into(&packet, &mut expected).unwrap();
        capture.decode(&packet).unwrap();
        replay.advance(&LimiterSummary::from_input(
            capture.limiter_input().unwrap(),
        ));
        let mut seed = 51_u32;
        for frame in 0..40 {
            let planes = std::array::from_fn(|_| {
                std::array::from_fn(|_| {
                    seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                    seed as i32 as f32 / i32::MAX as f32 * [0., 0.2, 1.5, 4.][frame % 4]
                })
            });
            full.decoder.mixer.as_mut().unwrap().process(
                &planes,
                &[0, 1, 2, 3, 4, 5],
                &mut expected,
            );
            let mixer = capture.probe.decoder.mixer.as_mut().unwrap();
            mixer.capture_only = true;
            mixer.process(&planes, &[0, 1, 2, 3, 4, 5], &mut [[0.; 1024]; 2]);
            replay.advance(&LimiterSummary::from_input(&mixer.captured));
        }
        let state = capture.checkpoint().unwrap();
        assert!(full.matches_reconstruction(&state, &replay));
        let mut resumed = state.resume(replay).unwrap();
        for frame in 0..20 {
            let packet = super::super::tests::synthetic(frame % 3 == 0);
            let mut actual = [[19.; 1024]; 2];
            full.decode_into(&packet, &mut expected).unwrap();
            resumed.decode_into(&packet, &mut actual).unwrap();
            assert!(expected.capture_eq(&actual));
        }
    }

    #[test]
    fn captured_inputs_replay_exactly_across_gain_delay_and_limiter_branches() {
        for mask in [0xf, 0x802f] {
            let layout = SpeakerLayout::new(mask).unwrap();
            let mut mixer = super::super::Mixer::new(layout).unwrap();
            let mut replay = ReplayLimiter::default();
            let order: Vec<_> = (0..layout.channels()).rev().collect();
            let mut state = 123_u32;
            for frame in 0..100 {
                let mut planes = [[0.; 1024]; 10];
                for value in planes.iter_mut().flatten() {
                    state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                    *value = (state as i32 as f32) / i32::MAX as f32
                        * [0., 0.1, 0.9, 1.3, 3.][frame % 5];
                }
                let mut expected = [[0.; 1024]; 2];
                let mut actual = expected;
                mixer.process(&planes, &order, &mut expected);
                replay.process_into(&mixer.captured, &mut actual);
                assert!(
                    actual
                        .iter()
                        .flatten()
                        .zip(expected.iter().flatten())
                        .all(|(a, b)| a.to_bits() == b.to_bits())
                );
            }
        }
    }

    #[test]
    fn failed_decode_never_exposes_a_stale_tap() {
        let mut probe = ProbeDecoder::at_sync(0, 0);
        let mut output = [[0.; 1024]; 2];
        assert!(probe.limiter_input().is_none());
        probe
            .decode_into(&super::super::tests::synthetic(true), &mut output)
            .unwrap();
        assert!(probe.limiter_input().is_some());
        assert!(probe.decode_into(&[], &mut output).is_err());
        assert!(probe.limiter_input().is_none());
    }

    #[test]
    fn summary_advancement_preserves_all_limiter_bits_and_future_pcm() {
        assert_eq!(std::mem::size_of::<LimiterSummary>(), 384);
        let mut full = ReplayLimiter::default();
        let mut summary = ReplayLimiter::default();
        let mut state = 7_u32;
        for frame in 0..400 {
            let input = std::array::from_fn(|_| {
                std::array::from_fn(|_| {
                    state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                    state as i32 as f32 / i32::MAX as f32 * [0., 0.1, 0.9, 1.5, 4.][frame % 5]
                })
            });
            let mut expected = [[0.; 1024]; 2];
            let mut actual = expected;
            // Compare the complete output from the same pre-packet state.
            summary.clone().process_into(&input, &mut actual);
            full.process_into(&input, &mut expected);
            assert!(
                actual
                    .iter()
                    .flatten()
                    .zip(expected.iter().flatten())
                    .all(|(a, b)| a.to_bits() == b.to_bits())
            );
            summary.advance(&LimiterSummary::from_input(&input));
            assert!(summary.limiter.same_state(&full.limiter));
        }
    }

    #[test]
    fn bypassing_output_preserves_every_captured_mix_sample() {
        let mut full = super::super::Mixer::new(SpeakerLayout::new(0xf).unwrap()).unwrap();
        let mut capture = full.clone();
        capture.capture_only = true;
        let mut state = 31337_u32;
        for frame in 0..100 {
            let planes = std::array::from_fn(|_| {
                std::array::from_fn(|_| {
                    state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                    state as i32 as f32 / i32::MAX as f32 * [0., 0.5, 1.5, 4.][frame % 4]
                })
            });
            let mut output = [[0.; 1024]; 2];
            let mut untouched = [[19.; 1024]; 2];
            full.process(&planes, &[0, 1, 2, 3, 4, 5], &mut output);
            capture.process(&planes, &[0, 1, 2, 3, 4, 5], &mut untouched);
            assert_eq!(untouched, [[19.; 1024]; 2]);
            assert!(
                capture
                    .captured
                    .iter()
                    .flatten()
                    .zip(full.captured.iter().flatten())
                    .all(|(a, b)| a.to_bits() == b.to_bits())
            );
        }
    }
}
