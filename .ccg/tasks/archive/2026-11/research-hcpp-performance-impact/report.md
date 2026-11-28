# HCPP activation and buffer-release research

## Evidence and limits (2026-11-29)

On the original Xiaomi SM8850 / Android 17 API37 device, the stable engine's
HCPP Vulkan path produces SurfaceComposerClient `buffer not found` release
callback errors. The second MT6895 device selected Impeller OpenGLES, so its
lack of these errors is not evidence that HCPP Vulkan succeeds there.

A matched stable HCPP-on/off pair had byte-identical classes.dex, libapp.so,
libflutter.so and libbaka_ffi.so. Exploratory foreground samples observed
0/10/0 callback errors for off/on/off and ~8.34ms median presentation intervals
on both paths. Routes, live log rendering, idle periods and thermals were not
controlled; desired-present timestamps differ between presentation APIs.
These observations do not demonstrate an overall speed, input-latency or power
advantage for BakaMusic.

A separate native SurfaceView/SurfaceControl app (no Flutter or Baka code)
allocated two valid distinct AHardwareBuffers and overwrote the first in one
transaction. Repeated legacy/new/legacy/new calls produced respectively
1/0/1/0 missing-callback errors, with transaction completion in all four runs.
The new API delivered the overwritten buffer's release callback with fence -1.
This demonstrates a legacy/per-buffer callback compatibility mechanism in
Android client libgui; it does not establish that every Baka error shares that
cause or that full Flutter ownership can be migrated without further tests.

Confirmed HCPP-on playback observation: 20 release callback errors while
MediaSession position advanced from ~9s to ~42s; no matching AudioTrack,
ExoPlayer, MediaCodec, AudioSink or Flutter fatal/error candidate was captured.
This was the live logs page, not a verified lyrics benchmark. Audible continuity
was not evaluated. Graphics memory grew ~1.9MiB over a short window; this cannot
prove or exclude a leak. No claim of harmlessness or permanent repair follows.

The SDK and installed app were restored to Flutter stable3.50.1 and the
previous HCPP-off arm64 control before implementation began. A separate
fix-hcpp-buffer-release task now owns engine migration and device validation.

## Mechanism and implementation implications

The error is emitted by Android client libgui's release callback registry.
Device disassembly shows legacy NDK setBuffer supplies an empty callback,
while overwrite/merge can dispatch a release and find no registration. The
API36+ setBufferWithRelease symbol is present on the affected device. This
supports fixing the NDK/engine compatibility path; the message alone cannot
assign exclusive fault to Flutter, HyperOS or a GPU driver.

Use per-buffer release as the sole recycling owner on the new branch. Preserve
release-fence ownership and wait/import before rendering, weakly reference
retired pools, and keep legacy fallback separate. Do not also recycle from
transaction completion. Full cold-start, merged-frame, teardown, resize,
playback and resource-growth tests remain implementation acceptance work.

References:
- https://developer.android.com/ndk/reference/group/native-activity#asurfacetransaction_setbufferwithrelease
- https://android.googlesource.com/platform/frameworks/native/+/refs/heads/main/libs/gui/SurfaceComposerClient.cpp
- https://docs.flutter.dev/platform-integration/android/platform-views
- https://github.com/flutter/flutter/pull/194591
