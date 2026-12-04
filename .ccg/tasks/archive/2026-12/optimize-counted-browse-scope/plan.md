# Plan

1. Native: add `browseTrackIds` to the existing versioned JSON action dispatcher. Share browse predicates and bounded row admission with `browseIndex`; return track IDs without sorting or returning metadata. Match the preliminary sizeDesc admission, including exact 50,000-entry/8 MiB guards and existing permissive scope fields.
2. Dart: replace only the preliminary identity request in `_countedBrowseScope`. Keep early explicit-count bypass, filtered local statistics, returned count snapshots and native playback ordering.
3. Coverage: native filter/admission parity and FFI dispatch tests; real Dart reference-pipeline comparisons and invalid/frozen-count regressions. Add an optional warmed alternating host benchmark of the original public-API pipeline versus production; verify result equality without timing assertions.
4. Build the Windows native library, verify the loaded DLL, run affected native/Dart suites and formatter/analyzer checks. Apply verify-change/verify-quality with language-specific checks and local review; external Claude is disabled.
5. Update only relevant existing developer contracts if needed, archive task and create atomic commits without including existing staged archives.

## Ownership

- Native worker: rust/crates/baka-local-library/src/alphabetic.rs, native compact-scope test file/module, rust/crates/baka-ffi/src/local_library.rs and rust/crates/baka-ffi/src/local_library/tests.rs. No other edits. Own native regressions and report commands/results.
- Dart worker: lib/services/local_library_service.dart and test/local_play_count_sort_test.dart. No other edits. Own service integration and behavior regressions.
- Root: test/local_counted_browse_performance_test.dart, .ccg task/spec records and relevant existing developer README. Root builds native artifacts after native edits complete, runs integration suites and performs final review.

Both implementation workers run in parallel with disjoint files. No sub-agent may spawn further agents or invoke external Claude. Preserve others' work and unrelated staged archives.
