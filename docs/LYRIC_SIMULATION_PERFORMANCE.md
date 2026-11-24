# Ordinary lyric simulation queries

## 2026-11-24: reuse exact-time Rust spring samples

`NativeLyricSpring` and `NativeLyricScaleSpring` now retain their most recent
position and velocity samples independently. Flutter's animation tick reads a
position and checks completion at the same time; the line-scale ticker also
reads velocity. Completion previously repeated the same Rust solver calls.
The scale target is immutable and is now read lazily from Rust once per object.

The cache is private to each simulation and has constant size. Each query kind
has its own timestamp; a new time replaces that sample, including backwards
queries. Positive and negative zero are distinct keys. NaN timestamps miss the
cache. No time quantization, curve approximation, global cache or native handle
is introduced. Delays, completion thresholds and interruption velocities stay
the same. All motion formulas and target selection remain in Rust; Flutter only
reuses already returned UI simulation samples. Subline simulation and painting
are unchanged.

## Host measurement

Windows, shared `D:\flutter` 3.47.7 / Dart 3.13.5, Flutter test JIT and the
existing local debug native library. These are not AOT, release or device
measurements. Each run creates 1,000 simulations, sampling at 120 Hz until
completion or 240 frames. Follow uses `x` plus `isDone`, as AnimationController
does; scale uses `x`, `dx`, then `isDone`, as `LyricLineScale._tick` does. Object
construction and lazy cache initialization are included.

Frozen copies of the previous wrappers call the same native functions. Three
warmups precede seven samples with alternating reference/production order;
checksums must match. Median elapsed times for the final measured run:

| Simulation workload | Previous wrapper | Cached wrapper |
| --- | ---: | ---: |
| Follow | 25.671 ms | 16.138 ms |
| Follow with 250 ms delay | 26.373 ms | 15.819 ms |
| Main-line scale | 40.700 ms | 27.286 ms |
| Background-line scale | 48.921 ms | 32.321 ms |
| Unmodified subline control | 155.777 ms | 163.787 ms |

The four spring-query fixtures take approximately 33–40% less host time.
The unmodified control illustrates timing variability, not a subline code
change. These measurements do not establish whole-frame speed, FPS, battery
savings or physical-device improvements. No timing threshold is asserted.

```powershell
D:/flutter/bin/flutter.bat test --no-pub test/lyric_simulation_performance_test.dart --dart-define=BAKA_LYRIC_SIMULATION_BENCHMARK=true --reporter expanded
```

## Validation

- New equivalence checks compare IEEE-754 bits for position/velocity and exact
  completion booleans against the previous wrappers. Coverage includes varied
  stiffness/damping, delay boundaries, repeated and backwards times, independent
  position/velocity query order, completion-first reads, signed zero, infinities,
  NaNs, invalid parameters, all scale target states, interrupted velocities and
  separate simulation instances.
- `flutter test --no-pub test/lyric_simulation_performance_test.dart test/lyric_line_scale_test.dart test/lyric_group_timeline_test.dart test/lyric_group_view_test.dart test/lyric_scroll_timing_test.dart test/lyric_presentation_test.dart test/lyric_subline_opacity_test.dart test/lyric_performance_test.dart test/flutter_lyric_rendering_test.dart --reporter expanded`:
  44 passed, one opt-in benchmark skipped. Existing integration checks cover
  scroll/scale at 60/120 Hz without row rebuilds, background layout, interruption,
  reduced motion, glyph pixels, ruby, resizing and retained rasterizations.
- The explicit final benchmark invocation passed all four tests. An earlier
  retry could not start because the workspace disk was full; it succeeded after
  removing generated diagnostic DLL backups and a previous benchmark binary/PDB.
- Targeted `flutter analyze --no-pub` on the changed source and test: no issues.
- Targeted `dart format --output=none --set-exit-if-changed` and Git whitespace
  checks passed. Manual diff/security review found no new native allocation,
  unsafe call contract, I/O, dependency or input permission.

No Rust source, native ABI, navigation or platform initialization changed.
No APK build or physical-device profiling was performed. The internal query
optimization does not change public usage or require a root README update.
