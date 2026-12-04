# Local track refresh coalescing

Reduce duplicate native list queries triggered by one local song removal or
favorite mutation. The P0 listening journey is removing a song, seeing the
updated list and continuing browsing/playback without losing the current scope
or scroll position.

Measure production widget load calls before and after the change. Coalesce only
equivalent refresh requests before admission; retain revision/request fences for
mutations that arrive during a read, source changes, search and disposal. Keep
manual refresh completion, retained metadata and frozen playback counts intact.

Scope: `local_track_list.dart` and focused regression tests. No native storage,
navigation, wallpaper or original-file mutation changes. External Claude is
disabled by the machine-wide user instruction; use local review and tests.
