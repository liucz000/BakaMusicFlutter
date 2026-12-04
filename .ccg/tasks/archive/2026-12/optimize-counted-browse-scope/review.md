# Review and measurements

## Scope and implementation

Local play-count sorting previously requested a size-sorted full index solely for track IDs, then queried scoped statistics and requested a second count-sorted index. The compact native identity action shares the existing predicates/admission, skips preflight sorting/permutation and returns only track IDs. Titles and numeric size keys still participate in the exact former preflight budget inside Rust. The first database read and bounded row construction remain.

Preserved contracts: global visible-asset deduplication, explicit-source membership, permissive legacy filter fields, unknown-source empty results, original search escaping, unavailable entries and exact 50,000-entry/8 MiB preliminary limits. Supplied counts retain independent validation and displayed count snapshots remain authoritative for retained playback. The existing JSON action dispatcher is reused; no new C ABI symbol or database schema is introduced.

## Host evidence

Windows, shared D:/flutter SDK, debug native DLL. Fixture imports 1,000/10,000 observations through bounded native batches and seeds dense cumulative statistics. The original public-API reference retains both full-index reads; every measured result must equal its frozen expected output. Payload observation closes/reopens native ownership outside timed sections. Two warmups precede seven timed alternating samples per variant.

| Entries | Original preflight JSON bytes | Compact bytes | Original pipeline median us | Compact pipeline median us |
| --- | --- | --- | --- | --- |
| 1,000 | 176,027 | 39,001 | 25,942 | 23,680 |
| 10,000 | 1,760,027 | 390,001 | 279,088 | 245,121 |

Final standalone comparison: preflight payload about 78% smaller; complete measured pipeline about 9%/12% faster for these fixtures. This does not claim elimination of an entire native query. Re-encoded decoded JSON sizes compare response payloads, not process RSS or peak memory.

Before replacement, original DLL baseline-only medians were 47,682/892,626 us; an earlier candidate comparison overlapped other tests and produced 146,038->126,130 / 474,552->418,298 us. These cross-run timings vary and are excluded from improvement ratios. The final ratios use only same-run alternating comparisons without this task's other suites running.

Reproduce: set COUNTED_BROWSE_BENCHMARK=1 and run `flutter test test/local_counted_browse_performance_test.dart --reporter expanded`. COUNTED_BROWSE_BASELINE_ONLY=1 runs only the original reference. This measures host browse/SQLite/native JSON work, with no Android frame, release-build, battery or peak-memory proof.

## Validation and review

- `cargo test --manifest-path rust/Cargo.toml -p baka-local-library --lib --locked`: 124 passed, 2 ignored. New tests include all six filter predicates, visibility deduplication, Unicode/literal search, coercion, retained results, exact 50,000/50,001 cardinality and exact 8 MiB plus one byte (including selected numeric keys).
- `cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib local_library:: --locked`: 78 passed, 2 ignored. New versioned C ABI regression covers actual action dispatch, required scope, unknown fields/op, version, stale/closed handles and invalid queries. Existing unrelated unused-function warning remains.
- `cargo build --manifest-path rust/Cargo.toml -p baka-ffi --lib --locked`: passed. Replaced only ignored root host DLL and verified SHA256 matches built artifact: 5080FC3C20BC0CB4CAB38342B71463F00E0EF91043CC9B93CC1F9FEF7DBA1473.
- `flutter test test/local_play_count_sort_test.dart test/local_play_counts_performance_test.dart test/local_catalog_songs_test.dart test/local_library_service_test.dart test/local_counted_browse_performance_test.dart --reporter expanded`: 18 passed, 1 optional benchmark skipped. Covers original-pipeline equality, scoped statistics, invalid/explicit/frozen counts, unavailable sources, shared-list playback and existing service behavior. Final opt-in standalone benchmark: 1 passed.
- Targeted Dart analyzer: exit 0, no findings. Three changed Dart files formatted with no pending changes. Four changed Rust files passed `rustfmt --check --edition 2024 --config skip_children=true`. Targeted whitespace checks passed.
- Broad `cargo fmt ... -p baka-ffi -- --check` finds pre-existing formatting in app_link.rs, artwork_request.rs, lib.rs and music_identity.rs; those unrelated files remain untouched. Owned-file format checks passed.
- Applied verify-change and verify-quality using exact scripts copied into a temporary CommonJS package, since this host no longer accepts the old default-type flag. Change report passed; four Rust files were scanned with zero errors and two file-length warnings for the existing large FFI module/test file. Generic tools omit Dart, so Dart analyzer/formatter and runtime tests provide coverage. No installed skill or Node configuration changed.
- Independent local review: no Critical or Warning findings. Info: membership tests compare sets and cannot alone prove that unnecessary sorting stays absent; code review verifies direct identity extraction, and the optional benchmark reports measurements without timing thresholds. External Claude was not invoked.

No public feature/configuration changes require README edits. Added only the relevant internal shared performance contract. Preserve unrelated staged fix-local-catalog-headers archives and concurrent wallpaper code/tests/memory/spec edits; exclude them from this task's commits.
