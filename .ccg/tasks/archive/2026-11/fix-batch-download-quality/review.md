# Review and validation

## Local independent review

- Critical: none.
- Warning: none attributable to this change.
- External Claude calls were skipped under the explicit machine-wide user override; no external review is claimed.
- Confirmed narrow retry request allowlist, worker-drain and revision/generation guards, completed-transfer preservation, and rejection of changes to transferred audio quality.
- Confirmed task-owned quality checks use the frozen resolver catalog; generic media/playback behavior remains unchanged.
- Confirmed default download quality persists independently from playback, batch choices are temporary, and the new control stays in the existing download settings card.
- Existing informational finding, deferred: the old setQualityPolicy implementation does not reload SharedPreferences' optimistic cache after a rejected write. The new default-quality setter does recover its own failed writes.

## Validation

- Native baka-ffi library suite (`cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib`): 515 passed, 0 failed, 17 ignored (67.32 seconds).
- Native debug library build: passed. Refreshed the ignored repository-root DLL used by Windows LoadLibrary; SHA256 matches the freshly built target artifact.
- Changed Dart files: format check passed, zero changes.
- Changed Rust files: scoped rustfmt check passed.
- git diff --check: passed.
- Preference/policy tests: 19 passed in targeted runs.
- Settings/batch UI tests: 14 passed in targeted runs.
- Targeted Dart analysis: no errors or warnings; pre-existing informational lints only.
- Final actual-download FFI regression (`flutter test --no-pub test/quality_download_ffi_test.dart --reporter expanded`): 1 integration scenario passed (about 3 seconds); verifies actual lower/higher/skip provider calls, durable failed-job retry, current policy/manual retry, explicit changed quality, known per-song metadata, narrow resolver catalog, and interrupted partial reopen with distinct bytes/no stale Range. Final fixture formatting and analysis passed.
- First full Flutter invocation was interrupted before a final exit result. Its last progress record was 2,524 passed, 15 skipped, 5 failed at 15:33; 300 distinct test files were observed.
- The batch landscape failure was introduced by the new settings dependency in a previously standalone fixture. Updated test/landscape_overlay_test.dart to initialize/close the real service, seed flac, exercise a short-landscape temporary 192k selection, and preserve lazy-list/rotation assertions. Production initialization was not weakened.
- The other initial failures were two disabled-LX replacement assertions in plugin_lx_import_test.dart, plugin_lx_upgrade_test.dart's legacy row cardinality assertion, and workspace_collection_pages_test.dart's local-detail assertion. These remain under assessment; no baseline success/failure is claimed.
- Continuation run: 87 files absent from the initial progress log, the final two potentially interrupted files, and all four failed files (93 files total). Result: 348 passed, 8 skipped, 4 test cases failed. The failed workspace test then hung in tearDownAll; only its verified continuation Flutter test worker was stopped, so that cleanup is recorded as incomplete. Complete file lists/logs are retained in ignored artifacts/batch-download-quality/.

## Evidence limits

No APK build, physical-device test, or device UI verification was performed. Automated tests use local deterministic HTTP/plugin fixtures; they do not prove third-party catalog availability or a live provider account's entitlements.


## Final validation outcome

- Standalone final landscape file: 6 passed, 0 failed, including saved flac default, a real 192k dropdown choice at 568x320/1.6x text, retained selection during rotation, and unchanged persisted default.
- The initial full invocation plus the explicit continuation attempted all 387 discovered test files. This is not a green full-suite result: four non-download test cases remain failed, and the workspace failure's cleanup was stopped after it stalled.
- Remaining failures: plugin_lx_import_test.dart (two disabled replacement/activation cases), plugin_lx_upgrade_test.dart (legacy row cardinality), workspace_collection_pages_test.dart (unexpected plugin-permit capture count for local detail). These reproduce in the continuation, outside download admission/retry execution. Their implementation paths were not modified. No baseline run was performed, so they are not claimed to be proven pre-existing failures.
- Do not broaden this download fix into plugin migration or workspace permit behavior. Keep those failures visible for follow-up.
- No blocking finding in the independent scoped review of the download implementation; all affected download/default/policy/UI/FFI regressions passed. No external Claude review ran.


## Delivery

Download fix and related tests/spec committed atomically as `a7f4ecd2adfa4d370cd19e5dd1ac1ce0c85ee70c`. No push was requested or performed. Task records are archived separately.
