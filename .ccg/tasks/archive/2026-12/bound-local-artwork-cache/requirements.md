# Scope

Continue performance work on the existing local P0 long-library browsing
journey. A long-lived LocalLibraryService previously retained every distinct
completed artwork lookup in an unbounded identity map. Limit completed lookup
retention without changing native extraction, source authorization or image
decoding. This does not close the overall P0 device acceptance matrix.

Keep 256 completed lookups per library, promote hits and evict old completed
records. Preserve synchronous hits, including absent artwork, and keep pending
reads shared separately so completion-cache pressure cannot duplicate native
work. Preserve observation/revision keys, per-library identity, offline skips,
retry after failures and superseded-result isolation.

Reproduce retention before changing production code. Verify eviction/reuse,
held reads, synchronous resolution, failures, old/new completion orders and
actual list/home/category/detail consumers. Record retained-entry behavior
separately from image pixels, RSS, outstanding I/O and Android device evidence.
External Claude calls remain disabled by the machine-wide user override.
