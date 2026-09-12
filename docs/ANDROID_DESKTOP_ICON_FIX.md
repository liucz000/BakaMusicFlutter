# Android desktop icon feedback regression

## 2026-09-13 — this commit

### Cause and change
- Connected Redmi 22041216C, Android 16 / HyperOS OS3.0.308.0.WPSCNXM:
  notification permission was allowed, but OEM shortcut app-op 10017 was ignored
  with a recent rejection. No custom pinned shortcut existed at initial inspection.
- Android now reads the Xiaomi shortcut app-op before requesting a pin and returns
  `permission_denied` for explicit ignore/error. Other manufacturers and unknown
  reflection results retain the standard ShortcutManager flow.
- The Android manifest now declares `com.android.launcher.permission.INSTALL_SHORTCUT`,
  which is required for the Xiaomi/HyperOS home-screen shortcut switch to apply
  to this package. Existing pinned entries use `updateShortcuts` as the complete
  operation; a second pin request is no longer sent after a successful update.
- When a launcher reports `requestPinShortcut` as unsupported, Android also sends
  the legacy install broadcast used by several OEM launchers and ADB containers.
- The OEM operation follows the same convention documented in
  [Telegram XiaomiUtilities](https://github.com/DrKLO/Telegram/blob/master/TMessagesProj/src/main/java/org/telegram/messenger/XiaomiUtilities.java).
  This is an OEM extension, not a portable Android permission API.
- Android actions display a page-local floating message plus persistent card text;
  permission denial includes the system settings path. The action row shows busy
  feedback. Image data and permission choices are not modified by the check.
- Request acceptance remains distinct from confirmed installation. iOS export
  behavior and route transition configuration are unchanged.

### Validation
- `flutter test --no-pub test/app_icon_desktop_test.dart test/appearance_customization_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`: 38 passed.
- Targeted `flutter analyze --no-pub` for the two settings widgets, desktop
  bridge and their two test files: no issues.
- `flutter build apk --debug --no-pub --target-platform android-arm64`: passed.
- `adb install -r build/app/outputs/flutter-apk/app-debug.apk`: succeeded.
- Device UI inspection after a tap found the update message in both the card and
  floating message. `dumpsys shortcut` confirmed the stable
  `baka_music_custom_icon` was pinned by the launcher.
- A temporary deny test reproduced the permission-closed message in both UI
  locations; app-op was restored in a finally block to its immediately preceding
  allowed state and checked again.
- Initial host test compilation hit C: disk exhaustion. Retried successfully with
  TEMP/TMP pointing at D:; no user files were removed.
- Limits: device checks cover this HyperOS device, not every launcher. Creation
  with a new custom photo and the unknown/reflection-restricted OEM branch were
  not exercised on hardware. Host navigation tests are not device gesture proof.
