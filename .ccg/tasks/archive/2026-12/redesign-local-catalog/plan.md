# Plan

1. Native: implement validated song and category ordering through existing local-library commands; test complete order, query scope and ties.
2. Category UI: redesign LocalBrowsePage with compact artwork rows, contextual search and independent persisted sort, preserving shared collection routes.
3. Shared shell/song UI: category-first navigation, collapsed search, song sorting, useful counts and playback action; retain lazy native-backed lists and queue confirmation.
4. Verify targeted Flutter/native tests, shared-entry and navigation regressions, review diff locally (external Claude is explicitly disabled).
5. Archive task and commit the coherent feature. Device evidence remains separate from host tests.

Ownership: native worker owns Rust local-library sorting, FFI local_library.rs and Dart local_library_service.dart; category worker owns local_browse_page.dart and its new category tests; lead owns local_music_view.dart, local_track_list.dart, shared sort preference widget and integration tests. Workers must not spawn further agents.

Layout scope includes shared MusicTrackRow/MusicTrackTile compact presentation plus localized controls and current README guidance. Category layout selection is persisted independently and default grids adapt to text scale. Final review must cover a completed layout save during a held catalog load.
