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

## Missing transport icons on OEM media cards (2026-10-17)

The existing local release artifact `BakaMusic-η-7.apk` was inspected with
`aapt2 dump resources`: the desktop-lyrics and favorite drawables were present,
but `audio_service_skip_previous`, `audio_service_play_arrow`,
`audio_service_pause` and `audio_service_skip_next` were absent. The release
resource-shrinker report marked all four as not reachable. These icon names
arrive from Dart controls and are resolved with Android `getIdentifier`, so
the resource shrinker does not see ordinary compiled resource references.

The app's `res/raw/keep.xml` now explicitly retains all four transport icons
alongside the existing custom-action icons. A regression test enumerates every
playing/favorite/desktop-lyrics combination and checks that each advertised
control icon is explicitly retained, including both play and pause.

Host validation in this commit: the notification, media-artwork, MV media-session
and desktop-lyric service suites passed (17 tests); targeted Dart analysis and
`git diff --check` passed. Using `D:\flutter`,
`flutter build apk --release --target-platform android-arm64 --split-per-abi`
succeeded. `aapt2 dump resources` on the resulting
`build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` confirmed all nine
notification-control drawables, including all five density variants of each
transport icon. No Android device was connected for this validation.

This fixes a verified release-packaging defect, not a device-confirmed OEM
compatibility result. The affected iQOO/Meizu Android 16 devices still need
release-APK checks on the lock screen and collapsed/expanded notification card:
previous, play/pause (both states), next, lyrics and favorite must be visible
where supported by the system layout and dispatch their intended actions.
System media cards may supply their own transport icons; a working Xiaomi card
does not prove the app-provided notification drawable resources are present.

## Notification pause/resume key dispatch (2026-10-17)

After restoring the missing transport icons, notification pause worked but
resume could fail while previous/next still worked. The vendored audio_service
mapped play to `KEYCODE_MUTE` and pause to `KEYCODE_MEDIA_RECORD` to distinguish
notification actions from headset clicks. In Android SDK 36 source,
`MediaController.dispatchMediaButtonEvent` rejects keys not accepted by
`KeyEvent.isMediaSessionKey`; mute is excluded, but record and skip keys are
accepted. Thus the play event can be dropped before reaching Dart or the player.

Notification PendingIntents now carry standard media play/pause keys. Explicit
play and pause keys invoke their matching callbacks and remain idempotent;
headset hook/play-pause keys still toggle. Legacy bypass callbacks remain
accepted for existing in-flight intents. No playback queue, audio-source,
foreground-lifetime or workspace policy is changed.

Host validation: API 36 Robolectric tests reproduced the rejected play key on
the old implementation (three failing tests). After the fix, all six native
tests passed, covering repeated pause/resume, explicit command idempotence,
distinct PendingIntents, skip/Stop, headset toggle/key-up and legacy aliases.
The notification, artwork, MV media-session and desktop-lyric Flutter suites
also passed (17 tests). These are host results, not affected-device proof.
The shared `D:\flutter` release arm64 split-APK build succeeded; `aapt2`
confirmed the previous icon-retention fix remains present in the resulting
`build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`.
On iQOO/Meizu Android 16, still verify repeated pause/resume from both lock
screen and notification, with the app backgrounded and after a longer pause.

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
