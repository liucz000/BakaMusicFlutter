# Portrait tablet layout audit (2026-09-13)

## Finding and policy

`b85a11b` corrected shell navigation and the library workspace, but the player
composition, initial lyric selection and queue presentation still treated width
alone as landscape. A 1200 x 2000 portrait window exceeded those breakpoints.
Physical resolution is not a Flutter logical size: density must also be tested.

This fix uses the existing `AdaptiveLayout` safe-window orientation policy
(before IME resizing), then checks the width budget:

- Player: split only in landscape with at least 560 logical pixels available.
  Portrait/square windows use retained cover/lyric paging and default to cover;
  explicit user page selection is preserved. Composition and initial selection
  share `NowPlayingLayout.usesSplit`.
- Queue: continuous portrait/square windows use the full-width modal instead of
  a trailing panel. Landscape retains the 840-pixel width/280-pixel visible-height
  budgets. Real book/tabletop display-region handling remains unchanged.

## Other audited layout decisions

- Shell navigation/header and library master/detail workspace already gate on
  safe-window orientation following `b85a11b`; no changes required.
- Collection header/details already use the safe-window aspect ratio.
- MV options already choose a side popup by aspect ratio, not width alone.
- Dialog `shortestSide`, content max-width/gutters, icon-setting wrapping and MV
  control compactness are space/size policies, not landscape selection; retained.
- No Rust playback, lyric parsing/timing or rendering migration changes.

## Host validation

Windows, Flutter 3.47.2, Dart 3.13.2. Test temp files redirected to
`D:/baka-layout-test-temp` after the initial run exhausted C: temp storage.

Passed **63 tests**:

```powershell
flutter test --no-pub test/ui_layout_test.dart test/lyric_pager_regression_test.dart test/player_landscape_test.dart test/queue_panel_test.dart --reporter expanded
```

Passed **88 tests**, including the required navigation transition guards:

```powershell
flutter test --no-pub test/adaptive_layout_test.dart test/adaptive_detail_workspace_test.dart test/foldable_layout_test.dart test/shell_top_bar_test.dart test/secondary_landscape_test.dart test/immersive_lyrics_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart --reporter expanded
```

`dart analyze` on all seven changed Dart files: no issues. `git diff --check`:
passed. New regression coverage includes 1200 x 2000 portrait / 2000 x 1200
landscape, square windows, DPR 1/1.5/2, light/dark player composition, keyboard
resizing, safe insets, constrained width, default cover selection, swiping,
rotation with retained lyric state/scroll position, and queue reading anchors.

## Device follow-up

Host tests are not tablet device proof. On the reported 2000 x 1200 tablet,
verify cold-open portrait cover, swipe both ways, rotate while viewing lyrics,
open/rotate/close the queue, and return to the shell. Confirm portrait bottom
navigation and single-pane library, landscape split player, and no lost playback
or lyric scroll state. Record actual logical window size/density if results differ.
