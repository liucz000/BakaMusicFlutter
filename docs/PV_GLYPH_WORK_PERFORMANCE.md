# PV per-frame glyph work

## 2026-11-24: skip overwritten generic transforms

For the 23 geometry-dependent glyph entrances, the frame planner previously
computed a generic entrance and hold transform, widened it, then replaced the
entire result with the shaped entrance and another hold transform. The first
entrance/hold result was never returned to Flutter. The planner now bypasses
that discarded work and computes the cut-level selection condition once outside
the glyph loop. Generic entrances, morphs, outgoing voices and reduced-motion
frames retain their existing path.

The public frame format, input timing, animation formulas, geometry, colors,
quality and Flutter painting are unchanged. No new cache, persistent state,
dependencies or runtime switch is introduced. A const-generic specialization
retains the former calculations for tests and measurements; production calls
only the specialization that skips discarded work.

## Optimized host measurement

Windows host, Cargo/Rust 1.100.0. The test-profile package override compiles
`baka-ffi` with `opt-level=3`; this is not the application's release/LTO build.
Each sample measures 2,000 complete native frames using one retained foreground,
uploaded geometry and the wave hold. Three warmups precede seven samples with
alternating reference/production order. Values below are median total elapsed
milliseconds, including the unchanged frame-buffer clearing and scene work.
Both specializations use compile-time selection, so the reference compiler can
still optimize the former arithmetic normally.

| Glyphs | Entrance | Former work | Skip discarded work |
| ---: | --- | ---: | ---: |
| 24 | riseMask | 2.141 ms | 1.695 ms |
| 24 | waveIn | 3.390 ms | 2.859 ms |
| 24 | cylinder | 3.755 ms | 3.153 ms |
| 24 | pop (generic control) | 1.611 ms | 1.632 ms |
| 192 | riseMask | 17.195 ms | 13.094 ms |
| 192 | waveIn | 22.937 ms | 19.372 ms |
| 192 | cylinder | 32.722 ms | 27.430 ms |
| 192 | pop (generic control) | 11.141 ms | 11.154 ms |

The three shaped-entrance fixtures take approximately 15–24% less frame-planning
time. The generic control is approximately equal. This does not establish
application FPS, battery savings, GPU rendering time or physical-device gains.
No wall-clock threshold is asserted in automated tests.

Reproduce from `rust/`:

```powershell
cargo --config 'profile.test.package.baka-ffi.opt-level=3' test -p baka-ffi --lib realtime_pv::work_tests::discarded_glyph_work_measurement -- --ignored --nocapture
```

## Validation

- The two new equivalence tests compare every double in all four frame slots
  bit for bit against the specialization retaining the old work: 14,976 frame
  scenarios cover all 39 entrances, six holds and eight exits, concurrent
  background vocals, outgoing scenes, retained scenes, seeks, Unicode glyphs,
  morphs, missing/uploaded geometry and reduced motion. They pass both with the
  default debug build and the optimized package override.
- `cargo --config 'profile.test.package.baka-ffi.opt-level=3' test -p baka-ffi --lib realtime_pv -- --nocapture`:
  32 passed, two manual benchmarks ignored.
- The explicitly invoked manual benchmark passed.
- `cargo build -p baka-ffi`: passed. The new debug DLL was copied to the
  ignored project-root DLL after saving the previous local copy; SHA-256
  equality was checked before Flutter validation.
- Shared `D:\flutter` 3.47.7 / Dart 3.13.5:
  `flutter test --no-pub test/realtime_pv_test.dart test/realtime_pv_performance_test.dart test/realtime_pv_sentence_render_test.dart test/realtime_pv_glyph_ink_test.dart --reporter expanded`:
  56 passed, including actual-font outline/pixel comparisons, scene rendering,
  timed fills and seek/reduced-motion coverage.
- `cargo clippy -p baka-ffi --lib --tests --message-format short`: completed;
  existing warnings concern other modules and vendored code, with none in the
  changed files. Targeted `rustfmt --check`, staged whitespace checks and change
  review passed. The quality helper reports only the pre-existing large-file
  warning in `realtime_pv.rs`. Manual security review confirms no new unsafe
  code, input privileges or external I/O.

No navigation, settings, startup policy or platform integration changes are
included. No APK build or physical-device profiling is included.
