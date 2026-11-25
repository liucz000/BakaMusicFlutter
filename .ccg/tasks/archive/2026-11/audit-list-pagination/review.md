# Pagination audit

Reviewed HEAD a4be741b7fc5281b63d9de157dcb042fad9379b1.

## Confirmed findings (local code review)

- Warning: CollectionPage._save (lib/features/collections/collection_page.dart:629) persists _tracks immediately. Opening a 500-track online playlist, loading only its first 100 tracks and saving creates a 100-track local playlist. Charts, albums and artist collections share this path. Fetch all pages before creating/persisting the destination; fail without saving a partial snapshot.
- Warning: CollectionPage._play (same file:612) passes _visible directly to PlayerService.playQueue for Play all. PlayerService.playQueue (lib/services/player_service.dart:1536) replaces the queue with exactly those tracks and carries no pagination source. Subsequent scrolling does not append tracks to that queue. Default row taps with playList preference share the limitation.
- Warning: CollectionPage._reindex (same file:475) filters only _tracks, and the filter onChanged callback (same file:738) does not request remaining pages. A match on a later page is absent until the user loads more. The footer does offer Load more; this is incomplete list search, not a missing pagination control.
- Warning: rust/crates/baka-ffi/src/music_input.rs:44 invokes importMusicSheet once (plugin owns full-snapshot retrieval). Only sync:true rejects explicit hasMore:true/isEnd:false. First import can accept an explicitly incomplete response; MusicInputPage opens that snapshot through localLoader and cannot retrieve later pages. Do not invent an import page argument: enforce snapshot completeness or implement a supported provider contract.

## Existing pagination

- PluginDiscovery.collection forwards page to playlist, album, artist and chart methods. The chart-only early termination was removed in HEAD.
- CollectionPage increments page, merges/deduplicates results, and exposes scroll loading plus a manual Load more footer; artist albums have an independent page counter.
- SearchPage forwards incrementing pages and offers scroll/manual loading. Recommended playlist browsing has incrementing pages and a manual Load more control.
- Batch download uses independent pagination in CollectionPage._downloadTracks, until completion or no new identities.
- Empty/all-duplicate pages terminate several consumers even when isEnd:false. This prevents loops from non-paginating plugins but can truncate a provider that deliberately emits an empty/fully overlapping intermediate page. Compatibility caveat, not demonstrated with an installed provider.

## Validation

D:/flutter/bin/flutter.bat test test/chart_pagination_test.dart test/collection_sort_race_test.dart test/artist_albums_test.dart test/music_input_test.dart --reporter compact

Result: all 19 existing tests passed. These cover current chart continuation, playlist pagination during sorting, artist paging and import behavior; they do not establish regression coverage for the findings above. No device validation performed. No application code changed. No external Claude analysis/review ran (explicit user override). No new spec convention warranted by this audit.
