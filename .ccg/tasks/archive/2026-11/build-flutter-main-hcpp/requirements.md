# Latest Flutter development SDK HCPP experiment

- Switch the shared D:\flutter SDK to latest main, preserving pre-existing SDK edits.
- Build a release APK for android-arm64 only with HCPP explicitly enabled and the main SurfaceView retained.
- Record framework/engine versions and packaged flag/ABI/hash. Do not change CI stable pins as part of this manual experiment.
- Run relevant application regression tests. Keep experimental dependency resolution separate from the tracked stable lockfile when possible.
- The attached OpenGLES device can provide launch evidence but cannot establish that the HCPP fix works on the prior affected Vulkan device.
