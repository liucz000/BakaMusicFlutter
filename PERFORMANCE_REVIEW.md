# Performance review — 2026-11-16

## Scope and baseline

Reviewed the shared Flutter collection viewport, current-track locator, playback
state publication, artwork byte/decode caches, lyric clock, and Rust lyric follow
calculation. This is a focused source review with host regression tests, not a
whole-project security audit or a physical-device performance certification.

Environment: Windows, Flutter 3.47.7 / Dart 3.13.5 from `D:\flutter`, Rust 1.100.0.
Pre-existing edits in `realtime_pv.rs`, `third_party/just_audio/BAKA_PATCHES.md`
and the untracked `.playwright-mcp/` directory are outside this work.

Baseline results:

- `flutter analyze --no-pub`: eight existing informational lints in vendored
  `third_party/just_audio/lib/just_audio.dart`; no warnings or errors in app code.
- Lyric performance, current-track locator and artwork cache: 16 tests passed.
  A 50,000-track list performs one identity search across ten scroll gestures.
  Lyric release at 60/120 Hz performs zero row rebuilds and retains both text
  textures without additional rasterizations or ink layers.
- Collections already use a lazy sliver viewport. Artwork widgets already size
  decodes to the display size, and artwork accent extraction runs in an isolate.
  These existing protections should be retained.

## Implemented: cache discrete native lyric follow state

`rust/crates/baka-ffi/src/lyric_follow.rs` previously scanned every group for
active/buffered state, rewrote every member flag and scanned again for the
current preview line on each animation frame. None of these results changes
between a main group's start/end boundaries.

The follow handle now caches flags and the preview line until the next boundary.
Every explicit seek, backward sample, first sample or discontinuity over 1.2 s
refreshes that state. Interlude detection, phase retention and spring changes
remain evaluated on every frame. Each call still writes the caller's entire
output buffer. No ABI, parser, vocal grouping, rendering or refresh-rate change.

The extra flag allocation is bounded by the existing 20,000-row input limit
(at most 20,000 bytes per handle). Boundary/seek frames still scan all groups;
this optimization targets continuous playback. Flutter still traverses flags
to construct its active/hot sets, so the complete frame path is not constant-time.

An optimized standalone Rust benchmark compares production with frozen original
frame and preview queries, using 10 seconds of overlapping main vocals, three
warmups and seven alternating samples. Setup and behavioral assertions are
outside the timer. Values are median CPU time per native frame/query pair:

| Main groups | Cadence | Original | Optimized |
| ---: | ---: | ---: | ---: |
| 200 | 60 Hz | 0.447 µs | 0.066 µs |
| 200 | 120 Hz | 0.435 µs | 0.037 µs |
| 2,000 | 60 Hz | 4.191 µs | 0.593 µs |
| 2,000 | 120 Hz | 4.383 µs | 0.374 µs |
| 20,000 | 60 Hz | 43.078 µs | 6.026 µs |
| 20,000 | 120 Hz | 43.366 µs | 3.007 µs |

This reduces measured native CPU time by roughly 85–93% for this workload.
It does not establish app FPS, GPU time, startup speed or battery savings.

Reproduce from the repository root in PowerShell:

```powershell
$followTestExe = Join-Path $env:TEMP 'baka-lyric-follow-benchmark.exe'
rustc --edition=2024 --test -O rust/crates/baka-ffi/src/lyric_follow.rs -o $followTestExe
& $followTestExe --ignored --nocapture follow_frame_benchmark
```

Validation in this commit:

- `cargo test -p baka-ffi --locked lyric_render`: 26 passed, three manual
  benchmarks skipped. Existing video-download test helper dead-code warnings
  remain unrelated to this change.
- `cargo build -p baka-ffi --locked`: passed with default features. The new host
  DLL was loaded for Flutter tests; the previous DLL was backed up under ignored
  `artifacts/performance-review-2026-11-16/`.
- Flutter timeline, mini preview, seek wiring, group views/effects, retained
  pager, idle clock, lyric performance, rendering, native math and real
  portrait/landscape PlayerPage: 120 tests passed across 11 test files.
- Frozen-original comparison covers boundaries, gaps, overlapping vocals,
  background members, duplicate/unsorted starts, zero-duration rows and repeated,
  forward/backward and explicit-seek samples, including 64 randomized documents.
  A deterministic counter verifies one group scan for 120 steady frames and
  refresh on boundary/seek/discontinuity.
- `rustfmt --check` and `git diff --check`: passed. Quality skill inspection
  reports the existing oversized source file; regression helpers are separate.
  The security skill scanner does not support Rust (zero files scanned), so its
  result is not security proof. Manual review confirmed no new unsafe blocks,
  no retained caller pointers, and unchanged FFI count/null/finite-value checks.

Android device profiling and visual playback validation remain pending. No
device installation was performed. Apple builds and device behavior were not
verified by these host tests.

## Remaining priorities

1. Artwork byte-budget eviction currently follows completion/insertion order
   in `_artworkSizes`, although entry-limit eviction follows access order.
   Recently reused covers can be discarded under byte pressure and fetched
   again. Reproduce with bounded cache-pressure tests before correcting it.
2. `NativeLyricFollowTimeline.at` constructs two sets by traversing every row
   on every tick. Measure its contribution on a device before changing the
   native/Dart contract or adding another cache.
3. Capture comparable profile-mode UI/raster frame timings for full lyrics,
   cover-only playback, large collection scrolling and paused playback. Keep
   refresh rate, source, output route and thermal conditions fixed; debug/test
   timings cannot substantiate device smoothness or power claims.
