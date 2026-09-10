# Android background playback

## Implementation

- Match XianYu-Music-Mobile/lib/main.dart: keep audio_service in foreground
  across pauses with androidStopForegroundOnPause=false. Leave
  androidNotificationOngoing=false, as required by audio_service's assertion.
- Configure the shared audio session for music after creating the player.
- MainActivity.popSystemNavigator moves the root task into the background;
  Flutter still handles nested routes and dialogs before calling this hook.
- Explicitly set stopWithTask=false on the existing media playback service.
- The playback settings entry opens the system battery exemption request only
  after a user taps it. Already exempt apps open app details. Missing or
  restricted settings activities fall back to battery settings/app details.
- Explicit Stop retains its existing player.stop / BaseAudioHandler.stop path.
  audio_service owns foreground notification and wake-lock lifetime. No extra
  polling service or independent permanent wake lock is introduced.

## Media notification follow-up

The app now uses the vendored audio_service 0.18.19 Android notification fixes
described in third_party/audio_service/BAKA_PATCHES.md. Foreground notifications
are ongoing without enabling stopForegroundOnPause. The five expanded actions
are lyrics (unimplemented placeholder), previous, play/pause, next, favorite.
Compact controls use [1, 2, 3]. Android 13+ and OEM media islands may reorder
the system card; island placement is not an application-controlled guarantee.

Notification permission is requested during foreground playback initiation,
and settings includes a system notification settings link. Stock Android media
session notifications have permission exemptions, so missing POST_NOTIFICATIONS
alone does not establish the cause of a missing media card. Without device logs,
the user's notification/island disappearance remains unconfirmed on hardware.
Dedicated monochrome icons are kept through resource shrinking, and detected
audio duration is forwarded to the media session when source metadata lacks it.

Additional device checks: notification denied/enabled, channel disabled/enabled,
expanded five-button order on Android 12, custom actions on Android 13+, favorite
changes from both app and notification, and lyrics placeholder having no effect.

## Device validation still required

No Android device was connected during implementation. These changes address
configuration/lifecycle risks; the reported immediate stop and 40-60 second
stop have not been reproduced or confirmed fixed on hardware.

Test an installed release APK on ordinary Android and Huawei ZhuoyiTong:

1. Play a downloaded track, return from a nested page, then use root Back to
   reach the launcher. Verify playback, media notification and reopening.
2. Repeat using Home; lock the screen for at least 10 minutes.
3. Repeat with online music, including an automatic track transition.
4. Pause from the notification for over a minute, then resume from it.
5. Remove the task from Recents while playing. Verify playback continues.
6. Press Stop in the media notification. Verify audio and foreground service
   stop. Check headphone unplugging and call interruption still pause audio.
7. Open the battery settings entry, reject/accept the request, and reopen it.
   Check fallback behavior in ZhuoyiTong.

For a remaining failure, capture logcat and dumpsys at the time playback stops:

```powershell
adb logcat -v threadtime > playback-logcat.txt
adb shell dumpsys activity services cc.baka.music
adb shell dumpsys media_session
adb shell dumpsys deviceidle whitelist
```

Distinguish process death, a stopped foreground service, lost audio focus, and
network/player errors before adding further keep-alive measures. ZhuoyiTong's
host process can itself be restricted by Huawei power management; the guest
app's battery exemption cannot override restrictions on the host container.
