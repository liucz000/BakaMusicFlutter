# Main SDK HCPP verification on the original device

The user switched the attached device back to model 2512BPNDAC / SM8850, Android 17 API 37. Installed the exact previously built Flutter main c02bb08098 APK, SHA-256 419eae12b8b981188144e38b017ef79590813c394141d84cf273b3d81118b1b0, using adb install -r without clearing user data. On-device hash matched.

## Actual HCPP activation

Both Flutter engines logged Impeller Vulkan. SurfaceFlinger layer listing showed ImpellerSurface as a child of the BLAST layer under cc.baka.music MainActivity SurfaceView. The packaged EnableHcpp=true was verified in the preceding build task. This supplies active-path evidence missing from the earlier OpenGLES device test.

## Result: residual error reproduced

Three independent cold starts each showed exactly 3 SurfaceComposerClient missing release-buffer callback errors during the initial 8-second observation. The first run also exercised five Home/return cycles: no additional callback errors, no fatal application exception and unchanged process identity. No force replacement of the running activity was used during the captures. Thus latest main does NOT fully resolve the reported callback defect, despite including #194591. The stable build previously showed 20 errors during its initial 8 seconds; these observations do not isolate an individual upstream change or establish a performance improvement.

First-run meminfo snapshots showed Graphics 76,340 KiB after cold start and 61,688 KiB after cycles; PSS 308,646 -> 251,245 KiB. These two samples do not demonstrate a memory leak, nor prove long-run absence of one. No monotonic buffer/FD/DMA-BUF instrumentation was implemented. Foreground screenshot inspected separately; short startup/lifecycle verification is not full playback regression evidence.

## State left for user

The HCPP-enabled main-development APK remains installed on this Vulkan device. Shared SDK remains on main. Production manifest policy and stable CI pins remain unchanged; all source changes in this task are evidence records only. Existing build task records 38 passed host regressions, arm64 inventory and signature verification. Raw logs and screenshots remain in temporary host diagnostics, outside Git.

Next technical investigation should retain this residual 3-per-cold-start reproduction, examine actual release callback registration/consumption in the device framework and evaluate per-buffer release ownership (API 36+) only with matching engine tests. Do not declare an upstream/HyperOS root cause solely from the common log message. External Claude calls were not run.
