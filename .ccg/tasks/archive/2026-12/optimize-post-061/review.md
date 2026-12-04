# Review: post-0.6.1 performance

Scope: 9cd7e845 (0.6.1 release) through b838108c, 15 commits. Review covered changed production paths for download management, local catalog/removal/statistics, shared category/wallpaper UI and Android E-AC-3 admission. External Claude analysis/review was disabled by user policy. Local independent agents inspected downloads, local data paths and rendering; final diff review is local only.

Final local review found no blocking correctness issues in the changed paths. Code commits: downloads 1a72e893; local statistics 6b5d248c. Remaining audit findings below are deferred work, not completed optimizations.

## Implemented

- P2 downloads: task notifications previously scanned a 1,000-item queued/active list 9,000 times for filtering/counts/action flags. One pass now produces all of these. Regression asserts exactly 1,000 reads, live 75% progress, lazy offscreen rows and retained configuration/topbar/actions widgets. Configuration still observes concurrency; state flags invalidate the batch menu; page state, locale/theme/wallpaper retain normal rebuild paths.
- P2 downloads: full native ledger reload used linear `_taskOrder.contains` per hydrated job and repeated front insertions. Existing `_tasks` membership now identifies new jobs; a reload prepends the reversed new-ID group once. Native reload/CAS fences and per-item batch safety remain intact. Real native-ledger regression covers externally introduced jobs, retained order, removal, retries and reopen without duplicates.
- P2 local counts: scoped SQL reads previously crossed database transport once per 400 IDs. At most 16 such queries now travel together using read-only `batch.apply`, retaining the 400-ID variable bound and existing scoped snapshot. 50,000 IDs use 8 calls rather than 125. No JSON1 requirement, schema change, persistent cache or write transaction was added.

## Measurements and limitations

Windows host, Flutter 3.50.1 / Dart 3.14.0, SDK D:/flutter. Timings are microseconds unless stated; no Android device/profile/battery evidence was collected.

- Local counts: boundaries 1/400/401/6400/6401/10000/50000, duplicate IDs and exact reference outputs passed. Transport calls: 1/1/1/1/2/2/8 versus original 1/1/2/16/17/25/125. Each query has at most 401 arguments including provider; each batch has at most 16 queries. Existing integration verifies online isolation, cumulative counts independent of history, zero/empty scope and retained displayed-order playback.
- One warmed host comparison (5-run medians): 1k IDs 9336 -> 7173; 10k 77922 -> 37092; 50k 345532 -> 261466. A later faster-host run also varied substantially. Transport counts are the reproducible contract, not a promised end-user latency ratio. Fixture statistics are sparse; these do not measure a fully populated 50k result or full browse-index latency.
- Continuation comparison on the final candidate (5-run medians): 1k IDs 2060 -> 1705; 10k 19189 -> 14867; 50k 87244 -> 57038. These host timings reinforce the variability; use the bounded transport counts as regression assertions.
- Native ledger benchmark includes SQLite/native JSON/worker transport and hydration. Initial agent baseline 1k=213105, 4k=1025563 was not comparable to subsequent host timings and is excluded from speedup claims. Same-session reference restoration/retest: 1k=38334, 4k=208631; candidate final retest 1k=46697, 4k=194198 (7-run medians). Small-case timing varies and does not establish a latency gain. The quadratic Dart membership/array-shift work is removed; native transport and hydration still dominate this fixture. Reproduce with DOWNLOAD_LEDGER_BENCHMARK=1.
- HeaderBackdrop remains unchanged. At high DPR it can create many distinct-sigma blur passes; BackdropGroup shares input but cannot imply one blur pass for distinct filter configurations. Reducing samples without device traces and pixel proof risks restoring bands/seams.

## Remaining audit findings

- P2: `_countedBrowseScope` obtains a full size-sorted index only for identities, then obtains another full count-sorted index. A compact Rust identities operation could eliminate duplicated sorting/serialization, but must preserve scope and existing request/byte budgets. Not changed in this bounded pass.
- P2: local asset removal can trigger assets/favorites revision refreshes plus the action-return refresh; stale-result guards discard results but do not cancel queued native work. A shared invalidation/coalescing change needs retained-tab/collection ownership coverage.
- P3: scan observation/location/provider paths repeat exclusion lookups; prepared-statement/batch reuse is possible. These are primary-key lookups, not full-table scans.
- P3: SAF excluded audio can still be read before exclusion filtering. Early filtering must preserve validation, scan replay/checkpoints and stability retry semantics.
- Existing synchronous completed-file menu existence checks are not newly introduced by the reviewed commits; deferred rather than mislabeled a post-release regression.

## Validation

- flutter test test/download_manager_page_test.dart test/download_manager_service_test.dart test/download_ledger_performance_test.dart test/local_play_counts_performance_test.dart test/local_play_count_sort_test.dart --reporter expanded: 32 passed.
- Download page rerun after replacing observational output with performance assertions: 14 passed.
- flutter test test/wallpaper_header_seam_test.dart test/theme_wallpaper_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart --reporter expanded: 46 passed.
- Native ledger opt-in benchmark + order regression: 3 passed after final candidate restoration.
- dart analyze --format machine: no ERROR or WARNING, 455 INFO. Earlier flutter analyze reported 456 informational findings including a temporary test print removed before the final run. Existing SDK Material deprecations/style hints are not expanded into this task.
- dart format --output=none --set-exit-if-changed on six changed Dart files: no changes.
- git diff --check: passed.
- After resuming the interrupted task, reran the five-file downloads/statistics suite (32 passed) and five-file wallpaper/navigation suite (46 passed), totaling 78 passed. Targeted analysis of all six changed Dart files exited 0 with no ERROR or WARNING and 16 existing informational findings. All six files remained formatted; working and staged diff whitespace checks passed.
- verify-change/verify-quality generic scripts could not execute under the machine's Node ESM default (`require` unavailable); their extension lists also omit Dart. Dart analyzer, formatter, focused regressions and manual diff review supply the language-specific checks. No unrelated global skill/package configuration changed.

Public README/API descriptions do not need changes: no user-visible capability/configuration changed. Existing staged fix-local-catalog-headers task archives must remain outside these commits. No credentials, build outputs or diagnostics are staged.
