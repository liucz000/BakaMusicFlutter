# Requirements and acceptance

Historical experiment requirements. Superseded on 2026-11-29 by the user's
decision to retain the official engine with HCPP disabled; see review.md.

- Keep the app on Flutter stable3.50.1 and SurfaceView; never require TextureView.
- SDK <34: HCPP off; SDK34/35: patched legacy SurfaceControl release path;
  SDK>=36: patched per-buffer release API required. Missing/mismatched native
  capability fails closed. Vulkan eligibility remains the engine's decision.
- Explicit Texture compatibility artifacts retain HCPP off.
- Probe before any audio_service/main/overlay engine can initialize the VM.
- Per-buffer releases alone recycle API36+ textures. Forward unsignaled fences
  to existing Vulkan import/wait; close on abandonment; do not retain old pools.
- Legacy SDK34/35 completion ordering uses the native present-id guard from
  upstream PR194591, preserving the pinned stock Java embedding interface.
- Version patches and pin source/dependencies; build a native-only custom Maven
  module with unique patch coordinates. Keep shared SDK cache untouched.
- CI and release entry must verify provenance and actual arm64 APK library bytes.
- Verify policy boundary tests, build wrapper/test compilation, APK ABI/signature,
  cold starts, foreground cycles and playback on the API37 affected device.
- Record actual results separately from assumptions. API34/35 device evidence
  and long-duration resource safety must not be inferred from API37 tests.
