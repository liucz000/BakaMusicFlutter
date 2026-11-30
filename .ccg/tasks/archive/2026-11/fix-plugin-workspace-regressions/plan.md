# Implementation plan

## Scope and ownership

- Plugin worker: rust/crates/baka-ffi/src/lib.rs only, including native registry regressions in that file.
- Workspace worker: lib/features/collections/collection_page.dart and test/workspace_collection_pages_test.dart only.
- Lead: task records, integration, local quality gates, staged-scope review, atomic commits and archival.
- Validation awaiter: native/Flutter checks and ignored validation logs; no production edits.
- All workers preserve others' edits, never spawn agents, and never call external Claude.

## Parallel implementation

1. Propagate the registry's effective enabled state through native loading so disabled LX wrappers compile and validate without initializing original source. Preserve normal loading for non-registry callers, active readiness/cancellation, manifest/binding checks and cache integrity.
2. Add native regressions for uncached and cached disabled restores, explicit enable and atomic failure, plus malformed disabled source rejection. Preserve the existing Dart plugin assertions.
3. Gate artist metadata work on entities.get before acquiring a workspace request; replace capture-based liveness probes with a side-effect-free active check.
4. Preserve the strict local/remote permit boundary in the workspace fixture, cover the legitimately supported metadata request separately, and make teardown drain its owned asynchronous work even after a failed expectation. If this requires another production file, report evidence before widening scope.

## Validation and review

1. Validate changed formatting/static checks and native focused registry/migration/binding regressions.
2. Run the complete baka-ffi library suite, build the native DLL, refresh the ignored repository-root DLL and verify matching hashes before Flutter FFI checks.
3. Re-run the four formerly failing tests and related plugin variables/bindings/lazy activation and collection metadata/workspace regressions. Preserve the committed download quality regression.
4. Run the complete Flutter test suite with bounded ownership of spawned processes and live progress. Record actual results; do not hide, skip, or weaken failures.
5. Perform independent local cross-review and local CCG change/quality/security gates. External Claude review remains prohibited. Public README/guides need no repair history or internal details.
6. Commit plugin and workspace fixes separately with their tests after validation; archive the task in a final metadata commit. Do not push.

## Resumed verification scope

Original four regressions passed against rebuilt DLL. Additional metadata and failed-body cleanup scenarios require separate test entrypoints because production close permanently faults the singleton native workspace. Add test/workspace_collection_metadata_test.dart and test/workspace_collection_cleanup_test.dart; do not add a production reset. Concurrent plugin_source_request.rs edits are outside this task and excluded from its commits.
