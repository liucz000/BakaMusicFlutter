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

Validation in `fa02936`:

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

1. `NativeLyricFollowTimeline.at` constructs two sets by traversing every row
   on every tick. Measure its contribution on a device before changing the
   native/Dart contract or adding another cache.
2. Capture comparable profile-mode UI/raster frame timings for full lyrics,
   cover-only playback, large collection scrolling and paused playback. Keep
   refresh rate, source, output route and thermal conditions fixed; debug/test
   timings cannot substantiate device smoothness or power claims.

## Implemented: consistent artwork LRU eviction

`lib/player/artwork_network.dart` previously used three maps: pending/completed
requests in access order, ready bytes, and byte sizes in completion order. Entry
pressure respected recent access, but byte pressure could evict a cover that
had just been reused. A slow request completing late could also outlive a newer
request regardless of access order.

The cache now stores requests and ready bytes in one ordered map, promotes
completed covers on both synchronous peek and fetch reuse, and maintains its
byte total incrementally. Entry and byte eviction share access order; byte
eviction skips pending entries. Every removal, including workspace epoch
invalidation, releases the removed entry's byte quota. The 72-entry/24-MiB
limits, per-response bounds, native workspace authorization and stale-request
identity guards remain unchanged.

Before implementation, the new HTTP cache-pressure test made four requests for
three covers with reuse of the first cover; after implementation it makes three
and returns the original cached byte object. The out-of-order completion test
also failed before the fix and passes afterward. These are reproducible request
and eviction results, not an end-to-end latency percentage.

Validation in this commit:

- Artwork cache, workspace transport, palette, file artwork, floating player and
  library pagination: 27 tests passed across six files before the additional
  epoch-quota regression was added.
- Updated cache/transport, flowing artwork, collection header, local song
  artwork, actual shared local collection routes and media artwork publisher:
  63 tests passed across seven files. Covers include the original-file path,
  light/dark portrait/landscape routes, synchronous peek reuse, byte/entry
  pressure, asynchronous completion, cancellation/reentry and byte-quota
  release while preserving local covers across a workspace epoch change.
- `flutter analyze --no-pub lib test`, Dart formatting and `git diff --check`
  passed; app/test analysis reports no issues. The full-project baseline's eight
  vendored informational lints are outside this optimization.
- Manual review preserves the network authorization boundary, byte limits,
  failure retry and stale-completion ownership checks. The bundled security
  scanner does not support Dart, so it cannot certify this change.

No Android/iOS device latency, visual or power measurement accompanies this
cache change. The native library used for host integration retains the original
user's uncommitted Live PV edits, which are excluded from both commits.

## Android main-window render mode (2026-11-17)

The ordinary Android build now uses Flutter's default render mode (SurfaceView
for the opaque main Activity). Previously MainActivity forced TextureView on
every device to work around a reported Zhuo Yi Tong resume black screen. The
affected-container root cause and the workaround's success were not verified.
Flutter documents SurfaceView as its preferred performance path; this change
does not by itself establish an FPS improvement or fix the container report.

The old main-window path remains available through the Gradle property
`bakaMainRenderMode=texture`. Accepted values are `surface` (the default) and
`texture`; other values fail configuration. Gradle generates a native boolean
BuildConfig constant so the mode is selected before FlutterView creation.
There is no device-brand detection, resume timer, Activity/engine recreation,
or change to the separate desktop-lyrics overlay, blur effects or navigation.

Ordinary arm64 release build in PowerShell, using the configured release key:

```powershell
$env:ORG_GRADLE_PROJECT_bakaMainRenderMode = 'surface'
& D:/flutter/bin/flutter.bat build apk --release --target-platform android-arm64 --split-per-abi
Remove-Item Env:ORG_GRADLE_PROJECT_bakaMainRenderMode
```

For a container compatibility build, set that environment variable to `texture`
instead. This is a Gradle property, not a Dart define. Keep the signing identity
and app data when switching builds; uninstalling is unnecessary. A Settings
switch is not part of this change. Both variants still need the same device
acceptance: Home/launcher, root Back, recents, notification entry, background
playback, lock/unlock, lyrics and MV, including the affected container.

Validation in this commit (Windows, shared Flutter 3.47.7 / Dart 3.13.5):

