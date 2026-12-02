# iOS lyric synchronization

Implemented in this commit; Apple/device verification pending.

Explicit player seeks now immediately rebase the shared lyric clock, including small or paused seeks before periodic position delivery. Confirmed lyric offset changes invalidate the retained follow state and restore the current lyric position after manual browsing. Existing native lyric arithmetic, shared UI and normal playback follow remain in use. No Swift or ABI change.

Host validation on Windows with Flutter 3.50.1 / Dart 3.14.0: 138 focused lyric/player tests pass; scoped Dart analysis has no errors/warnings and two Material import deprecation infos. iOS/Android platform overrides and iOS portrait animation-enabled widget tests are host evidence, not Apple/device proof.

Next: build for Apple and verify forward/backward/paused seeks, manual-browse recovery, offset advance/delay/reset and hidden-page resumption on an affected iPhone. Existing parity and free-account signing/renewal limitations remain open.
