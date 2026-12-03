# Plan
1. Root: trace Android sample and preserve private device evidence outside version control.
2. Worker exporter: implement TTML embedded document serialization in native export.rs and export unit regressions; retain existing LRC APIs.
3. Root: integrate native FFI and Dart embedding/search, repair TTML roundtrip flags/timing and rank embedded rich versus sidecar.
4. Worker integration: extend actual audio tag/download/local-editor roundtrip tests after contract handoff.
5. Run targeted Rust and Flutter tests, native rebuild, Android verification/build where feasible; independent local review, fix findings; atomic commit and task archive.