- `flutter test --no-pub test/app_page_transitions_test.dart
  test/secondary_navigation_test.dart
  test/adaptive_detail_workspace_transition_test.dart`: 24 passed.
- `:app:compileDebugKotlin -Ptarget-platform=android-arm64
  -PbakaMainRenderMode=texture`: passed. Generated BuildConfig enables Texture;
  JVM bytecode for MainActivity returns `RenderMode.texture`.
- `:app:generateReleaseBuildConfig -Ptarget-platform=android-arm64` without a
  render-mode property: passed, generating `BAKA_TEXTURE_RENDERING=false`.
  Release MainActivity bytecode calls its superclass's default render mode.
- `gradlew help -PbakaMainRenderMode=invalid`: rejected with the expected
  configuration error rather than silently building an unintended mode.
- `scripts/build-plugin-android.ps1 -Targets aarch64-linux-android`: passed,
  rebuilding the current Rust arm64 release library with default features.
  The packaged input and Cargo output have matching SHA-256 checksums.

- `flutter build apk --release --no-pub --target-platform android-arm64
  --split-per-abi --obfuscate --split-debug-info <archive>/dart-symbols` with
  `ORG_GRADLE_PROJECT_bakaMainRenderMode=surface`: passed. The ordinary APK is
  version 0.5.0 (5000), 23,057,245 bytes, with Dart symbols archived separately.
  Existing Gradle/Kotlin deprecation warnings remain.
- `apksigner verify --verbose`: passed, v2/v3 signatures valid, one signer.
  `apkanalyzer manifest debuggable`: false. `aapt2 dump badging` reports only
  `arm64-v8a`. ZIP inspection additionally checks that all five packaged `.so`
  files are ELF64/AArch64 and required app/Flutter/Rust libraries are present.
- ZIP CRC validation, `scripts/check-apk-compression.py` and `git diff --check`:
  passed. APK, SHA-256 checksum, Dart symbols and available R8/native symbol
  outputs are archived under ignored `artifacts/release/`.

No device installation or frame-time comparison accompanies this build; Zhuo Yi
Tong resume acceptance and a measured smoothness improvement remain unverified.

## Lyric follow snapshot reuse (2026-11-25)

Dart previously read every native flag twice and built two sets on every frame.
The follow timeline now compares a typed flag view with an owned snapshot and
reuses immutable active/hot sets while the bytes are equal. Changed flags rebuild
both sets in one pass. Native frame, spring, preview and interlude queries still
run on every sample; seeking, overlap retention and document reset remain native
policy. Old frame snapshots cannot be changed by later frames or callers.

This remains O(rows) per frame, with an extra bounded byte snapshot (at most
20,000 bytes for a supported document). Changed-state frames also copy flags;
this targets the many unchanged frames rather than claiming constant-time work.
No FFI ABI or native lyric algorithm change is required.

Windows Flutter-test host measurement: median of seven samples after
three warmups, each sample containing 120 continuous frames at roughly 120 Hz.
The same test was run before and after the change with the existing native DLL:

| Rows | Original | Cached (first run) | Cached (final run) |
| ---: | ---: | ---: | ---: |
| 200 | 175 us | 114 us | 116 us |
| 2,000 | 417 us | 282 us | 263 us |
| 20,000 | 3,101 us | 2,464 us | 2,171 us |

These are host test-mode CPU timings, not release app/device FPS or GPU results.
Reproduce with `D:/flutter/bin/flutter.bat test --no-pub
--dart-define=BAKA_FOLLOW_BENCHMARK=true test/lyric_follow_allocation_test.dart`.
Snapshot identity/immutability, changed hot flags, seek, document replacement,
empty/reset state and existing native group-timeline tests pass. Existing
60/120-Hz rendering tests retain zero release row rebuilds and two rasterizations.

## Shared collection header measurement reuse (2026-11-25)

The real shared `CollectionView` now owns an eight-entry LRU of text heights.
Keys contain text, full TextStyle, direction, TextScaler, maximum lines and
available width. A system-font notification clears the cache; its listener is
removed with the viewport. TextPainter creation, layout, ellipsis and disposal
on cache misses match the original path. Only numeric heights are retained.
This applies to online and local collections through their existing shared page;
there is no alternate detail layout, list implementation or navigation change.

