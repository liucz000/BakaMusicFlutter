# Reuse local category snapshots for sort changes

Avoid re-reading the complete category index when the user changes only the
sort order. Retain the source-order result for the current library/source/kind/
revision and apply the selected native ordering to that snapshot. A manual
refresh or changed revision must still fetch fresh index data.

Acceptance: a sort selection performs no additional `collectionIndex` call;
a revision change performs a fresh read; order and existing search/layout
behavior remain unchanged.
