# Local review

No Critical or Warning findings remain. External Claude analysis/review was
intentionally not invoked, as required by the machine-wide user override.

The snapshot retains only one immutable visible list, one source/key position
map and caption flags. Native admission bounds its input at 50,000 categories.
All page mutation paths replace `_items`; query, kind and active language are
included in invalidation. Theme, text scaling and viewport metrics are still
measured by the page, outside this cache. Sorting remains native, and artwork,
refresh ownership, playback and navigation behavior are unchanged.

The first duplicate identity still wins as in the original indexWhere. Missing
or filtered-out keys return null. Cross-source keys remain distinct. Caption
flags describe only visible items, preserving row extents during filtering.
The integration regression observes the same actual card element after moving
from index 1 to 0 and back, with no artwork metadata reload for the retained card.

# Validation

Shared Windows Flutter SDK: D:/flutter, Dart 3.14.0.

- `flutter test --no-pub --concurrency=1` on local_catalog_categories_test,
  local_browse_stability_test, local_browse_page_test, local_music_view_test,
  local_catalog_songs_test, local_track_list_test and local_music_header_test:
  92 passed.
- The same command on app_page_transitions_test, secondary_navigation_test and
  adaptive_detail_workspace_transition_test: 24 passed, including intermediate
  transitions, gestures, nested detail routes and popup back handling.
- `flutter test --no-pub --dart-define=CATALOG_BENCHMARK=true
  test/local_catalog_view_test.dart`: 3 passed, including original-algorithm
  equivalence, cache invalidation/reuse, and the host measurement below.
- `flutter analyze --no-pub --no-fatal-infos` on the four changed Dart files:
  successful, with two pre-existing material.dart import deprecation infos in
  local_browse_page.dart and local_catalog_categories_test.dart. No new infos,
  warnings or errors remain.
- Dart format and `git diff --check`: passed.
- verify-change/verify-quality Node scripts cannot execute directly under the
  machine's parent ES-module package (CommonJS require error). Inspection also
  confirms their code extension inventories do not include Dart; no claim of
  coverage from those scripts. Flutter analysis, tests and manual diff review
  supply the applicable checks.

# Host CPU measurement

Alternating original/candidate execution, 3 warmup rounds and median of 10
samples. Each sample performs 20 unchanged-query rebuild calculations and 24
retained-child lookups near the end of the current catalog on each rebuild.
All records match the query. Candidate warm measurements include snapshot
lookup and map access. The original includes filtering, linear child remapping
and its unavailable-caption scan. This is an isolated reproduction of the
changed CPU work, not a Flutter frame or device benchmark.

| Categories | Original, 20 rebuilds | Cached, 20 rebuilds |
| --- | ---: | ---: |
| 1,000 | 11,470 us | 74 us |
| 10,000 | 105,396 us | 24 us |
| 50,000 | 828,314 us | 30 us |

One changed-query observation is reported separately, exposing index creation
cost rather than hiding it in a warm-cache result:

| Categories | Original filter | New filter + snapshot/index |
| --- | ---: | ---: |
| 1,000 | 61 us | 135 us |
| 10,000 | 498 us | 1,196 us |
| 50,000 | 3,621 us | 4,446 us |

Tradeoff: each changed view builds an O(N) position map and retains O(N) scoped
keys/references to eliminate repeated O(N) scans on unrelated rebuilds and each
child remap. Query changes are still O(N); this work does not promise lower
first-search CPU, RSS or device frame latency. No Android device profiling or
APK build was performed. The overall P0 device acceptance matrix stays open.

No public-facing behavior or authoring contract changed, so README updates are
unnecessary. Existing spec rules already require bounded, fully keyed caches;
there is no additional convention to duplicate into the spec.
