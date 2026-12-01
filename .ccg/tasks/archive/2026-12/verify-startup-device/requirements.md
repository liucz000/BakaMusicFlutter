# Requirements and measurement plan

Follow up 2480ad8 on the restored adb device. Compare exact parent 0815022 and
optimized 2480ad8 using the shared D:/flutter SDK, identical arm64 release flags,
identical native runtime and existing app data. Use a detached parent worktree;
never revert the primary working tree. Preserve installed user data and signing.
Keep raw logs, APKs, screenshots and device diagnostics ignored under artifacts.
Do not record device identifiers or credentials in tracked evidence.

Build both with BAKA_STARTUP_TRACE and BAKA_FRAME_TRACE. Verify only arm64 native
libraries and native runtime/engine parity. Exclude install-first warmups; collect
multiple force-stop process launches in alternating build blocks. Record Dart-main
to appFrameBuilt separately from am start -W activity display and raster metrics.
Capture service-first bootstrap checks and inspect actual final UI. Do not infer
cold-boot, erased-page-cache, power or all-app FPS improvement from these samples.
No clear-data, uninstall, queue autoplay selection or external Claude calls.
Record local review and findings; archive and commit evidence without APK/logs.
