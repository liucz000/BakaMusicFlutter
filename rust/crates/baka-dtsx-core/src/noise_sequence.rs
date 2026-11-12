//! ACE streamset noise seeds. One step per decoded substream, including LFE.
//! Sync frames do not restart this sequence; a newly created streamset does.

const MULTIPLIER: u32 = 0xac56_4b05;
const INCREMENT: u32 = 0x61c8_8639;

/// Local waveform noise shared by LFE, spectral and temporal reconstruction.
/// Its state is distinct from the once-per-substream routing sequence.
pub(crate) fn waveform_noise(seed: &mut u32) -> f32 {
    *seed = seed.wrapping_mul(0x3557_ee19).wrapping_add(0x6d2b_d856);
    // Keeps the upper endpoint below 1 even when u32-to-f32 rounds upward.
    let unit = (*seed as f32) * f32::from_bits(0x2f7f_fffe);
    2.0 * unit - 1.0
}

/// Per-streamset seed routing, separate from each waveform module's local PRNG.
/// Jumping seeds does not reconstruct prediction/filter history or complete seek.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AceNoiseSequence {
    state: u32,
}

impl Default for AceNoiseSequence {
    fn default() -> Self {
        Self { state: 0x10000 }
    }
}

impl AceNoiseSequence {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn state(&self) -> u32 {
        self.state
    }

    pub fn next_seed(&mut self) -> u32 {
        self.state = self.state.wrapping_mul(MULTIPLIER).wrapping_add(INCREMENT);
        self.state
    }

    /// Skip exactly `count` substreams in O(log count) time and constant space.
    /// The caller must establish the count from streamset composition/history;
    /// packet count alone is insufficient when composition or streamsets change.
    pub fn advance_streams(&mut self, mut count: u64) {
        let (mut mul, mut add) = (MULTIPLIER, INCREMENT);
        let (mut accumulated_mul, mut accumulated_add) = (1_u32, 0_u32);
        while count != 0 {
            if count & 1 != 0 {
                accumulated_add = accumulated_add.wrapping_mul(mul).wrapping_add(add);
                accumulated_mul = accumulated_mul.wrapping_mul(mul);
            }
            add = add.wrapping_mul(mul.wrapping_add(1));
            mul = mul.wrapping_mul(mul);
            count >>= 1;
        }
        self.state = self
            .state
            .wrapping_mul(accumulated_mul)
            .wrapping_add(accumulated_add);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pinned_sdk_streamset_seed_prefix() {
        let mut sequence = AceNoiseSequence::new();
        assert_eq!(sequence.state(), 65536);
        for expected in [
            2899150393, 1531238486, 3395678695, 2873027772, 8796645, 105627314, 1508730291,
            509146040,
        ] {
            assert_eq!(sequence.next_seed(), expected);
        }
        let mut seek = AceNoiseSequence::new();
        seek.advance_streams(47 * 4);
        assert_eq!(seek.next_seed(), 2283532301);
    }

    #[test]
    fn jumps_match_iteration_and_composition_without_shared_state() {
        for count in [0, 1, 2, 47 * 4, 141 * 6, 10045 * 4, 123456] {
            let mut jump = AceNoiseSequence::new();
            let mut sequential = jump;
            jump.advance_streams(count);
            for _ in 0..count {
                sequential.next_seed();
            }
            assert_eq!(jump, sequential);
            assert_eq!(AceNoiseSequence::new().state(), 65536);
        }
        let mut a = AceNoiseSequence::new();
        let mut b = a;
        a.advance_streams(u64::MAX);
        b.advance_streams(u64::MAX - 999);
        b.advance_streams(999);
        assert_eq!(a, b);
        // This full-period LCG modulo 2^32 returns to its initial state.
        let mut cycle = AceNoiseSequence::new();
        cycle.advance_streams(1_u64 << 32);
        assert_eq!(cycle, AceNoiseSequence::new());
    }
}
