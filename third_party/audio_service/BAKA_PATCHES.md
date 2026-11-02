# Local Android notification fixes

Based on pub.dev audio_service 0.18.19, retaining its MIT license. The Darwin
implementation is unchanged.

- Expose a pre-Dart engine initializer for app-owned Android plugins. The host
  installs it from Application.onCreate; it runs on every shared-engine creation
  before executing Dart, including service-first starts and engine recreation.
  Activity attachment remains responsible for activity/window-specific handlers.

- Keep custom controls in the NotificationCompat action list as well as the
  MediaSession custom-action list. Upstream omits them from the former, so
  Android 12 and earlier cannot display all five BakaMusic controls.
- Dispatch explicit custom-action broadcasts through the active MediaSession,
  accepting only actions advertised by the current playback state.
- Mark the notification ongoing while playing or retaining foreground state
  through a pause, without enabling androidStopForegroundOnPause.
- Preserve `artHeaders` in Dart `MediaItem.copyWith`, including explicit
  replacement/clearing. Duration and metadata updates must retain CDN headers.
- Use standard media play/pause keycodes in notification PendingIntents.
  The upstream play alias uses `KEYCODE_MUTE`, which Android 16 rejects in
  `MediaController.dispatchMediaButtonEvent` before the session callback.
  Route explicit media play/pause to `onPlay`/`onPause`, not the headset toggle.
  Keep legacy aliases accepted in the callback, and retain headset hook and
  play/pause-toggle click handling for actual toggle commands.

BakaMusic supplies five controls in this order: desktop lyrics (placeholder),
previous, play/pause, next, favorite. Compact indices [1, 2, 3] refer to the full
five-action list after this patch. Android 13+ and OEM media islands can choose
their own ordering from PlaybackState and are not forced into this layout.

For an upstream upgrade, reapply these changes and verify custom buttons on
Android 12 or earlier and Android 13+, plus foreground pause/resume and Stop.
Run `:audio_service:testDebugUnitTest` for the API 36 Robolectric notification
transport regression tests. These exercise PendingIntent key eligibility and
session callbacks on the host; they are not physical-device verification.
The test JVM exports `jdk.internal.access` for API 36 shared-memory setup on
JDK 21; this setting and the Robolectric dependencies do not affect production.

## Media3 system integration (2026-11-02)

The Android backend now publishes a Media3 MediaLibrarySession from a
MediaLibraryService. The Flutter client binds through a Media3 MediaBrowser.
SessionPlayer adapts the existing Dart playback snapshots and routes commands
back to the application handler. It does not implement independent queue or
source-resolution policies. The media-button receiver and notification style
also use Media3 1.11.1, aligned with the vendored just_audio decoder modules.

Keep the custom notification/foreground policy and current handler contract
while moving each ownership boundary separately. Remaining Compat metadata,
rating, queue and browser classes are temporary serialization DTOs only.
Metadata preparation is serialized; stale artwork results cannot update the
newest metadata or a recreated service, and Player updates run on the main
thread. Service recreation reattaches the cached engine's handler.

`Media3SessionTest` tests a connected Media3 controller, transport forwarding,
user-heart metadata, both rating forms, stale IDs, advertised custom commands,
capability removal, trusted-controller policy, browser roots, task removal and
explicit stop. Retain `MediaNotificationTransportTest` for notification intent
and headset behavior. See docs/background-playback.md for migration limits and
the remaining device checks. Actual engine ownership and Dart orchestration
have not yet been fully migrated.

Host validation: 16 Android tests (9 Media3 service/controller tests and 7
notification transport tests), 33 targeted Flutter playback tests, and the
shared-SDK debug APK build passed. Change/security checks passed; quality
checks reported only long existing service/plugin files and formatting advice.
Physical OriginOS 7 / Android 17 verification remains pending. This commit
completes the system-session migration stage, not actual decoder lifecycle
ownership or the entire architecture roadmap.
