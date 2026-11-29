# Device smoke verification

## Result

Completed the requested short device verification on Xiaomi 2512BPNDAC, Android 17 / SDK 37, arm64-v8a. Installed the existing patched release APK with `adb install -r`, preserving application data.

- Three cold starts: each reported `BAKA_HCPP_PER_BUFFER_RELEASE_V1 sdk=37 buffer_api=2`, Impeller Vulkan and an ImpellerSurface layer.
- Five Home / foreground restoration cycles: no app-scoped release-buffer callback failures or crash candidates.
- Playback observation: both automated samples remained BUFFERING at 188389 ms; the automated playback assertion correctly failed. Media3 repeatedly reported its target buffer size with less than 500 ms buffered. The user then changed tracks and explicitly confirmed that playback and the app were normal. Record this as user device confirmation, separately from the unsuccessful automated playback assertion.
- All five captured phases contained zero `Could not call release buffer callback` messages and no matched FATAL EXCEPTION, Fatal signal, Rust panic or Unhandled Exception in app-scoped logs.
- Inspected the restored foreground screenshot: the home page painted normally.
- Ran three `ToolkitAndroidTest.*BufferRelease*` tests directly on the device: all passed, none skipped. These cover unavailable runtime symbols, submission/fence ownership and rejected acquire-fence closure.

## Tested artifact and packaging limitation

Tested APK: `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`, 63,497,053 bytes (60.56 MiB), version 0.5.6 / 5006.

- APK SHA-256: `b05936076e23879dcc4748a5cfc6f91b39180954beb8162608c1bf3625c18854`.
- Packaged engine SHA-256: `f537de3ad2bf447c7d02adfe0fa861c1d446f01a81de3cd0ae61d10a34576df2`.
- Verified only arm64 native libraries, the actual AArch64 JNI export and capability marker. Packaged engine bytes exactly matched the unstripped engine in the pinned source build's symbol archive.
- This is the existing unstripped APK, not a verified final stripped APK. The resume build produced the stripped Maven artifact but its bundle verifier rejected the real symbol archive layout: upstream supplies `LICENSE.android_symbols.md` alongside `libflutter.so`, while the current verifier accepts only the latter. The final stripped bundle/APK remains unfinished under the pre-existing `fix-hcpp-buffer-release` task. No source edits or verifier bypass were made for this smoke task.

## Host checks and review

- `python -X utf8 -m unittest discover -s scripts/engine -p 'test_*.py' -q`: 17 passed.
- `python -X utf8 -m unittest discover -s scripts -p test_mobile_ci.py -q`: 31 passed.
- Reviewed device-script phase filtering and activation assertions. Background/foreground and playback phases do not log a fresh capability probe, so their false capability fields do not mean HCPP was disabled; cold starts provide activation proof.
- Local review only. External Claude analysis/review is disabled by the user's machine-wide instruction and was not invoked.
- Raw device logs, screenshots, device identifiers and local tooling remain outside the commit. No app implementation changes are included.

This short run establishes no recurrence in the exercised phases. It does not establish prolonged leak freedom, audible continuity from automated evidence, API 34/35 device behavior or final stripped-package readiness.
