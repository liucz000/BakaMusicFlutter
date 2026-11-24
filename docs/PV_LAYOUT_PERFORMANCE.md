# PV layout performance

## 2026-11-24: reduce PV glyph layout boundary queries

`RealtimePvGlyphInk` discovers line starts by advancing to each line boundary
instead of querying every UTF-16 offset. Empty lines and hard breaks still
advance at least one code unit. Glyph shaping, baseline calculations, painting,
motion, quality, and the contextual-script fallback are unchanged.

Windows host, shared `D:\flutter` SDK: a 1,700-character, 34-line paragraph
required 3,401 boundary queries before this change and 1,735 afterward (49%
fewer). Thirty preparations per process, with ten warmups excluded, measured
median construction times of 30.913 ms before and 16.114 ms after; the subsequent
combined regression run measured 20.171 ms. These are debug host diagnostics,
not device frame-rate or end-to-end playback measurements. No timing threshold
is asserted; a deterministic query-count bound guards the optimization.

Validation:

- `flutter test test/realtime_pv_glyph_ink_test.dart test/realtime_pv_sentence_render_test.dart test/realtime_pv_performance_test.dart test/realtime_pv_test.dart --reporter expanded`:
  56 passed. Existing actual-font pixel comparisons pass. New comparisons against
  the original offset algorithm cover empty text, whitespace, trailing and blank
  lines, CRLF, Unicode separators, soft wraps, CJK, and surrogate pairs at three
  widths. Existing native timing, seek, geometry and control tests also pass.
- Targeted `flutter analyze`: no issues. `dart format` and staged diff checks pass.
- No APK build or physical-device profiling was performed.

Exploratory width=1 fixtures exposed pre-existing baseline-index RangeErrors
for leading whitespace and CRLF in both versions. The equivalence suite uses
60/120/900 logical-pixel widths; fixing that existing edge case is separate work.
