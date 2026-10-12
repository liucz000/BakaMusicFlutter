# Project instructions

## Local Flutter SDK preference (2026-10-12)
- Windows development, validation and builds use the shared SDK at `D:\flutter`.
- Do not select a temporary project-specific Flutter SDK as the default. Keep
  local SDK selection in ignored `android/local.properties`; shared build
  scripts retain configurable SDK resolution rather than hardcoded host paths.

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

## Navigation transition regression guard (2026-09-12)
- Ordinary secondary pages must use `AdaptivePageRoute` and the shared
  `appPageTransitionsTheme` on the root MaterialApp (including its home route).
  Keep outgoing content/wallpaper painted until the incoming route covers it;
  never fade both routes through a solid theme surface or hide the origin at push.
- Preserve the library workspace's transparent base route and transition-aware
  underlay. Retaining State alone does not guarantee a painted frame.
- System-back delegation from `NavigatorPopHandler` must use `maybePop`, never
  force-pop a nested Navigator's base route. Cover real `WorkspaceShell` ancestry,
  popup dismissal and the following back event; a standalone page test is insufficient.
- In-place dialogs must intercept back before tab history. Keep the local popup
  host full-window, outside content IME padding, and measure keyboard displacement
  so already-consumed insets cannot raise an editor twice.
- Navigation/theme changes must run `app_page_transitions_test.dart`,
  `secondary_navigation_test.dart` and `adaptive_detail_workspace_transition_test.dart`.
  Check frame zero AND intermediate push/pop frames, nested routes, Android
  predictive-back and iOS cancelled/completed gestures; settled-only tests miss
  flashes. Cover light/dark and portrait/landscape; keep device proof separate.

## iOS progress tracking preference (2026-09-12)
- Treat `docs/IOS_STATUS.md` as the living source of truth for iOS progress and
  `docs/IOS_WORK_PLAN.md` as the implementation plan. Read both before iOS work.
- Update the status document during every iOS task: mark work in progress when
  starting, then record meaningful implementation changes, validation results,
  blockers, scope decisions and next steps as they occur, not only at release.
- Before ending a turn, keep the status accurate even when work is incomplete.
  Include related status updates in the same atomic commit as each iOS feature
  or fix. Do not commit unfinished code just to publish a progress update.
- Distinguish implemented, awaiting verification and verified complete. Never
  present host tests, simulator tests or planned capabilities as device proof.
- Record test commands/results, device/OS/tool versions when available, and
  relevant evidence/commit references. For the current commit, say "this commit"
  rather than attempting to embed its own hash; backfill references later.
- Keep pending parity work and free-account signing/renewal limitations visible.
  Do not put Apple account details, credentials, profiles or device identifiers
  into the status document. This is a persistent project instruction.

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

## Android local music source policy (2026-10-02)
- Android local music must index and play original local source files directly.
- Do not copy music into application storage or introduce a copy fallback when a
  provider, volume or permission is unavailable. Report the source availability.
- Existing managed imports may remain readable for compatibility; do not delete
  or silently retarget them. Index databases and artwork caches are not music copies.

## Local music product delivery discipline (2026-10-04)
- Treat local music as a feature of the same BakaMusic app. Reuse the original online UI language, components, wallpaper, navigation and player; component reuse alone is not proof of a coherent user experience.
- Prioritize complete user journeys and P0 release gates over repeated internal download/isolation refinements. Each new internal task must identify the concrete P0 acceptance condition it blocks; otherwise defer it.
- Keep engineering terminology, validation caveats and experimental status in developer documentation, not ordinary listening flows. User messages must explain the result and useful next action without overstating capabilities.
- Halcyon source references must distinguish proposed rules, implemented behavior and visually/device-verified experience. Reading source is not proof of having run or validated the reference app.
- Report P0 by implementation, product integration and device evidence. Commit/test/slice counts are not completion percentages. Do not start P1 before the frozen P0 acceptance matrix closes.
- Follow docs/design/local-music/PRODUCT_DELIVERY_PLAN.md for the reprioritized work order; keep pending work visible without continually expanding P0.


## Workspace product preference (2026-10-05)
- After the user confirms enabling workspaces through repeated About/version taps, future launches default to online music. Confirming does not switch the current listening session or autoplay a saved queue.
- Workspace mode switching belongs only inside the shared Settings workspace card. Do not add a global pinned workspace switcher or take top safe-area space from ordinary pages.
- Remember-last is an explicit Settings choice; turning it off restores online startup. Preserve existing saved preferences and queue drafts during upgrades unless a separate migration is explicitly implemented and verified.

## Local collection UI ownership (2026-10-07)
- Local music is an extension of the original online BakaMusic app. The local-only presentation before online is enabled is a temporary product entry, not a separate app or a second design system.
- Local playlists, favorites, albums, artists and folders must use the actual shared online collection detail viewport and page frame (`CollectionView`, `CollectionPageFrame`), including the floating player and current-track locator. Do not copy the header/layout into another local implementation.
- Keep source authorization, original-file availability, native identity, ordering and playback confirmation in local data/actions. Adapt these into shared UI; do not expose developer descriptions or duplicate settings/navigation for them.
- A shared row or card alone does not satisfy detail-page parity. Validate the whole route, hero, toolbar, lazy song viewport, player/locator, editing and return journey.

## Android install entry preference (2026-10-07)
- Android ordinary builds must default to the local entry without requiring BAKA_LOCAL_STARTUP=true. Fresh/locked preferences start local; desktop entry and explicit developer overrides remain separate.
- Settings > About > version requires five consecutive activations and explicit confirmation to enable online. Once enabled, switch local/online only in Settings, and preserve the previously agreed future-online/remember-last startup policy and saved queues on upgrade.
- Do not add a playback queue card to the online Library overview. The existing minibar/player queue affordance owns that action.


## Local home content and Library overview
- Design the actual local page content and listening journeys, not only tab names or responsibilities. The current four entries are Home / Music / Library / Settings; see docs/design/local-music/UI_REDESIGN.md.
- Local Library must reuse the actual online overview sections (favorites, history, listening statistics, playlists). Favorite actions belong in song menus and a separate favorites collection, not a song-list filter toggle.
- Local category cards show their first member's artwork through the existing cache resolver; do not present empty decorative category cards when artwork exists. Keep source controls secondary to music browsing.
- Reference NagoMusic and RawS-Music source with exact versions and paths; source inspection does not prove running their UI. Keep real local history separate from online history, and do not label native-order previews as recommendations or recent additions.


## Global desktop lyrics (2026-10-08)
- Desktop lyrics are shared playback functionality, independent of local/online workspaces. Both Android startup entries must initialize the same service after playback restore and before workspace activation; both Settings pages reuse DesktopLyricPreferences.
- Overlay settings writes must await initialization and persist globally. Verify notification actions and opacity restoration through a real service test and separate device evidence; a visible notification button alone is not proof of a bound action.
