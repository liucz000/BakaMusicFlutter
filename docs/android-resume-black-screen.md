# Android resume black screen

## Report and mitigation

On Huawei devices running the app inside Zhuo Yi Tong, returning to the
launcher and reopening the app can leave the entire UI black while audio
continues. No affected-device log or reproduction is available locally, so
the root cause remains unconfirmed.

MainActivity now uses Flutter's TextureView render mode. This avoids the
separate SurfaceView composition path during background/foreground changes.
It applies to all Android devices because container-reported manufacturer
and model values are not a reliable way to identify this environment.
The audio_service shared engine and existing Back-to-background behavior
are retained. Texture composition can cost more than SurfaceView, so lyric
animation and video performance need regression checks on ordinary Android.

## Device acceptance checks

- Play audio, press Home, then reopen from the launcher. Repeat 10 times;
  verify visible, responsive UI, continuous audio and preserved queue/position.
- Repeat using root-page Back, recent apps and the playback notification.
- Leave playback in the background for several minutes and lock/unlock the
  device before reopening. Check both paused and playing states.
- Repeat with desktop lyrics enabled and disabled, and from the MV page.
- Check lyric scrolling, cover paging, keyboard input and MV rendering on
  both Zhuo Yi Tong and a regular Android device.

If black screens persist, capture `adb logcat -v threadtime` starting before
backgrounding through reopening (when the container exposes ADB). Record
device model, HarmonyOS version, container version, entry path and whether
touches still change playback. Inspect Flutter/Android lifecycle and graphics
errors before deciding whether a renderer-backend change is necessary.
