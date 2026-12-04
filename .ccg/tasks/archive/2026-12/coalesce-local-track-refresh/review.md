# Review: coalesce-local-track-refresh

## Result

No Critical or Warning findings in the local review. The change is limited to
revision-driven refresh scheduling in `LocalTrackList` and its regression test.

## Correctness checks

- Same-frame favorites/assets revision bursts share one post-frame refresh.
- Local remove action waits for that refresh; retained rows, scope and metadata
  remain owned by the existing request fence.
- Explicit search/source/manual loads cancel a queued notification refresh and
  advance the existing request identity.
- Disposal completes a queued refresh waiter and removes the revision listener.
- Existing manual pull-to-refresh, paging, search, playback and source-switch
  tests remain green.

## Measurements

The focused production-path widget fixture counted native-equivalent list calls:

- One remove with no parent revision rebuild: **2 -> 1** index/source/metadata
  load sequence.
- One remove with the parent session revision rebuild: **3 -> 1** sequence.
- Ten favorites notifications plus one assets notification in one frame:
  **11 -> 1** index reads.

These are host widget-query counts, not device frame-time or battery evidence.

## Validation

- `D:/flutter/bin/flutter.bat test test/local_track_refresh_test.dart`
- `D:/flutter/bin/flutter.bat test test/local_track_refresh_test.dart test/local_track_list_test.dart`
- `D:/flutter/bin/flutter.bat test test/local_track_list_test.dart test/local_track_removal_test.dart test/local_catalog_songs_test.dart`
- `D:/flutter/bin/dart.bat analyze lib/features/local_music/local_track_list.dart test/local_track_refresh_test.dart`
- `D:/flutter/bin/dart.bat format --output=none --set-exit-if-changed lib/features/local_music/local_track_list.dart test/local_track_refresh_test.dart`
- `git diff --check`

The analyzer reports only the repository's existing Flutter Material deprecation
infos in the changed production/test files.

External Claude review was not run because the machine-wide user instruction
explicitly disables it.
