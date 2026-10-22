# Android service-first startup regression (2026-10-22)

P0 acceptance: an installed app must leave the launch artwork and reach its
listening UI even when the playback service creates the shared Flutter engine
before MainActivity. Preserve preferences, queues, and original music files.

## Cause and implementation

The reported 0.4.2+2005 diagnostics contain repeated cold-start sessions with
`MissingPluginException` on `cc.baka.music/originalMusic/events`, before any
bootstrap service completion. The newest session also contains successful
playback; it is not evidence that every launch remained blocked.

On the connected Android device, starting AudioService first and then opening
MainActivity reproduced the missing channel and permanent launch artwork.
Registering the app plugins earlier removed that exception, but stage tracing
then showed locale/logo restoration completed while edge-to-edge setup never
returned. Flutter's Android PlatformChannel returns without replying when no
Activity-owned PlatformMessageHandler exists. A later Activity attachment does
not complete the dropped request. See [Flutter PlatformChannel source](https://github.com/flutter/flutter/blob/master/engine/src/flutter/shell/platform/android/io/flutter/embedding/engine/systemchannels/PlatformChannel.java).

- BakaApplication installs a pre-Dart initializer in the vendored audio_service.
  Every shared-engine creation registers the icon, desktop lyric, original music,
  and document tree plugins before Dart subscribes. Lazy engine creation, route
  selection, caching, and ActivityAware attachment retain their existing owner.
- Android SystemChrome setup skips non-resumed lifecycle states. BakaSystemBars
  reapplies it on resume and on mounting an already-resumed tree.
- Startup tracing covers pre-frame preparation and `appFrameBuilt`. The device
  script requires the application frame callback, not only `runApp` invocation.
  That callback is a framework build signal, not proof of displayed pixels.
- The device script captures logcat before launching either component, filters
  by the resulting process, and rejects missing-plugin and fatal exceptions.

## Validation

Host: Windows, shared Flutter 3.47.7 SDK `D:\flutter`, Dart 3.13.5.

```powershell
D:\flutter\bin\flutter.bat test --no-pub test/system_bars_test.dart test/startup_failure_test.dart test/startup_tasks_test.dart test/app_startup_logo_test.dart
D:\flutter\bin\flutter.bat test --no-pub test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart
D:\flutter\bin\flutter.bat analyze --no-pub lib/main.dart lib/ui/system_bars.dart test/system_bars_test.dart
```

Results: 15 startup/system-bar tests and 24 navigation tests passed; static
analysis found no issues. The detached bootstrap test verifies no SystemChrome
request is sent before resume and that resume applies the style.

Release/device verification commands (preserve installed data):

```powershell
D:\flutter\bin\flutter.bat build apk --release --target-platform android-arm64 --split-per-abi --dart-define=BAKA_STARTUP_TRACE=true --no-pub
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
./scripts/test-android-startup.ps1 -Attempts 10
./scripts/test-android-startup.ps1 -ServiceFirst -Attempts 10
```

The instrumented version without the lifecycle fix fails the service-first
check: pre-frame preparation completes, but no edge-to-edge completion or
application frame follows.

Final release results for this commit: signed, R8-minified arm64 APK built and
installed over existing data as 0.4.2+2005. On model 22041216C / Android 17,
10 ordinary cold starts and 10 service-first cold starts passed, without missing
plugins, fatal exceptions, or bootstrap errors. `appFrameBuilt` occurred at
359-500 ms and 278-474 ms respectively from Dart main; these are not full
process-launch/display latencies, and service-first intentionally waits two
seconds before opening the Activity.

After waking the display with Android's `cmd power wakeup`, UI hierarchy and
screenshots separately confirmed the local Home page, directory-add action,
existing wallpaper, and four-tab dock. The device has no lock-screen password;
no authentication, input-injection permission, or screen-timeout setting was
changed. Screenshots and device diagnostics stay in ignored
`.dart_tool/startup-validation/`, outside the commit.

Delivered artifact: `build/app/outputs/flutter-apk/BakaMusic-0.4.2-startup-fix-arm64-v8a.apk`.
SHA-256: `e8d74e4f5d0c451d964d03fe88c2ceb4315c2ec7e7d0e9f34a773df22878b19d`.

Device evidence remains separate from host tests. The reporter's OPPO
PKJ110 / Android 17 environment is not the connected validation device. The
same-process engine-recreation initializer is implemented; this separate
lifecycle journey and an OPPO recheck remain outside the device evidence above.
