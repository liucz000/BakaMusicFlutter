# Local review

## Findings

- Critical: none after local review and regression verification.
- Root cause reproduced on the production PlayerService / LyricClock / PlayerPage path: a seek discontinuity can precede periodic position delivery, but the clock subscribed only to periodic samples. A held seek from 10s to 30s left the viewport anchored at line 10 before the repair.
- Confirmed offset changes updated native saved values but retained manual browse displacement (160 layout pixels in the regression), making the alignment adjustment appear ineffective.
- The clock now receives explicit seek positions, clears sample jitter correction and rebases its interpolation epoch. Offset and seek notifications invalidate the native follow state before lyric position listeners run. The player cancels old browsing/measurement work and restores automatic following, including when the current line does not change.
- Rust still owns offset arithmetic and lyric timeline calculations. No Swift, ABI, package dependency, player route or visual design change was needed.
- Seek subscription and offset listener removal are covered after disposal; hidden lyric presentation remains suspended and catches up with the saved offset when exposed.
- Existing staged collection presentation work and unstaged native metadata changes are excluded from this commit.

## Validation

Windows host: Flutter 3.50.1 / Dart 3.14.0, shared SDK.

```text
flutter test test/ios_lyric_sync_test.dart test/lyric_clock_idle_test.dart test/lyric_offset_test.dart test/lyric_line_seek_wiring_test.dart test/lyric_browse_scroll_test.dart test/lyric_scroll_timing_test.dart test/lyric_pager_regression_test.dart test/player_landscape_test.dart test/player_progress_test.dart test/native_lyric_math_test.dart test/lyric_group_timeline_test.dart test/mini_lyric_preview_test.dart --reporter expanded
```

All 138 tests passed. The new regression file covers iOS/Android overrides, playing/paused seeks with a held native completion and delayed position samples, positive/negative/reset saved offsets, small explicit seeks versus jitter blending, hidden lyric catch-up, disposal and iOS portrait paging with animations enabled (forward/backward/repeated seeks and offset alignment).

```text
dart analyze lib/lyric/lyric_clock.dart lib/player/player_page.dart test/ios_lyric_sync_test.dart
```

No errors or warnings; two informational Material import deprecations (the established player import and matching test import). Formatting and scoped git diff checks pass. Ordinary lyric browsing, natural following, player retention, mini lyrics and shared native offset/timeline regressions remain passing.

External Claude analysis/review was not run, per the user's machine-wide prohibition. This is local review and host validation only. Apple compilation, XCTest and affected-iPhone acceptance remain pending, including real slider release, paused seek, seek while browsing, offset advance/delay/reset and hide/show. Existing iOS parity and free-account signing/renewal limitations remain open.

## Spec and status

Read the existing shared guide before writing. This repair composes existing player event and native lyric contracts, with no new parsing or numerical policy; no new spec rule is needed. The private living iOS status is updated in place. Its sanitized current scope is included as ios-status.md because that living record is intentionally ignored.
