# Lyric effect tuning — 2026-09-19

Reference: sibling BakaMusic `src/amll-core/lyric-player/dom/lyric-line.ts`,
especially `emphasize-word` duration-dependent shadow strength and sharp text
over the shadow. This is a Flutter rendering adaptation, not full AMLL parity.

- Outgoing ink now follows a one-second smoothstep release calculated in Rust.
  The previous exponential retained about 50% at 100 ms and 6% at 400 ms;
  the new curve retains 97.2% and 64.8%, then reaches zero smoothly at one second.
  Frozen karaoke position, retained row state and reduced-motion handling remain.
- Rust computes a cached per-word halo strength using the desktop duration
  curve, capped at 0.6. Flutter applies it to the existing emphasis envelope,
  with a 0.4 opacity multiplier and glyph-relative blur sigma capped at 2 px
  (previously a fixed 3 px sigma and 0.45 peak opacity for every sustain).
- Halo tint follows the karaoke gradient; the sharp foreground is still drawn
  separately. No additional full-line blur or native texture renderer is enabled.
- PC final-word boosts and staggered per-character emphasis are not ported here.

Validation on Windows, Flutter 3.47.2 / Rust 1.93.1:

- `cargo test -p baka-ffi --lib lyric_motion_tests`: 3 passed.
- Broader `cargo test -p baka-ffi --lib` was interrupted after the unrelated
  `playback_tests::concurrent_ffi_results_remain_isolated_across_threads` test
  reported running for over 60 seconds; the full Rust suite is not marked passed.
- `cargo build -p baka-ffi`: passed; local ignored DLL refreshed for host tests.
- `flutter test test/flutter_lyric_rendering_test.dart test/lyric_presentation_test.dart test/desktop_lyrics_test.dart`: 14 passed, including raster alpha comparison,
  reduced motion, intermediate release, reactivation and frozen position.
- `flutter analyze lib/lyric/flutter_lyric_text.dart test/flutter_lyric_rendering_test.dart test/lyric_presentation_test.dart`: no issues.

Device playback appearance remains awaiting verification. Rebuild the native
library with the app before judging the change; hot reload alone retains the old
Rust curve. This task does not claim Android/iOS device or PC visual parity proof.
