# Plan
1. Inspect remaining allocation/repeated-work hotspots and existing tests. Candidates: FLAC per-frame FrameBuf/ByteSink allocation and residual-input movement; PV glyph lookup scans sorted line starts repeatedly.
2. Add frozen-original byte-equivalence and allocation/timing coverage for FLAC. If confirmed, reuse encoder-owned scratch storage; preserve identical block boundaries and final short-frame behavior. Files rust/crates/baka-proxy/src/transcode/encode.rs and focused tests under transcode/.
3. Measure PV preparation and eliminate repeated linear line-index lookup if material. Preserve exact glyph offsets and pixels, including newlines/soft wraps/emoji. Files lib/player/realtime_pv_glyph_ink.dart, lib/player/realtime_pv_painter.dart if applicable, and existing PV tests.
4. Run relevant checks, self-review, update PERFORMANCE_REVIEW.md per change, and make atomic commits. Broaden tests only after targeted checks pass.
5. Record verified gains and limits, evolve specs only for new lessons, then archive task in a separate commit. No push.
