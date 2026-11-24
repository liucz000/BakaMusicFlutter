# Native PV glyph planning performance

## 2026-11-24: keep glyph plans numeric until serialization

The shared Rust glyph planner now returns typed word records containing UTF-16
ranges and numeric times. The PV planner consumes those tuples directly. The
Flutter glyph-plan FFI still serializes the same word/glyph JSON format.

Previously, each glyph allocated a JSON array, and each word allocated a JSON
object; the PV planner immediately traversed those objects to recover four
numbers per glyph. This change removes those intermediate JSON allocations from
PV planning. It preserves word matching, trimming, grapheme segmentation,
UTF-16 offsets, duration rounding, and word ordering. Overflowed, non-finite
times are still serialized as null and excluded from PV numeric ranges.
Rendering, animation recipes, audio decoding and quality settings are unchanged.

## Host measurement

Windows, Cargo 1.100.0, default debug test profile. Each sample runs the same
input 20 times. After three warmups, seven samples alternate implementation
order; the table reports median elapsed milliseconds for those 20 runs. The
reference uses the immediately preceding incremental UTF-16 algorithm and its
original JSON-to-numeric conversion, rather than the older prefix-scan version.

| Words | Glyphs | Original JSON path | Numeric path | Reduction |
| ---: | ---: | ---: | ---: | ---: |
| 100 | 300 | 10.667 ms | 4.612 ms | 56.8% |
| 1,000 | 3,000 | 96.049 ms | 41.607 ms | 56.7% |
| 4,000 | 12,000 | 622.910 ms | 292.680 ms | 53.0% |

These synthetic inputs measure the glyph-planning portion of PV initialization,
not whole-plan creation, page startup, device frame rate or release performance.
No timing threshold is asserted. No APK build or physical-device profiling was
performed.

Reproduce from `rust/`:

```powershell
cargo test -p baka-ffi --lib lyric_render::tests::numeric_pv_glyph_plan_measurement -- --ignored --nocapture
```

## Validation

- `cargo test -p baka-ffi --lib lyric_render::tests -- --nocapture`: 8 passed,
  3 manual benchmarks ignored. New comparisons check byte-identical JSON and
  bit-identical numeric ranges against the preceding implementation, including
  combining characters, emoji, CJK, RTL text, CRLF, whitespace, unmatched and
  trimmed words, invalid/missing fields, signed zero and overflowing times.
  A separate test exercises the actual C FFI serialization and owned result.
- `cargo test -p baka-ffi --lib realtime_pv -- --nocapture`: 30 passed,
  1 manual benchmark ignored, covering timing, morphing, overlap, seeking,
  graphics, retained scenes and reduced motion.
- `cargo build -p baka-ffi`: passed. Existing dead-code warnings in the Rust
  test build concern unrelated video-download test helpers.
- Shared `D:\flutter` 3.47.7 / Dart 3.13.5, using the newly built debug DLL
  copied to the ignored project-root DLL (matching SHA-256):
  `flutter test --no-pub test/realtime_pv_test.dart test/realtime_pv_performance_test.dart test/realtime_pv_sentence_render_test.dart test/flutter_lyric_rendering_test.dart test/lyric_performance_test.dart --reporter expanded`:
  27 passed.
- Targeted `rustfmt --check` and Git whitespace checks passed. Quality checking
  reports existing large-file warnings; the security helper does not support
  Rust, so its zero-file result is not security evidence. Manual diff review
  confirms no new unsafe code, external I/O, dependencies or input permissions.

This is an internal representation change; public usage and module
responsibilities are unchanged, so the root README requires no update.
