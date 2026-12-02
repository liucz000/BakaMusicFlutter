# Validation

- Rust: `cargo test --manifest-path rust/Cargo.toml -j 2 -p baka-eac3 -p baka-proxy --lib --tests`; 120 passed, 0 failed, 8 ignored.
- Clippy passed for `baka-eac3` and `baka-proxy` library targets with warnings denied (existing `collapsible_if` allowance retained).
- Rust formatting check and `git diff --check` passed.
- Android ARM64 release APK rebuilt and installed; package reports version 0.5.8 and `arm64-v8a`. APK contains only `lib/arm64-v8a` native libraries.
- Forced Rust device playback of the selected E-AC-3 track ran for at least 20 seconds. AudioTrack received 48 kHz, 12-channel float PCM. Android reported spatialization disabled, so this confirms PCM playback, not Atmos spatial rendering.
- The complete 25,606,005-byte KG Dolby sample passed host decode and replay: 48 kHz, 12 channels, JOC, 12,785,664 frames.
- Rebuilt and reinstalled the system-first package after device testing; temporary test-only Flutter overrides are absent from the working tree.
