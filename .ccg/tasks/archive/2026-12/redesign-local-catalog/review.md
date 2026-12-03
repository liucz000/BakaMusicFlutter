# Local review

External Claude calls were explicitly disabled by the user and were not invoked.
Implementation and review used local Codex agents, compiler/static analysis and
host tests.

## Critical

None found during local review.

## Warnings addressed

- Native numeric sorting loaded unrelated long text tags outside the compact
  index budget. The query now selects only the requested key and includes that
  key in the existing budget. Native tests cover long tags and recovery.
- A layout read made before asynchronous catalog loading could overwrite a
  completed user layout save. Publication now checks the layout generation;
  a held-load regression verifies the user's choice wins.
- Closing song search during a pending clear debounce could leave the list
  loading. Closing now cancels the debounce and reloads the cleared query.

## Verification scope

Rust sorting tests cover pinyin, ascending/descending numeric values, missing
values, stable ties, invalid input, scopes and playback correspondence. Flutter
regressions cover category-specific preferences, collapsed search, lazy content,
queue confirmation/start index, shared details and transition ancestry. Host
previews and tests are not device evidence.

The generic CCG quality/security scripts do not recognize Dart/Rust (zero files
scanned), so their empty reports are not treated as code validation. Actual
validation relies on Dart analysis, Rust tests and targeted diff review.

## Validation results

- `cargo test -p baka-local-library --lib --manifest-path rust/Cargo.toml --quiet`:
  112 passed, 2 ignored. FFI collection-order tests: 5 passed, 1 ignored.
- `cargo build -p baka-ffi --manifest-path rust/Cargo.toml --quiet`: passed.
- Broad Flutter integration run: 165 passed, 8 failures. All failure groups were
  subsequently corrected and rechecked: shared Music view 22 passed; wallpaper
  plus localization 18 passed. Navigation transition, secondary navigation,
  adaptive detail, shared online/local restore, collection detail, workspace
  shell and existing track-list checks passed in the broad run.
- Category/browse/stability final group: 25 passed, including held-load layout
  persistence, narrow 200% text and landscape layouts. Song catalog group:
  5 passed, including sort propagation into both queue paths and failed saves.
- Scoped Dart analysis: no errors/warnings; existing Flutter Material import
  deprecation info remains. Formatting and `git diff --check` passed.
- Preview captures render actual Flutter widgets with fixture metadata,
  placeholder artwork and loaded text/icon fonts. These are host previews.
- Wallpaper capture now flushes paint at the same fake timestamp; original
  intermediate push/pop samples and settled header checks remain. Real native
  completion is awaited after transition samples, not by advancing animations.

Final spacing refinement was rechecked with all 25 category/browse/stability tests and three font-loaded captures. Temporary screenshot harness removed. Current scope did not introduce a new general authoring contract beyond existing native-logic and shared-presentation rules; detailed race lessons remain in this task record.
