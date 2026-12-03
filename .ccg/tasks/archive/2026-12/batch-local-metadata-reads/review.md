# Local review

The retained implementation changes only metadata_by_ids from prepare to
prepare_cached, enabling rusqlite's cache feature and its hashlink dependency.
The original SQL, point lookups, parsing, request order and input limit remain.
The connection-local LRU defaults to 16 statements; this path uses one static
SQL key. CachedStatement clears bindings on return. This retains prepared
statements, not row results, and does not claim lower resident memory.

Reviewed the staged production diff and local rusqlite 0.40.2 cache source.
No external Claude analysis or review ran, as required by the machine override.
No blocking correctness findings. Existing shared performance conventions cover
bounded caching and behavior comparisons; no additional spec entry is needed.
No public documentation changes are required for this internal optimization.

## Behavior verification

Three new tests compare complete serialized results and errors with a frozen
original reader. Coverage includes 0/1/2/16/64/65 IDs, order, duplicates, missing
metadata, Unicode/NUL/quote IDs, favorites, stale/unavailable assets, offline
sources and 120 deterministic generated batches. Malformed selected metadata
keeps error order; malformed unselected metadata does not affect the request.
Reused statements observe metadata edits, reprepare after DDL, recover after a
parse error and still work with cache capacity zero.

- Local-library full tests with serde_json/preserve_order: 106 passed, 2 ignored.
- FFI all_metadata_page_protocol_preserves_cross_source_cursor_and_validation:
  1 passed; compilation reported one existing unused-function warning.
- Isolated release benchmark: 1 passed (explicitly run ignored timing test).
- Scoped rustfmt and staged git diff --check passed.
- verify-quality: 0 errors, 6 existing long-file warnings.
- verify-change staged check passed; its +0/-0 counts are inaccurate, so the
  actual Git diff was reviewed separately.

## Release measurements

130 indexed songs in an in-memory SQLite database, complete reads and JSON
parsing, 300 calls per sample, both paths warmed, seven alternating samples;
median elapsed host CPU comparison, not device/disk latency or RSS evidence.

| IDs per call | Original | Cached | Reduction |
| --- | --- | --- | --- |
| 1 | 22.3843 ms | 1.2844 ms | 94.3% |
| 16 | 53.6803 ms | 23.2653 ms | 56.7% |
| 64 | 129.5141 ms | 89.5671 ms | 30.8% |

A JSON-table batch-query prototype was discarded: it regressed 16-ID calls
by about 14% despite a small gain for 64 IDs. Its production code is absent.
Statement reuse preserves the original per-item behavior and improves all
measured batch sizes, at the cost of bounded retained statement memory.

Implementation commit: d45f693. Final rustfmt check uses workspace edition 2024.