A counting TextScaler verifies 100 equal repeated queries perform zero further
text measurements after the first layout. Cache clearing forces a fresh layout.
Reference TextPainter comparisons cover changed text/style/line limit, empty
text, RTL, widths 160/500 and scales 1/2; retained entries never exceed eight.
Actual header/orientation/keyboard/accessibility and locator regression tests
pass. This demonstrates eliminated shaping work, not a device frame-time claim.
Run `flutter test --no-pub test/collection_header_metrics_test.dart
 test/collection_header_layout_test.dart
 test/collection_orientation_regression_test.dart` with the shared SDK.

## Bounded record-shelf visibility lookup (2026-11-25)

`LocalRecordShelf` previously scanned all records on every PageController tick
just to select indices within 2.5 pages. It now derives the inclusive integer
range directly (at most six indices), then applies the exact original distance
sort to the same ascending candidates. Transform, reflection, shadow, artwork,
semantics, hit targets, reduced-motion behavior and queue ownership are unchanged.

Frozen-original comparisons cover empty/small/50,000-record collections,
integer/fractional/edge/nonfinite pages and 100 deterministic random positions
per size. Real shelf tests cover drag depth, overlap, arrows, refresh identity,
long labels, large type, orientation and light/dark themes; home album/artist
navigation tests also pass.

Final host measurement (120 frame lookups, median of seven after three warmups,
alternating original/optimized order) was 125 -> 74 us for 200 records,
565 -> 23 us for 2,000 and 14,016 -> 12 us for 50,000. Small timings fluctuate;
the reliable structural change is O(records) -> at most six candidates per tick.
Run `flutter test --no-pub --dart-define=BAKA_SHELF_BENCHMARK=true
 test/local_record_visibility_test.dart`. No claim about device raster time.

## Format-specialized HPX PCM input conversion (2026-11-25)

The PCM adapter now dispatches on byte format once per buffer and walks flat
samples through specialized conversions. Mono is normalized once and duplicated.
The original float/integer arithmetic, endian interpretation, finite/amplitude
validation, Session buffer bounds, spatial processing, models, latency accounting
and EOS behavior remain unchanged. The moved original scalar converter exists
only in tests; production does not carry a second normalization implementation.

Frozen-original tests compare sample bits for nine input encodings, five layouts
and 1/37/1,024-frame blocks, including signed zero, subnormals, amplitude bounds,
NaN/infinities and untouched output suffixes. Existing complete HPX tests cover
all banks/presets, exact duration, fragmentation, fresh DSP state and preferences.

Optimized Rust standalone benchmark: each sample converts 1,000 x 1,024 frames;
three warmups, seven alternating measurements, median CPU time below. Windows
uses Rust 1.100.0 `rustc --test -O`. Device is model 22041216C, Android 17,
arm64-v8a, NDK 29.0.14206865/API 24 target. The temporary test executable was
pushed to `/data/local/tmp`, run, then removed. No app installation/session change.

| Encoding / channels | Windows original / optimized | Android original / optimized |
| --- | ---: | ---: |
| i16 LE / 1 | 3,387 / 654 us | 5,965 / 855 us |
| i16 LE / 2 | 3,525 / 1,136 us | 5,191 / 1,436 us |
| i16 LE / 10 | 27,777 / 4,942 us | 23,497 / 7,163 us |
| i24 LE / 1 | 4,334 / 811 us | 5,620 / 852 us |
| i24 LE / 2 | 4,808 / 1,550 us | 6,102 / 1,691 us |
| i24 LE / 10 | 22,717 / 8,189 us | 28,616 / 8,349 us |
| f32 LE / 1 | 3,247 / 785 us | 4,106 / 985 us |
| f32 LE / 2 | 2,962 / 1,303 us | 4,398 / 1,962 us |
| f32 LE / 10 | 16,542 / 8,014 us | 20,519 / 9,806 us |

The device ran both equivalence tests and the timing test successfully. This
measures only input normalization, not full codec decode, HPX convolution,
real-time deadlines, battery, end-to-end audio or UI. CPU scheduling/thermal state
were not controlled, so the numbers are representative rather than a guarantee.

