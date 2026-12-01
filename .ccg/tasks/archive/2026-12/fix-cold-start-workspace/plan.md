# Cold-start workspace recovery

The supplied log shows online startup failing on downloadStorageInfo before MainActivity registers its documents channel. The runtime then revokes online producers and displays the local workspace. This blocks the P0 cold-start/upgrade workspace journey; no library deletion is evidenced.

1. Register a dedicated read-only download storage plugin through the existing audio-engine initializer, before Dart executes. Keep document pickers Activity-owned.
2. Route Dart storage queries to that engine channel; remove the obsolete Activity query implementation.
3. Delegate the two affected Dart test files; add no-Activity Android engine registration coverage.
4. Run affected Flutter tests, Android compile/tests and local diff review. External Claude analysis/review is prohibited by the user.
5. Archive task and commit the coherent fix. Device cold-start/upgrade proof remains separate from host tests.
