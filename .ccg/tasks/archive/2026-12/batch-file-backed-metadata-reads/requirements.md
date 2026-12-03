# Scope

Continue performance work after the catalog presentation cache. The concrete
local P0 listening journey affected here is loading the next song-list page and
materializing an ordered collection for playback from the original-file index.
`metadata_by_ids` accepts at most 64 IDs but previously reset and executed a
cached statement for each ID. Consolidate multi-ID reads in Rust while retaining
the direct single-ID path used by artwork cards.

Preserve request order, repeated occurrences, omission of missing assets/tracks,
offline asset visibility, favorite/stale flags, nullable metadata and selected
parse-error diagnostics. Retain the 64-ID bound, parameter binding and fresh
database observations across edits; introduce no schema migration, metadata
cache, original-file copy or new ABI symbol.

Compare against the immediately preceding cached per-ID implementation, not the
older uncached statement. Measure both an in-memory database and a warm file
database in Release mode, including single-ID behavior and the production
serde_json/preserve_order feature. Revisit the archived batch prototype's
small-batch regression using this configuration and retain the previous archive.
Keep host measurements
distinct from phone latency, cold disk behavior, peak memory or device proof.

Use native reference comparisons, the complete local-library test suite,
relevant JSON bridge tests, Clippy, formatting and local security/diff review.
External Claude analysis/review is disabled by the machine-wide user override.