Reproduce full integration checks with `cargo test -p baka-ffi --locked hpx::`
from `rust/`. For an optimized standalone comparison without linking the whole
app, create an ignored wrapper containing `#[path = "<absolute path to
rust/crates/baka-ffi/src/hpx/pcm_input.rs>"] mod input;`, compile with
`rustc --edition=2024 --test -O <wrapper.rs> -o <benchmark>`, and run
`<benchmark> --include-ignored --nocapture`. Android additionally uses
`--target aarch64-linux-android -C linker=<NDK aarch64-linux-android24-clang>`.

## Redundant test-helper cleanup (2026-11-25)

Removed the two unreferenced legacy TCP helpers in `video_download.rs` identified
by rustc dead-code warnings and a repository-wide reference search. The tests
now use their existing asynchronous HTTP fixtures. All five video-download tests
pass after removal, and those two warnings disappear. This is test-only cleanup;
it does not reduce production runtime CPU or claim an APK size improvement.

## Cross-module coverage and final validation (2026-11-25)

The implementation commits are `fc9dfe3` (lyric snapshots), `452266a` (shared
collection measurement), `0694c3c` (record-shelf lookup), `2e54b15` (PCM input)
and `3294ad2` (unused test helpers). The seven baseline test failures were fixed
separately in `c28cc67`; follow-up HTTP fixture synchronization and socket
lifetime fixes are `b1920c3` / `6fd993b`. Details are in
`docs/HOST_TEST_REGRESSIONS.md`.

Review coverage below describes inspected paths and decisions; it is not a claim
that every project line has been audited or every possible optimization exhausted.

| Area | Inspected paths / decision |
| --- | --- |
| Home, search, Library and settings | Existing retained tabs, lazy slivers, data revisions and event-driven UI remain. No animation rate, navigation, settings structure or listening flow changes. |
| Shared online/local collection routes | Reused the actual CollectionView. Cached only header metrics; retained lazy rows, current-track locator, native sorting, search metadata invalidation and pagination generations. The 50,000-track locator still performs one identity search across ten drags. |
| Local home animation | Removed the full-record scan per tick; preserved depth sorting, transforms, reflection and reduced motion. |
| Lyrics / Live PV / wallpaper | Removed repeated lyric set construction. Existing retained text/ink, PV geometry caches and background policies remain. No new blanket repaint boundaries, blur removal, shader simplification or frame throttling. |
| Artwork and memory | Existing display-sized decode, 72-entry/24-MiB byte LRU, pending-request deduplication, workspace epoch guards and off-isolate accent extraction remain. No lossy image recompression or cache-limit increase. |
| Playback services and startup | Existing queue drafts, stream publication, playback restore, local original-file resolution and workspace gates remain. No extra polling, autoplay or local music copies. |
| Decode / DSP / transcoding | Specialized HPX input conversion, tested bit equality. Existing AV3A PCM fast path, codec implementations, channel order, source/range/seek behavior, FLAC/ALAC exact PCM and MP3 format tests remain. Codec math and DSP model changes require separate measured evidence. |
| Redundant code / dependencies | Removed confirmed unused test helpers and moved the original PCM converter behind cfg(test). No speculative deletion of platform code, native feature gates, license notices or dependencies that could affect plugin execution. |

Environment: Windows, Flutter 3.47.7 / Dart 3.13.5 (`D:/flutter`), Rust 1.100.0.
No new runtime dependencies or binary model assets were introduced. The existing
host DLL was used for Flutter FFI tests (lyric ABI/math unchanged); changed PCM
code was compiled and exercised directly by Cargo and the Android test executable.

Validation, including the final full Flutter rerun:

- `flutter analyze --no-pub lib test`: no issues, including repaired tests.
- `cargo test -p baka-ffi -p baka-proxy --locked --lib`: 441 passed, 15 ignored
  manual tests/benchmarks. After removing unused helpers, all five affected
  video-download tests pass and the two dead-code warnings disappear.
- Final collection/lyrics/shelf/navigation regression set: 81 passed, two manual
  timing tests skipped. Includes all three required navigation guard files.
