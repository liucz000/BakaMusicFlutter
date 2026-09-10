# Project instructions

## Atomic commits (2026-09-10)
- After completing each feature or fix, run relevant checks, review the diff,
  and create an atomic Git commit without waiting for another user request.
- Each commit must cover one coherent change, including its related tests and
  documentation. Split unrelated work; never include unfinished changes merely
  to make the working tree clean.
- Inspect staged files before committing. Exclude credentials, local settings,
  build output, caches and device diagnostics. Respect commit hooks.
- Report the commit hash and validation outcome. Do not push unless requested.

## Code context
Prefer `mcp__fast-context__fast_context_search` for exploratory code search when available.

## User architecture preference (2026-09-08)
- All requested functionality should prioritize native Rust implementation.
- In particular: lyric decryption, format parsing, Baka-specific lyric repair,
  duet/background-vocal rules, and timeline calculations belong in Rust.
- Flutter is responsible for UI rendering, layout and gestures. Keep JS only
  where required by existing third-party plugin execution contracts; do not
  implement new heavy application logic by embedding JS frameworks.
- Port behavior, not only basic format support. Compare against BakaMusic's AMLL
  integration, including translation/romanization, vocal layout and timing.
- Cover/lyrics horizontal paging follows XianYu-Music-Mobile with retained state.
- Do not label a partial native migration complete; record remaining parity work.

## Lyric rendering decision (2026-09-10)
- Use Flutter for lyric typography, painting, layout, compositing and gestures.
- Keep Rust lyric decryption, parsing, Baka repairs, vocal rules, timeline and
  numerical motion calculations. Do not resume a pure Rust rendering migration.
- The native texture renderer is archived behind the non-default
  `native-lyric-renderer` Cargo feature; production must not enable it.

## User settings UI preference (2026-09-09)
- Every settings option must be placed inside its corresponding shared section
  container/card, including download paths, playback and background options.
- Do not leave standalone setting rows, switches, selectors or path controls
  floating outside section containers. Group related options consistently.
- Reuse the existing settings container pattern with consistent padding, rounded
  corners and separators; check all settings sections for omissions whenever
  adding or changing settings UI.
