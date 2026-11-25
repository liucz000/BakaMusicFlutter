# Self-review

User's standing override authorizes self execution because Claude is unavailable. No external model review or delegated implementation is claimed. Semantic search returned 401; local searches used. Read applicable guide and transcode README/DESIGN before editing.

## Correctness and ownership
- FLAC block accumulation fills only remaining capacity; frame/packet boundaries, bit shifts and final short-frame sizes match frozen original. FrameBuf filled_size excludes stale planar tails. ByteSink.clear resets bit length while retaining capacity. Whole-file byte comparison passes 180 layouts/depth/length/fragmentation combinations.
- Encoder is boxed once per conversion, matching MP3 ownership; avoids a newly introduced large-enum warning. Scratch remains bounded by one 4096-frame input/planar block and one encoded frame. No production unsafe code or dependency/model/ABI changes.
- Test-only global allocator lives exclusively beneath cfg(test), forwards original System operations, uses non-allocating thread-local counters and resets on panic. Counts are cumulative Rust allocations/bytes, not peak/C allocations or timings.
- PV index follows immutable TextPainter layout, preserving original hard-break discovery and binary-searching UTF-16 starts. Whole-run fallback still paints whole paragraphs. Geometry compacts occupied physical lines so blank-line gaps do not alter native row IDs. Column/count ordering stays unchanged.
- Expanded reference comparisons cover both directions, shuffled ranges, whitespace/CRLF/Unicode separators, emoji/combining marks and contextual scripts. Four captured frame PNGs are byte-identical before/after geometry reuse.

## Evidence
- Full Flutter suite: 2399 passed, 12 skipped, zero failures.
- PV targeted tests: 108 passed. Native boundary probe: 1735 -> 35 calls for 1700 chars/34 lines; host median preparation 17.332 ms -> approximately 2.043-2.890 ms.
- FLAC warmed Rust allocation counts for 17 blocks: mono 354 -> 178; stereo 580 -> 404; eight channels 851 -> 673. Requested byte totals also drop. All eight focused conversion tests pass on final boxed state.
- Complete final proxy suite: 88 passed, six ignored. Default Windows debug test stack overflowed in DTS integration; rerun with process-local RUST_MIN_STACK=16777216 passes. No production stack setting changed.
- Rebuilt default-feature baka-ffi DLL and verified copied binary hash; actual download transcode/tags/postprocess, cancellation, PV and lyric timeline integration with fresh DLL: 35 passed. Prior DLL backed up in ignored artifacts.
- Dart lib/test analysis, all-target Rust clippy, Dart format, rustfmt, whitespace checks pass. Existing Apple-playlist/integration style warnings remain; no new warning. Quality checker scans three Rust transcode files with no findings; it does not analyze Dart.

## Limits
These are host correctness, allocation and scene-preparation results. No app FPS, device FLAC conversion/power, iOS device or end-to-end throughput claim. No APK produced or app installation performed. Existing model, sound, navigation and visual effects preserved by the covered checks.

## Disposition
No unresolved findings in this change. Two coherent implementation commits: 279d6a0 (FLAC scratch) and ff624d1 (PV boundaries). Archive task and guide updates separately; do not push.