- Repaired Cheerio/plugin-page/queue files: 41 passed, no failures.
- Final `flutter test --no-pub --concurrency=4 --reporter expanded`: **2,347
  passed, 12 skipped, zero failures** (3 minutes 31 seconds). The original seven
  failures are resolved. Follow-up cover/lyric request ordering and raw response
  socket fixtures were repaired without changing production behavior. The old
  response-close fixture failed three of 30 repeated cases; the corrected
  fixture passed all 30. No deadlines were extended.
- The two follow-up HTTP test files also pass targeted Dart analysis.
- `cargo clippy -p baka-ffi --locked --lib --no-deps`: passes with five unrelated
  existing warnings (argument counts / missing Safety docs); no new PCM warning.
- Dart format, rustfmt and diff whitespace checks pass. Quality/change scripts
  ran from unchanged ignored copies under CommonJS because the user's parent
  package.json declares ESM. HPX Rust quality scan: six files, no findings. These
  scripts do not understand Dart; analyzer, tests and manual review cover it.
- User explicitly authorized self execution after both concurrent external Claude
  analysis attempts failed due to expired OAuth. No external review is claimed.

Remaining evidence work: capture comparable profile-mode UI/raster timings for
cover-only playback, full lyrics, PV, large collection scrolling and paused state
with fixed refresh/source/thermal conditions. The available Android device only
ran the isolated PCM comparison in this task; full app visual/audio regression,
UI smoothness, power and startup measurements were not performed. iOS devices
were not exercised. Keep the existing appearance and audio behavior when doing
that profiling; the isolated numbers above cannot substitute for it.

## FLAC encoder scratch reuse (2026-11-25, follow-up)

`baka-proxy/src/transcode/encode.rs` now keeps one interleaved input block,
one reusable planar FrameBuf and one reusable ByteSink per FLAC encoder.
Partial packets fill only the remaining block capacity; encoding clears the
input instead of draining/moving a residual tail. The final short frame and
STREAMINFO repair use the same original block boundaries and metadata. Encoder
state is boxed once per conversion, consistent with MP3, to keep the enum small;
there is no per-frame boxing or new production unsafe code.

Frozen-original comparisons cover complete FLAC file bytes (not only decoded
samples), 1/2/6/8 channels, 8/16/24-bit PCM, lengths 1/4095/4096/4097/12305 frames,
and three packet fragmentations including partial-channel splits. Signals
alternate silence, ramps and deterministic noise across blocks, so stale planar
samples or sink bytes would change the compared files. All 180 optimized output
cases match the original. Existing real ALAC/MP4-FLAC and high-rate PCM tests pass.

A test-only thread-local allocator forwards unchanged calls to System and counts
Rust allocations/requested bytes on the measured test thread. It does not track
C allocations or peak live memory. Both codecs are warmed before seven
alternating samples; file setup, reads and comparisons occur outside the counter.
For 17 blocks of 24-bit PCM, final median counts including the one-time Box are:

| Channels | Allocations original / reused | Requested bytes original / reused |
| ---: | ---: | ---: |
| 1 | 354 / 178 | 1,816,845 / 1,349,464 |
| 2 | 580 / 404 | 5,592,621 / 4,671,364 |
| 8 | 851 / 673 | 15,305,313 / 10,421,890 |

This eliminates about 21-50% of measured Rust allocation calls and 16-32% of
cumulative requested bytes for this workload. It is not a peak-memory, bitrate,
full decode-throughput, Android power or app FPS measurement. Compression math,
settings, metadata, MP3 encoding and download publication are unchanged.

Reproduce from rust/: `cargo test -p baka-proxy --locked --lib transcode::
 -- --nocapture`. All eight conversion tests pass. The complete proxy suite,
including streaming integrations, is also exercised; Windows debug DTS tests
need `RUST_MIN_STACK=16777216` here (default test stack overflowed). This is a
process-local test setting, restored afterward; production stack settings remain.

## Shared Live PV paragraph boundary index (2026-11-25, follow-up)

Glyph preparation previously called TextPainter.getLineBoundary for each glyph,
then scanned a line-start list. Scene geometry separately repeated native line
queries and line-ID scans. Each immutable shaped paragraph now discovers starts
once, and binary-searches that UTF-16 boundary table. Geometry reuses the same
physical ordinals and compacts only its occupied rows, preserving the previous
handling of empty lines, per-line counts, column order and native geometry data.
Whole-run scripts/ligatures retain their painting path; their geometry can use
the lazy boundary index without constructing independent glyph outlines.

