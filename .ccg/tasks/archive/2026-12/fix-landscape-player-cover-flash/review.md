Local review: no Critical or Warning findings.

Device recording reproduced the landscape entry artifact: artwork starts without a lyric preview, then abruptly shrinks and moves when asynchronous lyrics add the preview below it. Existing settled-only checks missed the entry geometry change.

Implementation: opt-in stable MiniLyricPreview geometry reserves enabled secondary-track and ruby font metrics. Empty lyrics reserve the identical noninteractive reading window. PlayerPage opts into this only for its landscape preview. Portrait previews keep document-based sizing. No changes to route gestures, image decoding, native lyric parsing or playback transport.

Regression: real PlayerPage route entry failed before the fix in both workspace modes (cover pane-relative top changed from 35.1 to 9.1 on the first advancing frame). After the fix the first 40 frames retain identical artwork size/position while native lyrics finish. Preview tests cover empty/plain/ruby/translated/romanized/empty documents at 1.0, 1.6 and 2.0 text scales with optional tracks on/off, including noninteractive empty state.

Validation: all 159 tests passed across mini_lyric_preview_test, player_landscape_test, player_page_route_test, app_page_transitions_test, secondary_navigation_test and adaptive_detail_workspace_transition_test. Both entry tests also passed using Microsoft YaHei font metrics. Dart analysis: no errors/warnings; four existing Material import deprecation infos.

Isolated release build succeeded using D:\flutter and --release --target-platform android-arm64 --split-per-abi. ZIP inspection confirmed only arm64-v8a native libraries. Covered install succeeded on the connected Android 17 phone without clearing data. Before/after entry recordings confirm that cover geometry no longer snaps when the Japanese lyric preview, translation and romanization arrive. Diagnostic recordings/contact sheets are in artifacts/qa/landscape-cover-flash; the deliverable is artifacts/releases/landscape-cover-flash/app-arm64-v8a-release.apk. Existing concurrent audio-service edits were excluded from the isolated build and this commit. Fix commit: ce7f41d.

External Claude analysis/review was not run per explicit user override.
