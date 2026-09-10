# UI redesign — 2026-09-08

## Design references
- `baka-music/composeApp/.../App.kt`: native Miuix top app bar and shell composition.
- `baka-music/feature/player/.../PlayerSurface.kt`: compact artwork-first player surface.
- `CyreneMusic/lib/pages/player_components/player_fluid_cloud_layout.dart`: artwork / controls left, immersive lyrics right.
- CyreneMusic mobile layouts: large cover, clear track metadata and thumb-reachable transport.

## Implemented
- Real `MiuixTopAppBar` with per-tab collapse behaviors; isolated primary scrolling so cached pages do not drive one another's headers.
- Miuix search input, named source selectors, session search history, empty/loading/error states, cover rows and play-all action. Generation tokens reject stale search responses.
- Artwork-first mini player, progress rail, queue access and slide-up player transition.
- Now playing: large artwork, subtle moving artwork-derived background, white transport, favorite state, repeat/shuffle, cover/lyrics toggle, edge-faded 28px lyrics. Existing lyric clock, measured viewport, word timing and seek preview remain in place.
- Wide layout defaults to artwork/lyrics columns; short windows and large text use scrolling controls.
- Miuix settings groups; shared artwork treatment in the queue; existing library content retained.
- Material fallback colors now use Miuix semantic colors rather than independently seeded accents.

## Validation
- Android emulator: compiled and launched; inspected shell/search, settings and large-cover player during iteration.
- `test/ui_layout_test.dart`: 320×320, 320×480, 390×760, 900×600; cover and lyric modes; controls reachable after scrolling; absent artwork placeholder.
- Full test output: `artifacts/ui-redesign-tests.log`.
- No external services, source APIs, database schema or playback resolution rules changed.

## Notes
- Search history is session-local; it is not a fabricated recommendation feed.
- Network search/cover/lyrics still depend on the existing sources.
- Background motion honors the platform's reduced-animation setting. GPU profiling on physical hardware remains separate from emulator visual checks.