The real-font preparation probe (1,700 characters / 34 lines) drops native line
boundary queries from 1,735 to 35. Thirty host preparations, discarding the first
ten, measured a median 17,332 us before and approximately 2,043-2,890 us afterward.
This targets scene preparation, not every-frame rasterization or device FPS.

Regression coverage now compares exact legacy offsets in both directions at
three widths, including shuffled glyph ranges, hard/soft/empty lines, CRLF,
Unicode separators, tabs, combining marks, CJK, emoji and joined emoji. Direct
physical-line comparisons also cover Arabic, Devanagari and ligature fallback;
once discovered, a second geometry traversal makes zero native boundary calls.
The stricter work-count assertion scales with lines rather than glyph count.

All 108 targeted PV tests pass, including native recipes, entry/hold/exit/morph,
seek, touch exploration and real player controls. Four actual wave PNGs captured
before/after the geometry change at 100/8000/8125/15000 ms (including a return seek)
are byte-identical with the same real Roboto font. No blur, clip, font, opacity,
shader, animation-rate or native motion change accompanies this optimization.

Reproduce `flutter test --no-pub test/realtime_pv_glyph_ink_test.dart
 test/realtime_pv_performance_test.dart test/realtime_pv_sentence_render_test.dart
 test/realtime_pv_test.dart` with D:/flutter. The performance test accepts
`pv.qaFont` and `pv.qaDirectory` Dart defines for repeatable frame exports.


Follow-up validation (Windows, shared Flutter 3.47.7 / Dart 3.13.5, Rust 1.100.0):

- Full Flutter suite: **2,399 passed, 12 skipped, zero failures**. This broad UI
  run used the existing host DLL; no native rendering ABI/math changed.
- Rebuilt `baka-ffi` with default features, backed up the previous ignored DLL,
  and loaded the new DLL for the actual download transcode/tags/postprocess,
  task cancellation, PV and lyric-timeline tests: **35 passed**. The new host
  DLL includes FLAC scratch reuse; the source build and loaded copy match.
- Complete final `baka-proxy` suite (lib, integrations and doctests): **88 passed,
  six ignored** using process-local `RUST_MIN_STACK=16777216`. All eight focused
  conversion tests also pass on the final boxed state.
- `flutter analyze --no-pub lib test`, Dart format, rustfmt and whitespace checks
  pass. Rust all-target clippy passes with existing Apple-playlist and integration
  test style warnings. The scratch-state large-enum warning introduced during
  development was resolved by one-time boxing; no new warning remains.
- Rust quality scan: three transcode source/test files, no findings. Change scan
  reports no findings. Self-review checked test-only allocator forwarding,
  final-frame filled sizes/sink bit resets, layout-cache ownership, occupied-line
  compaction and exact original glyph offsets.

These are host correctness/allocation/preparation results, with four byte-equal
render exports. No Android/iOS FLAC conversion, app raster-time or battery result
is claimed for this follow-up. Native library backups, logs and image exports
remain in ignored `artifacts/performance-buffer-reuse/`; generated binaries and
local artifacts are excluded from commits.

## Borrowed custom collection-order identities (2026-11-25, follow-up)

`collection_order.rs` now borrows saved/loaded/visible strings from the parsed
JSON request. Deduplication, membership checks, order slots and loaded-position
maps retain references during that call instead of cloning identity strings
through multiple owned vectors/sets. The returned JSON Value still owns its
strings; no input references or caller pointers escape the call. Alphabetic
label sorting, input/output schema, ID serialization and FFI ABI are unchanged.
Malformed arrays use the original owned deserializer for identical diagnostics.

Frozen-original comparisons cover 400 deterministic randomized collections and
filtered moves, duplicate IDs, hidden/unloaded positions, last-loaded duplicate
indices, malformed fields/indices and escaped/Unicode/empty/NUL identities.
Pointer comparisons verify valid strings refer to the request storage; output
ownership is also checked after dropping the input. All comparisons pass.

The ignored host benchmark times the resolver on an already parsed Value,
including its output Value construction, but excludes outer FFI JSON parsing/
serialization and Dart-side identity conversion. Median of seven alternating
samples after three warmups, Windows Rust test profile:

