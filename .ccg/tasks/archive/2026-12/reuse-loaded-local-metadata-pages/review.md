# Local review

The production change adds an all-members-present check immediately before
metadataByIds in _ensurePage. It checks at most the existing 50-member page,
uses no extra retained cache, and returns through the existing finally block so
the pending-page guard is released. It also avoids advancing the detail metadata
revision and rematerializing the complete detail track list for a cache hit.

The test checks actual callback/request behavior, not elapsed fake-clock time.
Refresh and owner changes still go through _load/_loadIndex, which fetch fresh
metadata before publication. The shortcut is only in navigation hydration, not
refresh. Existing request fencing, failed-page handling and pending-read
coalescing remain in place. Partial pages do not satisfy the cache check.

No blocking findings in local review. External Claude was not invoked. Existing
spec guidance covers cache freshness and performance evidence; no additional
rule or public README change is needed.

# Before/after evidence

Added regressions were run before changing production code. Both ordinary
list and collection-detail cases reproduced the same failure:

| Scenario | Before | After |
| --- | ---: | ---: |
| 20 revisits to an already loaded page, ordinary list | 20 reads / 1,000 requested rows | 0 reads / 0 rows |
| 20 revisits to an already loaded page, detail | 20 reads / 1,000 requested rows | 0 reads / 0 rows |

Afterward, the detail case retains the exact same track-list object. Additional
regressions hold a later-page read while repeatedly navigating, verify one
pending read, then check revisits and revision-triggered refresh. A missing
first-row case remains retryable and becomes reusable only after a complete
response. No claim about Android latency, RSS or device frame rate is made.

# Verification

- New local_metadata_page_reuse_test: 5 passed.
- Initial seven-file sweep: 80 passed, 1 failed. The failure was an outdated
  root stability assertion looking for a FilledButton removed by the recent
  catalog redesign. That fixture uses the legacy path and never reaches this
  change. The test now asserts the root bulk button remains absent while
  retaining row/artwork/playback stability checks; production UI was unchanged.
- Final four-file sweep on local_metadata_page_reuse_test,
  local_collection_stability_test, local_detail_track_view_test and
  local_collection_current_track_test: 22 passed. Combined with the 64 passes
  in unchanged files from the earlier sweep, 86 distinct relevant cases pass.
- Other passing files: local_track_list_test, local_catalog_songs_test,
  local_music_view_test and local_track_artwork_test.
- `flutter analyze --no-pub --no-fatal-infos` on all three changed Dart files:
  success, no errors/warnings. Three material.dart import deprecation infos
  remain (existing project import style, also used by the new test).
- Dart format and git diff --check: passed.
- Windows checks use D:/flutter. No APK build or Android profiling was run;
  the overall local P0 device acceptance matrix remains open.
