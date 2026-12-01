# Android startup device evidence

Compared baseline `0815022` with optimized `2480ad8` on model 22041216C,
Android 17 / API 37, arm64, reported display refresh approximately 144Hz.
Flutter 3.50.1 / Dart 3.14.0 from the shared SDK. Existing online workspace,
paused saved track, wallpaper and enabled desktop lyrics were retained.

Both builds used release mode, android-arm64, split-per-abi, the same SDK,
Rust binary and Flutter engine, and both BAKA_STARTUP_TRACE / BAKA_FRAME_TRACE.
Java bytecode is identical. JNI support differs only in the 20-byte GNU build-ID
note; its remaining bytes are identical. APKs contain only arm64 native libraries.

Each build has 10 measured process cold starts, split into two alternating
five-sample blocks (optimized / baseline / optimized / baseline). Installation
warmups and calibration samples are excluded. Every measured launch reports
Android LaunchState COLD and includes complete begin/bootstrap/app-frame events.
One install warmup delivered to an already-running Activity was discarded.
No data clearing, uninstall, queue selection or playback action was performed.

| Metric (ms) | Baseline median [min, max] | Optimized median [min, max] | Median reduction |
| --- | --- | --- | --- |
| Dart main to bootstrap runApp | 205.9 [174.8, 243.2] | 151.8 [131.1, 165.9] | 54.2ms (26.3%) |
| Dart main to app-frame build callback | 938.0 [834.7, 1053.4] | 893.8 [798.1, 1072.8] | 44.3ms (4.7%) |
| Android am start -W TotalTime | 694.0 [613.0, 768.0] | 670.0 [612.0, 811.0] | 24.0ms (3.5%) |

All 20 measured launches completed without bootstrap failure, missing-plugin or
uncaught/fatal exception signatures. Two additional optimized service-first
launches also completed (appFrameBuilt 923.0ms and 980.6ms from Dart main).

Observed battery temperatures were 34.4-36.0C while charging. Force-stop launches
preserve filesystem caches, compiled artifacts and application data; these are
not device reboots or measurements with cold storage caches. Online data arrival
and plugin/cache readiness vary. The app-frame marker is a build callback, not
a raster/presentation measurement or proof that online discovery has loaded.
This is a small, single-device sample; no statistical-significance claim is made.

First two-second frame batches contain different mixes of startup, loading
animations and data arrival (sample frame counts differ substantially). Their
P95 distributions are not a controlled steady-state rendering comparison.
Raster times can exceed the nominal 6.94ms budget at 144Hz. No steady-state FPS,
scrolling, CPU, energy, resident-memory or all-device improvement is established.

After measurement, the ordinary optimized release was rebuilt without trace
defines and installed with adb install -r. Both trace markers are absent from
Dart AOT. The installed APK SHA-256 matches the local build. Its process remained
alive during the smoke check and the actual home route/paused track/overlay were
visually inspected; online content may still load independently of bootstrap.

Local reproducibility: build each revision with the identical release/arm64/
split/trace flags above, discard install warmups, then capture startup phases
using adb before am start -S -W. The existing scripts/test-android-startup.ps1
provides bootstrap checks, including its ServiceFirst option. Local measurement
helpers, per-trial logs/JSON/screenshots, APKs and summary.json remain ignored
under artifacts/logs/verify-startup-device/. They contain no tracked device IDs.

This commit records device evidence only; the application optimization remains
in 2480ad8. No additional performance code change was justified by these samples.
