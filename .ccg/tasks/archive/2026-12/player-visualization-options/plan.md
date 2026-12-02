# Implementation plan

1. Inspect supplied reference artifact and source without modifying them.
2. Add persistent shared style/tuning controls with meaningful thumbnails and clear permission behavior.
3. Process FFT bands and numerical motion in Rust, paint in Flutter, capture Android playback output only.
4. Integrate in appearance and in-player settings, including artwork hosting and bottom fallback.
5. Validate data, persistence, ownership, lifecycle, paint geometry, real layout/navigation, native ABI and ARM64 packaging; review, archive and commit.

Parallel ownership: one worker owned settings and related tests; one owned reference research/painter and tests; one owned native motion/bridge and tests. Lead owned capture, player integration, localization and final review. No Claude calls.
