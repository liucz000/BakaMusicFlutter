# Local review

- Reuses the existing CollectionTrackView contract for the single active local detail snapshot. Inputs include entry-list identity, request generation, successful metadata-page revision and active language.
- Native-index searching remains native; legacy page filtering keeps the same folded matching and order. Frozen batch selection still uses its own snapshot. Source permission/playback and original-file policies are untouched.
- Successful initial and later metadata publications advance the revision before rebuild. Reset/replacement paths change request/list inputs, preventing stale tracks. The cache retains the current view only, with no global identity map or historical views.
- Deterministic 1000-song tests verify 20 unrelated rebuilds retain the exact track list and objects on indexed and legacy paths; held page completion replaces the placeholder, preserving track/asset identity; language changes invalidate placeholder text.
- 72 integration tests passed across detail view, collection viewport, real lazy-metadata locator, artwork stability, local list and batch selection. The final expanded focused tests also passed. Existing CollectionTrackView/filter tests passed (13 plus one opt-in benchmark skipped in focused run).
- Targeted analyzer passed with no errors/warnings using --no-fatal-infos; only existing material import deprecation style. git diff --check passed. Local review only; external Claude disabled.
- No device FPS/memory claim. This removes repeated materialization on unchanged UI rebuilds; actual metadata changes still rebuild their view. Existing frozen snapshot and cache invalidation spec applies; no public documentation changes needed.
