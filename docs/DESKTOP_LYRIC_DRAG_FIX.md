# Android desktop lyric drag regression (2026-09-12)

## Diagnosis

Device: 22041216C, Android 16, OS3.0.308.0.WPSCNXM, density 440 dpi.
The unlocked overlay has NOT_FOCUSABLE / NOT_TOUCH_MODAL, without
NOT_TOUCHABLE: this was not the locked pass-through state.

The lyric GestureDetector used a pan recognizer inside nested vertical
SingleChildScrollViews. Slow vertical movement crosses the scroll recognizer's
axis threshold before the larger pan threshold, so scrolling/overscroll wins
instead of window movement. Faster samples may cross both thresholds together,
which explains input-dependent success; this is not evidence of an OEM-only bug.
Short text also left the rest of the reserved lyric height outside the gesture
hit target, especially the expanded 144 logical-pixel lyric area.

## Fix

- Use child vertical/horizontal drag recognizers with the same axis threshold
  as scrolling. Android continues to calculate both movement axes from raw
  screen coordinates, so diagonal movement is preserved.
- Extend the opaque lyric hit target to its reserved height, including blank
  space below short text.
- Only end an accepted drag; losing recognizer cancellation and ordinary taps
  do not send spurious endDrag messages. Accepted pointer cancellation ends it.
- Keep control-area scrolling and slider/button gestures separate from the
  lyric drag target. No Rust lyric logic or Android window flags changed.

## Validation

- Added `test/desktop_lyric_drag_test.dart`: slow vertical, horizontal and
  diagonal movement, compact constrained viewport, expanded blank space,
  pointer cancellation and tap behavior. Both regression cases failed before
  the fix and pass after it.
- `flutter test --no-pub test/desktop_lyric_drag_test.dart
  test/desktop_lyrics_test.dart test/desktop_lyric_layout_test.dart
  test/desktop_lyric_lock_persistence_test.dart test/desktop_lyric_motion_test.dart
  test/desktop_lyric_custom_colors_test.dart`: 24 passed.
- `flutter analyze --no-pub lib/desktop_lyrics/desktop_lyric_overlay.dart
  test/desktop_lyric_drag_test.dart`: no issues.
- `flutter build apk --debug --target-platform android-arm64 --split-per-abi
  --no-pub`: passed. Installed with `adb install -r` (retained application data).
  This validation APK uses the current working tree, including existing work
  outside this fix; those unrelated files are excluded from this commit.
- ADB ordinary swipes, no long press, verified using WindowManager bounds:
  - Compact diagonal: (672,497) -> (592,677), size unchanged at 354x209.
  - Compact horizontal: (592,677) -> (681,677), size unchanged at 354x209.
  - Expanded blank area: (101,677) -> (51,497), unchanged at 972x1251.
  - Collapsed and returned window near top center at (363,197).
- Only the connected device was exercised; comparison device was not available.
  Validation used a debug APK, not a release build.
