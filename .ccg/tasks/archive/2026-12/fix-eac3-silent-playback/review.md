# Review and validation

Local review completed; external Claude analysis/review is disabled by the user's machine-wide override.

The Android player can reach READY with its no-sample observer while every E-AC-3 track is unsupported. The observer advances the clock without initializing an audio decoder or AudioTrack. The track-change callback now stops that source and reports Media3 decoding-format-unsupported (4005), activating the existing one-shot Rust PCM compatibility source.

The guard requires an unsupported E-AC-3/E-AC-3 JOC track and no selected audio group. Empty discovery, supported tracks, capability-exceeding selected tracks, selected alternative audio (in either group order), unrelated codecs and DRM-only failures retain their current behavior. Source ownership, native decoding, cancellation and network policy remain unchanged. No blocking local review findings.

Validation:
- Added tests exercise the real AudioPlayer.onTracksChanged callback and pending preparation result. Against the original implementation, 1 of 3 regression tests fails as expected. With the fix, all pass.
- Entire just_audio Android unit suite: 29 passed, no failures.
- Flutter audio_compatibility_test.dart and audio_playback_details_test.dart: 33 passed.
- cargo test -p baka-proxy eac3 --lib: 22 passed; 1 intentionally ignored optional external-media test.
- Flutter release build with D:\flutter, --target-platform android-arm64 --split-per-abi passed. APK ZIP inventory contains only arm64-v8a native libraries.
- Installed the release APK without clearing app data. Android device observations show PLAYING with advancing position and an active 48000 Hz float PCM AudioTrack with channel mask 0x2D63F (12 channels). The user independently confirmed playback works. These observations do not establish physical multichannel reproduction or device seek validation.
- Stopped device interaction immediately when requested; subsequent work is confined to host review, task archival and Git delivery.
- git diff --check passed. Build outputs, diagnostic dumps and local device identifiers are excluded from the commit.

Spec evolution: no new library/API contract or general project convention was introduced; regression coverage documents the specific player failure mode.
