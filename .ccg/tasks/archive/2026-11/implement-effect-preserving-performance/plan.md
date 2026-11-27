# Ownership and order

1. Lead: repair proven Git reference corruption first; preserve metadata backups and unrelated staged/source changes.
2. Native worker: Rust backup counting/encoded response reuse, manifest capability borrowing, prefetch request borrowing, and focused Rust tests/measurements. Own backup.rs, host.rs, playback.rs, narrowly backup codec section of FFI lib.rs, and dedicated related Rust tests.
3. Local collection worker: local_playlists_page.dart, collection_track_filter helpers and dedicated tests. Reuse materialized member/filter views; split history/statistics subscriptions with lead's historyRevision API.
4. Search worker: lyric_search_result.dart, search_page.dart and lyric_search_result_test.dart. Retire stale generations without independent scheduling lanes or altered selection behavior.
5. Lead: library_service.dart (artwork query skipping, async backup wiring, precise history revisions), backup_v3.dart facade, local_listen_page.dart subscription and their tests.
6. Integrate native library; run focused Flutter/Rust checks, equivalence and saved-work measurements. Run local independent review; resolve findings. Update root report with implementation evidence and limits.
7. Create signed atomic commits by coherent module, inspect exact staged paths; archive this task and commit the archive. No push.

Workers must read complete files before editing, respect .ccg/spec, avoid external Claude and further agents, and accommodate other workers' edits. Only lead commits, formats across modules or rebuilds shared native DLL. Every result includes exact validation commands/results and any remaining limitations.