| Tracks | Original owned identities | Borrowed identities |
| ---: | ---: | ---: |
| 1,000 | 1,334 us | 528 us |
| 10,000 | 10,294 us | 4,224 us |
| 50,000 | 62,861 us | 26,279 us |

This reduces measured resolver CPU time by about 58-60% for this workload; it
is not a release-device page-latency or frame-rate claim. Reproduce with
`cargo test --manifest-path rust/Cargo.toml -p baka-ffi --locked
 collection_order:: -- --include-ignored --nocapture`. The five focused checks,
including the opt-in measurement, pass; the full FFI library suite also passes.

## Direct FLAC PCM range packing (2026-11-25, follow-up)

The FLAC proxy now reuses decoded integer scratch across packets and builds only
the requested WAV interval in its owned output buffer. It removes the full-packet
PCM temporary and second range copy. Local ALAC/FLAC readers also reuse their
interleaved integer scratch. Headers, dummy padding, channel order, codec math,
8-bit unsigned conversion, signed 16/24/32-bit packing, source bounds, seeking,
cancellation and response backpressure remain unchanged. No new unsafe code.

Scratch is owned per request/reader, grows with decoded packet size and is freed
when that owner closes. Retaining capacity eliminates allocator churn and can
retain more scratch between local reads; this is not a paused-RSS reduction
claim. Only packet storage is retained, never whole-file PCM or source copies.

Short-input checks exhaust every valid byte subrange for all four depths,
including empty EOF ranges, plus large full/trimmed/tail/interior intervals.
The full original-file and FLAC streaming suites compare actual PCM and cover
unaligned reads, provider offsets, far seeks, truncation and workspace revocation.

Optimized standalone comparison uses 200 packets of 32,768 left-aligned i32
samples per measurement, three warmups and seven alternating timed samples.
These are packing-only medians; the old full conversion/range copy is frozen in
tests. The entire packet still must be decoded for a partial request.

| Depth | Windows full original / direct | Android full original / direct |
| ---: | ---: | ---: |
| 8 | 7,201 / 4,170 us | 5,041 / 4,733 us |
| 16 | 20,084 / 5,904 us | 31,329 / 4,720 us |
| 24 | 20,243 / 7,454 us | 32,714 / 5,630 us |
| 32 | 13,316 / 4,687 us | 13,299 / 4,794 us |

For a 17-byte tail, Windows packing measured 4,384-15,188 -> 10-12 us and
Android 4,860-31,928 -> 12-13 us per 200 packets. This removes irrelevant packing
work; it is not an equivalent end-to-end seek/decode speedup. ARM measurements
used model 22041216C / Android 17, Rust 1.100.0 -O and NDK 29/API 24. Both byte
comparison tests and the timing test passed on the device. The synthetic test
binary ran in /data/local/tmp and was removed afterward; no app install occurred.

Reproduce host packing comparisons with an ignored wrapper containing
`#[path = "<absolute path to rust/crates/baka-proxy/src/flac_pcm_bytes.rs>"]
 mod pcm;`, compile via `rustc --edition=2024 --test -O -C debuginfo=0
 <wrapper.rs> -o <benchmark>`, and run `<benchmark> --include-ignored --nocapture`.
Android additionally uses the aarch64-linux-android target and NDK linker.
No app FPS, network savings, device playback/latency or battery claim follows.

Validation for this collection/PCM follow-up:

- Rebuilt baka-ffi with the current source, backed up the old ignored host DLL,
  verified the loaded DLL equals the build output, then ran the full Flutter
  suite: **2,399 passed, 12 skipped, zero failures**. This run includes real
  collection custom sorting/filtered drag and original-file/audio-source tests.
- Full FFI library suite: **400 passed, 15 ignored**. Full proxy library,
  integrations and doctests: **90 passed, seven ignored**. Native test commands
  use process-local RUST_MIN_STACK=16777216 on this Windows host; environment
  values are restored afterward. Manual packing/order timings are opt-in.
- Flutter lib/test analysis, rustfmt and diff whitespace checks pass. Native
  all-target clippy passes with warnings in unchanged files, none in the new
  collection-order, PCM helper or reader changes.
