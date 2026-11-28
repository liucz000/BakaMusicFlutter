# Local playlist actions: completion review

## Scope and outcome

- Added the refresh icon in the shared collection menu.
- Replaced redundant playlist-card overflow navigation with Add songs while
  preserving normal card-tap navigation and the shared detail viewport.
- Added a searchable, paged local-library selection page with a 1,000-song
  selection limit and English/traditional Chinese strings.
- Rust validates each track/asset pair and appends the batch in one immediate
  transaction, retaining selection order and skipping existing members.
- The bridge adds a JSON action, without a new exported FFI symbol or schema
  migration. Original audio, playback and saved queues are unchanged.
- Closes the existing P0 playlist-maintenance acceptance condition, including
  building an empty playlist. This does not establish overall P0 completion.

## Findings addressed during local review

- Critical: a save completing during a system-back animation could pop the
  origin route because State was still mounted. Captured the initiating route
  and require it to remain current before closing the picker. A held-save test
  failed against the original implementation and passes with the guard.
- Warning: setting the selection callback to null while saving changed row
  rendering back to ordinary playback/actions. Keep selection mode active and
  use the existing busy guard to reject selection changes/repeated submissions.
  A held-save regression reproduced the missing checkboxes before the fix.
- Strengthened the Rust test to insert a valid identity before an invalid pair
  in the same batch, then verify rollback and contiguous positions on retry.
  Also cover an oversized selection, an empty selection and a missing playlist.
- Added translated failure/retry tests that retain the selected identities and
  avoid exposing private native error text.

## Validation

- `cargo test -p baka-local-library --lib`: 93 passed, 0 failed, 1 ignored.
- `cargo test -p baka-ffi --lib local_library::`: 67 passed, 0 failed.
- `D:/flutter/bin/flutter.bat test --no-pub
  test/local_playlists_page_test.dart test/local_playlist_service_test.dart
  test/local_track_list_test.dart test/app_page_transitions_test.dart
  test/secondary_navigation_test.dart
  test/adaptive_detail_workspace_transition_test.dart --reporter expanded`:
  101 passed, including the async-return regression and the real Rust bridge.
- Targeted Flutter analysis of the eight changed Dart files: 0 errors,
  0 warnings, 6 info diagnostics. Five are Material-library deprecations using
  the existing import convention; one is an existing collection-page brace
  lint. Default analysis exits 1 for these infos; the explicit
  `--no-fatal-infos` run exits 0. No analyzer rules were changed or suppressed.
- `rustfmt --edition 2024 --check` on the two changed Rust files: passed.
- Checked all four added localization keys against both JSON catalogs and the
  generated Dart catalog: synchronized.
- CCG quality checker scanned the two changed Rust files: 0 errors; existing
  large-file warnings remain in both files. The generic checker does not
  analyze Dart; Flutter analysis and widget tests cover those changes.
- `git diff --check`: passed.
- CCG staged change analysis: passed; the informational JSON/configuration
  documentation reminder is addressed by the synchronized catalogs and this
  task record. Inspected all 16 staged paths; no logs, generated binaries,
  credentials, local settings or unrelated task files are staged.

## Review boundaries and retained observations

- External Claude analysis/review was not invoked, as required by the explicit
  machine-wide user override. Review was local.
- The combined widget run emitted non-fatal drag/hit-test warnings in existing
  reorder/create/delete scenarios; all assertions passed. It is not claimed to
  be a warning-free test run.
- Validation is host/unit/widget evidence, not Android or iOS device proof.
- The CCG scripts were run from an ignored local CommonJS copy to avoid the
  machine-wide package's ES-module interpretation. Tool sources were unchanged.
- Recorded the async route-ownership and retained selection-mode lessons in
  `.ccg/spec/guides/index.md`. No unrelated framework migration or refactor was
  included.
