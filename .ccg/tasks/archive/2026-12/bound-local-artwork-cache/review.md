# Local review

No blocking findings remain. External Claude analysis/review was not invoked,
as required by the machine-wide override.

The existing weak per-library ownership is preserved. Each library now has a
completed-result LRU capped at 256 entries and a separate pending-read map.
Completed hits remove/reinsert their key to promote recency and return a
SynchronousFuture, including cached null results. New results enter the LRU on
completion. In-flight work is not evicted by completed-result pressure.

Observation stamps still include locator, size, modification time and metadata
revision. Starting a different stamp discards the old completed entry. Only the
current pending object may publish a completed record or remove itself after
failure. Older callers still settle, but their late success/error cannot replace
or delete the newer result. No native extraction, source/file, network, decoder,
settings or navigation logic changed.

Tradeoff: revisiting a completed lookup after its eviction requires a fresh
native lookup. Mounted widgets retain their own Future/result and recent hits
remain synchronous. The bound applies to completed address/result records only,
not decoded image pixels or active I/O. Pending requests remain represented
until settlement, and there is no claim of fixed RSS or a fully bounded total
cache under indefinitely stalled I/O.

# Evidence and validation

Before implementation, a regression visited 2,048 distinct completed lookups,
then revisited the oldest. It reproduced indefinite retention: the native read
count stayed at 1 instead of the expected 2. After implementation, all newest
256 results are synchronous hits without rereads; revisiting the evicted oldest
result starts a second read. A recency test proves a touched early record
survives while the next untouched record is evicted. This is entry lifecycle
evidence, not a measured heap/CPU/FPS reduction.

A held read remains exactly the same Future across 2,048 other completions.
Additional tests cover synchronous native completion, sync/async failures and
retry, all four old success/error and completion-order combinations, library
isolation, every stamp field and offline behavior. Existing widget regressions
verify recreated rows receive cached art in their first frame and preserve
painted detail covers through light/dark portrait/landscape transitions.

- Initial cache and row-artwork tests: 13 passed.
- Five-file consumer sweep: 71 passed, 2 timed out in old homepage-to-category
  tests. Those tests used only pumpAndSettle after opening the Rust-ordered
  category page. They now also yield real time until native ordering finishes,
  matching existing category test practice. No timeout or production behavior
  was weakened; completion is asserted before continuing.
- Final local_home_collections_test, local_artwork_cache_test and
  local_track_artwork_test: 25 passed, including the added synchronous-result
  regression. Together with the 62 passes in unchanged consumer files from the
  preceding sweep, 87 distinct relevant tests pass.
- Other passing files: local_collection_stability_test,
  local_browse_stability_test, local_catalog_categories_test and
  local_track_list_test.
- Targeted Flutter analysis of the service and new cache test: no issues. Final
  analysis including the adjusted home test, with --no-fatal-infos: no errors or
  warnings; one existing material.dart deprecation info in the home test.
- Dart format and git diff --check passed. Windows checks use D:/flutter.
- No Android build, device timing, RSS or power measurement was performed.

The reusable pending/completed eviction and stale-result ownership rule was
added to the existing shared performance spec. No listener-facing behavior or
authoring contract changes require README updates.
