# Mini lyric overlap selection

The cover preview follows the most recently started main group that is still
singing. If none is singing, it retains the latest started main group until
the next sentence or existing interlude presentation takes over. Equal starts
prefer the first main group; background members do not replace main lyrics.

The full-page retained groups and scroll anchor are unchanged. A separate Rust
query (`baka_lyric_follow_current_line`) provides the preview line identity;
Flutter listens independently from the full-page anchor, including when that
anchor stays fixed across overlapping sentences. Deploy Dart and Rust together.

Validation (2026-11-16, Windows host):

- Rust lyric_follow: 17 tests passed; default-feature host library rebuilt.
- Flutter timeline, preview, real player and seek wiring: 84 tests passed.
  An additional real PlayerPage QRC overlap/seek regression passed in portrait
  and landscape. Its first run stalled awaiting controller closure inside fake
  async; moving cleanup into test teardown resolved the harness stall.
- Targeted Dart analysis passed. Apple source ABI inventory: 54 symbols passed;
  36 iOS build/ABI host tests passed after updating an obsolete count assertion.
- Apple header and XCTest inventory are synchronized. Apple linking, device
  playback, pending parity and free-account signing/renewal remain unverified
  or subject to their existing limits; host tests are not Apple device evidence.

Read-only ADB observation confirmed the reported full-page retained sentences.
ARM64 release APK built successfully; ZIP inspection confirmed only arm64-v8a
libraries and the new native query symbol. SHA-256:
`47f40238ad12ac245e7aaafd71c7b1c982cac11f131affa29aba2e6d1bd51a81`.
Android fixed-build playback verification is pending; no installation was performed.

The native follow handle now reuses discrete active/buffered flags and preview
selection between main-group timing boundaries. Seek/discontinuity invalidation,
per-frame interlude behavior and the existing ABI are preserved. See the
[performance review](PERFORMANCE_REVIEW.md) for frozen-original comparisons,
host CPU measurements and the separate device-validation limits.
