# Development SDK build verification

## SDK and dependency preservation

Shared D:\flutter switched from stable ae9b586f34a8443573f82ef57c3bf914a908cbf7 to latest main c02bb08098caf0a4c6092bf4fcb283e68d9ba509. Flutter reports 3.51.0-1.0.pre-409, engine revision 5111f8860a/content 36149448ce077b106a1b1b9f902e2d5b46dda0e1, Dart 3.15.0-188.0.dev. Source contains sealFrameTransactions and monotonic present IDs from #194591.

Pre-existing SDK pubspec.lock edits were preserved in stash 6de3042d1b6 (baka-preserve-sdk-lock-before-main-20261129), with a secondary patch backup in temporary diagnostics. They were not applied onto incompatible main SDK dependencies. Shared SDK remains on main as requested. No temporary SDK was selected as the project default.

Enforced application lockfile resolution rejected only test_api 0.7.14 -> 0.7.15, required by the development flutter_test SDK. Regular pub get resolved that one update, then build/tests used it. The experimental resolved lock is delivered beside the APK; the tracked stable application lockfile was restored byte-for-byte afterwards. Business dependencies, Rust native library, application source, production manifest policy and CI SDK pins were unchanged. This is an explicit CLI HCPP-enabled experiment.

## Build and checks

Arm64 release built with --enable-hcpp --split-per-abi --target-platform android-arm64 --no-pub. APK manifest verified EnableHcpp=true; ZIP inventory contains only arm64-v8a. Existing main render-mode selection remains SurfaceView. Signature verification passed (APK v2/v3). APK hash and exact versions/command are in build-info.json. Rust library hash remained 7d2366aedfe4381dce3c6e26be7ee3ba445b496eb03259774e2ed3bbfe34d28f.

flutter test --no-pub test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart test/mv_player_surface_test.dart test/flutter_lyric_rendering_test.dart: 38 passed. No new tests needed for this artifact-only experiment. git diff --check passed. Local review found no application-source changes to review; external Claude calls were not run.

## Device evidence and limits

Installed over existing app without clearing user data on model 22041216C. Installed hash matched the delivered artifact. Streamed cold-start log and three Home/return cycles: zero missing-buffer-release callbacks, no fatal application exception; screenshot inspected, home rendered. Existing lyric-load-failed overlay was visible; lyric fetching was not part of this graphics acceptance and is not claimed verified.

Both engines logged Impeller OpenGLES. Thus the device still does not exercise active HCPP/SurfaceControl. This build contains the upstream fix, but repair of the previously affected Vulkan-device behavior remains unverified. Obtain that device and run the same HCPP-enabled artifact before changing the production policy.

Artifacts: artifacts/android-hcpp-main (ignored), containing APK, SHA256SUMS, Flutter version, build-info and resolved experimental dependency lock. Raw logs/screenshots remain outside Git in temporary diagnostics.
