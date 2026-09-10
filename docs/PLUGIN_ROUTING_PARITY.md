# Plugin routing parity — 2026-09-11

Reference: local BakaMusic `src/shared/plugin-manager/main/{plugin,plugin-methods,lx-plugin-manager}.ts` and `lx-adapter.ts`.

## Implemented contracts

- Ordinary plugins own search, metadata, lyrics, comments, lists and their original playback API. LX overrides only music URLs and declared quality capabilities for supported platforms. Disabling LX restores ordinary quality choices.
- Quality menus use the complete active LX source capability list, not its intersection with ordinary track metadata. Existing per-quality sizes remain available; absent sizes stay unknown.
- LX request conversion mirrors upstream `replaceLxMusicQualities(..., true)` before `toLxMusicInfo`, retaining known hashes and creating supported quality descriptors.
- Lyrics start at track selection, independent of URL resolution and player-page visibility. Player and desktop lyrics retain the original track (or explicitly associated lyric source), rather than following automatic audio fallback. A bounded shared request cache avoids duplicate requests; errors and empty results are retryable.
- Ordinary source resolution and metadata hydration run concurrently in Rust. Direct results do not wait for metadata; failed resolution retries with enriched metadata while preserving identity. Request cancellation drops both futures.
- Per user preference, each quality URL attempt retains its 3-second timeout and immediately proceeds to the next supported quality; the existing total request budget remains 30 seconds. LX menus use known capabilities immediately without waiting for ordinary metadata.

## Verification and remaining parity

`test/lx_plugin_routing_test.dart` covers LX Master descriptors/menu/playback, ordinary API routing, restoration and concurrent lyric/metadata requests. Existing source, download and lyric suites remain part of validation.

This change is not a claim that all plugin management behavior is byte-for-byte equivalent. Upstream LX URL probing/retry policy, update lifecycle and all real-provider behaviors still need a separate parity audit. The supplied paid script was inspected locally for its declared capabilities; it and its embedded credentials are not copied into fixtures. Live playback across every platform/quality and Android device verification remain outstanding.
