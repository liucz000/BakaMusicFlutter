# Batch visible category artwork metadata

Reduce per-card native `metadataByIds([firstAssetId])` calls in local album,
artist and folder browsing. The P0 journey is opening local Library categories,
seeing the first visible artwork, and scrolling/opening a collection normally.

Measure real widget bridge call counts with multiple visible category cards.
Coalesce IDs from the current frame into bounded batches; retain lazy loading,
artwork fallback and request/owner correctness. Do not fetch metadata for
offscreen categories or change catalog scope/order.

Scope: local browse-page artwork loading and focused tests. Native schema,
metadata policy, navigation, playlist behavior and original media stay intact.
