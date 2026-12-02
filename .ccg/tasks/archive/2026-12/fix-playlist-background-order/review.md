# Review

Outcome: saved custom member order owns automatic playlist detail artwork, independently of current filtering/display sorting. Existing explicit collection artwork stays authoritative. The library route no longer passes a generated thumbnail as an explicit cover. Existing Rust collection ordering is reused, including its async large-list path.

Entry prewarming reads members once, resolves saved order, warms exact hero bytes/decode/palette, then supplies a nonauthoritative initial cover until order restoration completes. The first detail load reuses that member snapshot. Page changes, newer playlist opens, workspace/context retirement and origin-route changes reject late navigation. Tab changes retire pending opens. A cached replacement uses bytes and palette immediately; failed replacement clears outdated image and tint after completion.

Validation:
- D:/flutter/bin/flutter.bat test test/playlist_background_order_test.dart test/collection_sort_test.dart test/collection_sort_race_test.dart test/playlist_order_test.dart test/playlist_import_storage_test.dart test/library_playlist_actions_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart --reporter expanded: 56 passed.
- After strengthening cold-image/cold-palette coverage and adding tab-retirement guard: D:/flutter/bin/flutter.bat test test/playlist_background_order_test.dart test/library_playlist_actions_test.dart --reporter expanded: 15 passed.
- Focused tests cover saved reorder, display sorts/filtering, reopen, addition/removal/empty state, missing artwork, explicit artwork, large-list async restoration, actual first hero image and cold palette preparation, and failed replacement.
- flutter analyze on the three changed Dart files with --no-fatal-infos: exit 0; no errors/warnings. Three existing infos remain (two Material import deprecations, one preexisting brace style in the download path).
- dart format and git diff --check passed.
- verify-change script could not start because its CommonJS .js is under a machine package with type=module. Reviewed changed-file scope, test coverage and documentation manually instead. No changes to global skill installation.

Critical: none found in local review.
Warning: no device evidence, APK build or real CDN latency measurement; host tests do not establish those. Speculative overview thumbnails retain their current behavior; clicked detail warms its actual saved-order cover. This does not change playlist membership storage or overview thumbnail semantics.
Info: no external Claude analysis/review invoked, as explicitly disabled by machine policy. README and public developer guides need no usage change; no release-history append.

Initial file-based test fixtures had pending image I/O outside the fake clock; replaced with bounded loopback HTTP fixtures and explicit asynchronous draining. Cold hero coverage uses distinct encoded images and checks actual MemoryImage bytes on the first route frame.
