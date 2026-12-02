# Local review

Critical: none.
Warning: system AudioOutput playback speeds are device-dependent; device listening was not performed.
Info: external Claude calls skipped under explicit machine-wide user override. No external review is claimed.

Confirmed the three production sink creation sites share float output plus system playback parameters. The platform factory previously used exactly the same default sink builder apart from these flags; wrappers and renderer selection are preserved. No DSP/decoder/sample conversion was added.

Validation:
- android/gradlew.bat :just_audio:testDebugUnitTest --console=plain: PASS, 22 tests, zero failures/errors/skips.
- Three new Robolectric regressions inspect the underlying AudioTrack's actual PlaybackParams, covering float, 24-bit input remaining float output, PCM16, preselected speed, live .5/.75/1.25/1.5/2/3/1 speed changes and unchanged pitch.
- Negative control with system playback parameters disabled: all three regressions fail because AudioTrack never receives playback parameters (shadow returns null). Restoring the fix passes.
- git diff --check for changed playback source/tests: PASS.
- No APK build/install or device listening performed.

Upstream reference: https://github.com/androidx/media/blob/1.11.1/libraries/exoplayer/src/main/java/androidx/media3/exoplayer/audio/DefaultAudioSink.java (float output bypasses software speed; AudioOutput parameters select platform speed adjustment).

Local diagnostic captures: artifacts/logs/fix-audio-playback-speed/ (ignored).
