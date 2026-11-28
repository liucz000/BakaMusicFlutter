# HCPP adoption research for BakaMusic

Date: 2026-11-29. Research and patch applicability verification only; no engine patched or built, no release policy changed.

## Main result

HCPP remains a viable investigation path. The strongest next candidate is upstream Flutter PR [#194591](https://github.com/flutter/flutter/pull/194591), merged as `6597889f57b4922b95b3917967f8530fcbdd9515`. The exact pinned Flutter 3.50.1 SDK lacks its implementation. The complete merged patch passes `git apply --check` against the local SDK. This demonstrates source applicability, not compilation or a device fix. The missing-buffer error on the affected Xiaomi is not yet causally attributed to this defect.

Keep the production manifest policy from 247d600 until a patched-engine experiment passes on the previously affected Vulkan device. The currently connected OpenGLES device cannot validate the HCPP path.

## What changes when HCPP is enabled

HCPP is a native-view composition architecture: Flutter and embedded Android views submit native surfaces, and Android coordinates their composition. It aims to reduce synchronization costs of older hybrid composition. It is still described as experimental/opt-in in the [official platform-view guide](https://docs.flutter.dev/platform-integration/android/platform-views). It is not a blanket guarantee of higher performance for Flutter-only pages.

There are three separate controls:

| Control | Meaning |
| --- | --- |
| Main FlutterView SurfaceView / TextureView | Android host for the main Flutter surface |
| Impeller Vulkan / OpenGLES | GPU rendering backend |
| HCPP / traditional platform-view strategy | How native views and Flutter surfaces synchronize and compose |

In the pinned engine, `SwapchainVK::Create` also selects the AHardwareBuffer (AHB) swapchain for the main Flutter surface when SurfaceControl is enabled. Thus even a page with no AndroidView can exercise different buffer lifecycle code. Turning HCPP off does not require switching the main host to TextureView or abandoning Vulkan.

Conceptual flow (a release fence remains a synchronization condition, not permission to reuse a buffer before it signals):

```mermaid
flowchart LR
    A[Impeller Vulkan draws AHardwareBuffer] --> B[Acquire fence guards GPU completion]
    B --> C[SurfaceControl transaction]
    C --> D[SurfaceFlinger composition]
    D --> E[Release fence guards safe buffer reuse]
    E --> A
```

## Activation: verify the running engine, not the toggle

Required documented conditions: Android API 34+, Impeller Vulkan. Source adds the external-fence/semaphore capability check and successful creation of a usable AHB swapchain. If those fail, a manifest opt-in alone proves nothing about actual presentation.

For experiments, configure EnableHcpp before engine creation, inside application metadata. Baka's audio service can instantiate/cache an engine before MainActivity, so an Activity-only change is too late. All Flutter engines must be inventoried separately; desktop lyrics uses its own engine and FlutterTextureView. A runtime settings toggle does not reconfigure an already-created engine safely.

Check these independently:

1. Unpack APK metadata and verify the intended flag; verify installed APK hash.
2. Capture startup log for `Using the Impeller rendering backend (Vulkan)`.
3. Call the public [HybridAndroidViewController.checkIfSupported](https://api.flutter.dev/flutter/services/HybridAndroidViewController/checkIfSupported.html) per engine after initialization. The pinned method calls the native `isSurfaceControlEnabled` query. Record the result in developer diagnostics rather than ordinary UI.
4. Correlate SurfaceFlinger layer ownership and `ImpellerSurface` with the app/engine. A similarly named unrelated layer is insufficient.
5. When an actual platform view mounts, debug output can confirm the HCPP view strategy. Absence of that line on a Flutter-only page is inconclusive.

The official guide says build commands do not accept --enable-hcpp, but our pinned 3.50.1 CLI accepted it and baked true into the APK during the prior controlled test. Treat this as a documentation/version mismatch: prefer explicit manifest configuration for reproducible releases and inspect final APK metadata. Tool feature defaults must not determine release policy accidentally.

## What the device observations establish

| Device | Observed backend | HCPP flag | Result |
| --- | --- | --- | --- |
| 2512BPNDAC / SM8850 | Vulkan | true | Same local executable payloads: 20 release-callback errors in initial 8 seconds |
| Same device | Vulkan | false | Cold start and five Home/return cycles: zero callbacks |
| 22041216C / MT6895Z | OpenGLES | true | No callbacks observed; HCPP/SurfaceControl not actually active |

These do not establish an SoC/manufacturer denylist, a memory leak, or a performance advantage. They identify a reproducible activation trigger on one configuration and a fallback case on another.

## Source investigation: callback registration versus buffer lifetime

[AOSP SurfaceComposerClient](https://android.googlesource.com/platform/frameworks/native/+/refs/heads/main/libs/gui/SurfaceComposerClient.cpp) emits the exact error when `onReleaseBuffer` cannot obtain a registered callback for its callback ID. Callback entries are removed when consumed. The message alone cannot distinguish absent registration, an already-consumed callback, or divergent transaction bookkeeping. AOSP main is a reference, not the exact HyperOS binary.

The pinned Flutter AHB path submits via ASurfaceTransaction_setBuffer, registers transaction completion, obtains the previous-release fence, then returns the previously displayed texture to its pool. A later draw imports the fence into Vulkan before writing the texture again. Do not replace this with unconditional buffer reuse, ignore fences, add arbitrary sleeps, or cap allocations by reusing still-owned buffers.

[Android NDK documentation](https://developer.android.com/ndk/reference/group/native-activity#asurfacetransaction_setbufferwithrelease) now recommends the API 36+ setBufferWithRelease interface for per-buffer reuse notification. This is a possible second-stage engine investigation, not a proved fix. It requires dynamic API availability checks, a legacy path for API 34-35, exact-once texture ownership, correct release-fence FD handling, dropped-transaction handling and teardown safety. Do not simply add the release callback while retaining the old recycling path: that can return the same texture twice.

## Missing upstream fix: a concrete candidate

The pinned SDK is framework `ae9b586f34a8443573f82ef57c3bf914a908cbf7`, engine.version `4d35714800b9266b6693a58e1225ecd7e9e45ed7`.

Local source and Git ancestry confirm:

- [#192969](https://github.com/flutter/flutter/pull/192969), transaction lifetime/publication protection, is present. Reapplying that older fix is not the next step.
- [#194591](https://github.com/flutter/flutter/pull/194591), frame batching/traversal staging and callback ordering protection, is absent. Local files have no present_id, sealFrameTransactions or QueuedFrame implementation.

The latter separates raster transactions by frame, prevents a later frame from overwriting a frame awaiting Android traversal, and guards AHB completion handling with monotonically increasing present IDs. The old code assumes completion order when replacing currently_displayed_texture_; merged transactions can violate that assumption. The upstream implementation explicitly handles the superseded callback without displacing the newer displayed texture.

The merged patch covers 12 files (664 insertions / 16 deletions), including AHB C++, JNI, FlutterJNI, PlatformViewsController2 and regression tests. It applies cleanly to the local SDK in a read-only `git apply --check`. Do not copy only the present-ID lines and declare the complete frame synchronization issue solved. Native libflutter.so and Java embedding must be built and distributed together because the patch adds a JNI method.

## Other known evidence and limitations

[Issue #197221](https://github.com/flutter/flutter/issues/197221) remains open and reports Samsung proximity-screen-off DMA-BUF growth with Vulkan/HCPP; its author did not test Vulkan with HCPP=false. It is a relevant stress-test lead, not proof that Baka leaks or that the root cause is identical.

[Issue #197277](https://github.com/flutter/flutter/issues/197277) reports an alternate KHR swapchain latency problem relieved by HCPP. This is an issue-author measurement, not Baka performance evidence. Both presentation paths need comparison on the actual device.

Official limitations include complex transparent overlay intersections. The upstream [design document](https://github.com/flutter/flutter/blob/master/docs/platforms/android/Android-Platform-Views.md) also explains that filtering native surfaces through Flutter BackdropFilter/ImageFilter is not generally available. Baka's glass UI and any future native-view integration need visual verification. Existing VideoPlayerController use is texture-based by default; do not rewrite it as a platform view merely to claim HCPP adoption.

## Execution plan for an actual fix/adoption experiment

1. Obtain the previously affected Vulkan device again, or another device with confirmed active HCPP and the same callback reproduction. Current OpenGLES fallback is not an acceptance device.
2. Make an isolated engine checkout at the pinned source and build a same-pipeline control engine first. Apply the full merged #194591 patch to the candidate. Keep the shared D:\flutter SDK and project default SDK selection intact. Building an Android engine needs Flutter's engine build toolchain; a normal app Gradle rebuild cannot compile C++ engine changes.
3. Run upstream PlatformViewsController2Test, external_view_embedder tests and relevant AHB/SurfaceTransaction tests. Include out-of-order/merged completions and dispose/resize coverage; compilation and unit tests are not device evidence.
4. Build arm64 APKs with identical app/Rust/dependencies: control HCPP off, control HCPP on, patched HCPP on. Match Dart defines, obfuscation, refresh-rate conditions, state, Java embedding and libflutter.so.
5. Instrument per surface/generation: allocated textures, pending presents, transaction completions, pool entries, dropped buffers and imported/closed fence FDs. Correlate release callback IDs with framework evidence where available. Pair per-process memory/FD observations with global DMA-BUF; global totals alone cannot identify ownership.
6. Exercise cold launch, repeated Home/return, screen off/on, lock/unlock, orientation/resize/multiwindow, service-first startup and engine reattachment, rapid navigation, sustained lyric animation and MV texture playback. Run hidden/display-off rendering scenarios separately.
7. Accept only with confirmed active HCPP, no callback failures, no monotonic resource growth after repeated settle periods, no visual/input regressions, and comparable frame timings from Perfetto. Missing callbacks disappearing is necessary for this report, but is not sufficient proof of safe buffer reuse.
8. If the complete patch fails to fix the same reproduction, keep it as a separate control result and investigate the API 36+ release interface and actual HyperOS libgui behavior. Do not label it an application-level Dart fix or hide errors.

No engine build, patched-device test or HCPP performance claim was completed in this research task. The deliverable is a source-supported candidate and a reproducible validation plan.
