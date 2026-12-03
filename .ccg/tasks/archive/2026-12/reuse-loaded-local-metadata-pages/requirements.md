# Scope

Continue performance work on the existing P0 local browsing/detail journey.
Alphabetic navigation calls _ensurePage even when every row in that page is
already hydrated. Avoid redundant metadata bridge calls and the resulting
detail-view materialization without adding another cache or changing playback.

Use the existing asset metadata cache to recognize complete pages. Preserve
initial and later lazy loads, in-flight coalescing, partial-page retries,
request/owner fencing and refresh/revision invalidation. Explicit refresh must
still read fresh metadata independently of navigation.

Measure actual metadata requests through the widget callbacks before/after,
and assert detail track-list identity. Exercise ordinary lists and collection
details, later pages, held reads, revisions and a partial page retry. Broaden to
local browsing, search, current-track location, artwork and playback stability.
External Claude analysis/review remains disabled by the user override.
