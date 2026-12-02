# Local review

- No critical correctness issue found in the changed timeline handling.
- MP4 flattening updates only a single zero-duration, rate-1 edit with nonnegative media start; other edits remain unchanged or fail validation.
- The Rust reader checks that the edit duration matches the remaining coded timeline within nearest-movie-tick rounding, trims the leading media samples, and retains exact PCM frame counts for range reads.
- Regression coverage exercises both edit-list versions, priming offsets, duration rounding, rejection boundaries, PCM equality and arbitrary range replay.
- Device evidence confirms the forced fallback reached a 48 kHz, 12-channel AudioTrack. Spatialization remained disabled on this device.
