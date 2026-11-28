# Local review and device verification

## Finding

The downloaded GitHub 0.5.6 package has application metadata `io.flutter.embedding.android.EnableHcpp=true`; the previous local package has no such metadata. The Flutter engine library hashes match. Build-host Flutter feature configuration can inject this metadata, independently of project source. The exact GitHub host setting that enabled it was not recovered.

## Controlled experiment (2026-11-29)

Built with D:\flutter (Flutter 3.50.1). Same local source and packaged classes.dex, libapp.so, libflutter.so and libbaka_ffi.so, byte-for-byte. HCPP enabled via --enable-hcpp: 20 missing release-buffer callbacks during the initial 8-second cold-start observation. HCPP disabled through explicit project manifest metadata: zero callbacks during cold start plus five Home/return cycles. Both runs used Impeller Vulkan and the existing main SurfaceView. Device: Xiaomi 2512BPNDAC, Android 17 / API 37. No Dart exception, Rust panic or Java fatal exception in either captured process log.

The final build ran with FLUTTER_ENABLE_HCPP=true to verify that manifest policy overrides an injected tool default. Packaged metadata was verified false. This does not override an explicitly passed --enable-hcpp CLI flag; that flag remains available for intentional diagnostics.

## Fix and limits

Pin application metadata false so service-created and activity-created engines use the same policy. Preserve SurfaceView, Vulkan, audio engine ownership and user data. This prevents the reproduced HCPP/SurfaceControl path from activating; it does not repair the upstream Flutter/HyperOS callback bookkeeping implementation. Which side violates the callback contract is still unknown. No measured FPS, power, memory-leak or performance improvement claim is made. Long playback, all platform views and other devices were not validated by this test.

The continuously repeating gralloc metadata warnings observed in global logcat came from system surfaceflinger, not the Baka process. Do not hide these through app logging filters or infer an application leak from them.

## Validation

- arm64-only release build passed; ZIP native ABI inventory contains only arm64-v8a.
- On-device installed APK SHA-256 matches build: 4fd7b4a58cecf4b7c8fb4346ab9b2952d53abcbbb260c909b513aa46b5b04f30.
- Cold start plus five Home/return cycles: zero callback errors and no fatal application exceptions in captured process log.
- python -m unittest discover -s scripts -p test_mobile_ci.py: 31 tests passed.
- git diff --check passed; local code review found no critical issues. External review was not run.
- Raw diagnostics and screenshots remain outside version control in the temporary diagnostic directory. Foreground screenshot inspected separately.
