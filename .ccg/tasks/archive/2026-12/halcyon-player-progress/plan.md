# Implementation plan

1. Lead: replace PlayerSeekSlider internals with custom pointer/gesture/keyboard/semantics control; spring pressed track; adapt PlayerProgress cancel/preview and foreground tint; update time labels. Keep existing API callbacks.
2. Rendering worker ownership: shaders/player_seek_glow.frag, assets/player/seek_glow_head.png, lib/player/player_seek_glow.dart, third_party/licenses/Player-seek-Apache-2.0.txt. Port original shader and border-cleaned texture; cache program/image once; static painter, no background ticker.
3. Test worker ownership: test/player_progress_test.dart, test/player_time_labels_test.dart, test/baka_menu_test.dart; new test/player_seek_slider_test.dart. Verify real gestures, cancellations, semantics/keyboard, bounds, spring/reduced motion and paint. Coordinate public keys/API with lead.
4. Lead: pubspec shader/asset/license registration. Run targeted tests, real player portrait/landscape/PV/lyric-sync regressions; scoped analyze and diff review. Native read-only reviewer after implementation, fix blockers then recheck.
5. Merge only owned paths back into main, applying only pubspec task hunks to preserve concurrent edits. Commit coherent feature; archive task in separate commit. No push. Device parity remains separately reported.