- Manual review checks request-reference lifetimes, owned output, error fallback,
  duplicate index semantics, same-sample/empty/partial-byte pack edges, packet
  scratch lifetime and unchanged transport/admission guards. Quality scan of
  five source/test snapshots reports the existing oversized flac.rs and one
  unchanged long line; the extracted helper/new tests introduce no findings.

The host build initially exhausted disk space. Cargo's scoped baka-ffi cache
cleanup reclaimed 11.7 GiB and validation proceeded with incremental compilation
disabled for task commands. This was build-cache maintenance, not a product
memory improvement; source, locks/dependencies and production build profiles
were not changed. Old native DLL, logs and synthetic probe binaries are retained
under ignored artifacts/performance-collection-pcm/. No app install or push.

## Follow-up: sequential queue position lookup (2026-11-25)

The native queue previously scanned `order` to find the selected song for every
next/previous query, including compact command snapshots and prefetch. A normal
non-shuffle order is the unique ascending index permutation; rebuilds and
queue-only insertions preserve that invariant. `Queue::order_position` now checks
the current order entry and returns its position directly in that case. Shuffled
orders and non-matching entries use the original linear search. Next, previous
and insert share the helper. No extra index cache or buffer is allocated; stored
queues, FFI JSON, selection, shuffle/repeat policy and audio are unchanged.

The improvement is O(1) position lookup for valid sequential queues. Structural
edits, full snapshots, persistence, track identity searches and shuffled position
lookup still perform their original work. This does not make every queue command
constant time.

Correctness validation compares the frozen linear position/next algorithm at
every selection and repeat mode across empty/one/multi-song queues, including
invalid selections, fallback permutations, both shuffle modes and prefetch. A
3,000-edit sequence covers insert/append/move/remove/clear, replace/restore/local
restore, mode changes and retained candidate isolation. A separate ignored
release probe replays 3,000 commands against the pre-change source and compares
all returned values plus stored JSON (shuffle disabled to avoid unrelated random
orders). Shuffled tests compare the reference against the same actual order.

Host Windows release probe (Rust 1.100.0, `-O`, three warmups, seven alternating
before/after runs, medians; measured again after the Flutter suite finished):

| Queue entries | Original: 2,000 compact play + JSON | Optimized |
| --- | ---: | ---: |
| 1,000 | 4.275 ms | 3.005 ms |
| 10,000 | 7.814 ms | 3.581 ms |
| 50,000 | 24.861 ms | 3.201 ms |

Each command selects `count - 1 - (i % count)`. This exercises positions near the
end for larger queues; gains depend on selection position. The probe includes
`Queue::command` and serializing its returned Value, excluding request parsing,
outer C ABI, Dart work, persistence and audio loading. These are aggregate times
for 2,000 operations, not per-song playback latency. Earlier runs during builds
and Flutter tests varied; raw logs are retained under ignored
`artifacts/performance-queue-position/`. No Android/device/FPS/power claim is made.

The committed opt-in `position_measurement` test separately compares the original
linear next lookup with the helper, including candidate clone overhead; reproduce
via `cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib
position_measurement -- --ignored --nocapture`. Its default debug-profile numbers
are not the release command numbers above. The ignored command probe retains the
original module from commit `4d575e1` and the same input sequence for both paths.

Validation:

- Full FFI library: **403 passed, 16 ignored, zero failures**. Final formatted
  position tests: three passed; queue tests including manual measurement: 23
  passed. The manual benchmark remains ignored in ordinary runs.
- Rebuilt host DLL and verified SHA-256 equals the build output. Full Flutter
  suite against that DLL: **2,399 passed, 12 skipped, zero failures** (3m38s).
- `flutter analyze --no-pub lib test`: no issues. All-target baka-ffi Clippy,
  rustfmt and diff whitespace checks pass. Existing Clippy warnings originate
  outside the changed files. New tests have no quality-check findings; the
  existing oversized queue module and old long lines remain informational.
- No proxy/codec/rendering source changed; no audio quality or layout reduction,
  API migration, dependency change or additional runtime memory cache. Original
  native command/storage equality and retained candidate semantics were reviewed.
- Logs, old DLL, frozen source and probe builds are ignored; no app installation,
  external model/delegated review or push was performed.
