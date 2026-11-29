### Use case

Could the HCPP Vulkan swapchain use `ASurfaceTransaction_setBufferWithRelease` on Android API 36 and later?

I looked into this after getting repeated `SurfaceComposerClient` messages with HCPP enabled in my Flutter app:

```text
Could not call release buffer callback, buffer not found
```

Disabling HCPP avoids the messages on my device while keeping Impeller Vulkan and the main SurfaceView. That is a workable fallback, but I'd like to use the upstream HCPP path without maintaining a custom engine.

The [NDK documentation](https://developer.android.com/ndk/reference/group/native-activity#asurfacetransaction_setbuffer) recommends the per-buffer release API starting at API 36. The old API remains available.

#### Environment

| Component | Version |
| --- | --- |
| Device | Xiaomi 2512BPNDAC (`nezha`), SM8850, arm64-v8a |
| System | HyperOS `OS4.0.7.0.XPACNXM` |
| Android | 17, API 37 |
| Android build ID | `CP2A.260605.016` |
| Security patch | 2026-10-01 |
| Flutter used for device tests | 3.50.1 stable |
| Framework revision | `ae9b586f34a8443573f82ef57c3bf914a908cbf7` |
| Engine revision | `4d35714800b9266b6693a58e1225ecd7e9e45ed7` |
| Dart | 3.14.0 |
| Renderer / build | Impeller Vulkan, arm64 release APK |
| Build host | Windows 11, build 26300 |

#### What I tested

With the stock stable engine, two builds had byte-identical `classes.dex`, `libapp.so`, `libflutter.so` and the app's Rust library. Their HCPP metadata differed:

- HCPP enabled: 20 matching callback errors in an eight-second cold-start capture.
- HCPP disabled: none during cold start and five Home/return cycles.

A local engine branch using the per-buffer release API also logged none across three cold starts and five Home/return cycles, with HCPP/Vulkan confirmed active. That branch includes additional ordering changes, so this comparison does not isolate the API change by itself.

I also tested the API difference in a separate native SurfaceView/SurfaceControl app, without Flutter. It allocates two distinct AHardwareBuffers, sets A and then B on the same SurfaceControl in one transaction, and applies it. Repeating the test with the old/new/old/new API produced **1/0/1/0** matching errors. All four transactions delivered their completion callback. With the new API, the overwritten buffer A delivered a release callback with fence `-1`.

<details>
<summary>Native probe: submission sequence and log excerpts</summary>

The relevant submission code is below. This is an excerpt from the native probe, not a standalone Flutter reproducer. Both 64x64 RGBA AHardwareBuffer allocations succeeded; their usage includes `GPU_SAMPLED_IMAGE`, `GPU_COLOR_OUTPUT` and `COMPOSER_OVERLAY`. `control` comes from the SurfaceView's window. The completion callback only logs, and the release callback logs and closes any nonnegative fence FD.

```cpp
using WithRelease = void (*)(ASurfaceTransaction*, ASurfaceControl*,
                            AHardwareBuffer*, int, void*, void (*)(void*, int));
auto with_release = reinterpret_cast<WithRelease>(
    dlsym(RTLD_DEFAULT, "ASurfaceTransaction_setBufferWithRelease"));

auto tx = ASurfaceTransaction_create();
ASurfaceTransaction_setOnComplete(tx, nullptr, done);
if (explicit_release && with_release) {
  with_release(tx, control, a, -1, (void*)1, release);
  with_release(tx, control, b, -1, (void*)2, release);
} else {
  ASurfaceTransaction_setBuffer(tx, control, a, -1);
  ASurfaceTransaction_setBuffer(tx, control, b, -1);
}
ASurfaceTransaction_apply(tx);
ASurfaceTransaction_delete(tx);
```

Selected log messages, with timestamps/PIDs omitted:

```text
# Legacy API
I HcppCallbackProbe: ALLOC a=0 b=0
E SurfaceComposerClient: Could not call release buffer callback, buffer not found bufferId:23815593656320 framenumber:100
I HcppCallbackProbe: APPLIED explicit=0 available=1
I HcppCallbackProbe: COMPLETE n=1

# Per-buffer release API
I HcppCallbackProbe: ALLOC a=0 b=0
I HcppCallbackProbe: APPLIED explicit=1 available=1
I HcppCallbackProbe: RELEASE buffer=1 n=1 fence=-1
I HcppCallbackProbe: COMPLETE n=1
```

</details>

These are short callback/log observations. I haven't established a crash, leak or performance regression, or that every Flutter occurrence has the same cause as the native probe. Device tests were on API 37; I haven't tested an API 36 device.

### Proposal

Use `ASurfaceTransaction_setBufferWithRelease` when available on API 36+, and connect its callback and release fence to the AHardwareBuffer recycling path. Keep the existing path for older supported Android versions. This belongs in the engine because it owns the swapchain buffers and their fences.

The [callback contract](https://developer.android.com/ndk/reference/group/native-activity#asurfacetransaction_onbufferrelease) allows callbacks on any thread and transfers ownership of the release-fence FD. The same buffer should not also be recycled through transaction completion on this path.

I checked master at `c02bb08098caf0a4c6092bf4fcb283e68d9ba509` (source inspection only, not a master device test):

- [SurfaceTransaction::SetContents](https://github.com/flutter/flutter/blob/c02bb08098caf0a4c6092bf4fcb283e68d9ba509/engine/src/flutter/impeller/toolkit/android/surface_transaction.cc#L82) still calls `ASurfaceTransaction_setBuffer`.
- [ProcTable](https://github.com/flutter/flutter/blob/c02bb08098caf0a4c6092bf4fcb283e68d9ba509/engine/src/flutter/impeller/toolkit/android/proc_table.h#L68) has the old entry, with no `setBufferWithRelease` entry.
- [The AHB swapchain](https://github.com/flutter/flutter/blob/c02bb08098caf0a4c6092bf4fcb283e68d9ba509/engine/src/flutter/impeller/renderer/backend/vulkan/swapchain/ahb/ahb_swapchain_impl_vk.cc#L233) uses transaction completion for the existing release path.

Related: #194852 reports the same message on a Pixel. #194591 addresses HCPP frame synchronization and is already merged; this request is specifically about adopting the API 36 per-buffer release interface. I searched for `setBufferWithRelease` in existing Flutter issues/PRs and didn't find a migration request.
