# Desktop lyric horizontal center snapping (2026-09-12)

## Behavior

- While dragging unlocked lyrics, align the window's horizontal center with the
  display center when the unsnapped position comes within 12dp of it.
- Once snapped, retain centering until horizontal movement exceeds 24dp. This
  hysteresis prevents flickering around the entry threshold. Vertical movement
  stays free; there is no vertical-center or screen-edge snapping.
- For almost-full-width windows, cap entry/release thresholds at 25%/40% of
  available horizontal travel, so the sides remain reachable.
- Apply snapping only during dragging, not to arbitrary saved positions on load.
  A snapped anchor is saved as 0.5 using existing persistence; it stays centered
  when lyrics/control widths change or the screen rotates.
- Continue using the original raw screen-space drag origin, not the snapped
  window position, so drag offsets never accumulate and pulling away releases it.

The change belongs to existing Android WindowManager geometry plumbing
(`DesktopLyricGeometry`), not lyric parsing, timing or lyric animation math.
Flutter gestures and Rust lyric processing remain unchanged. No new settings.

## Validation

- `flutter build apk --debug --target-platform android-arm64 --split-per-abi
  --no-pub`: passed; `adb install -r` succeeded with app data retained. The
  validation APK includes existing working-tree changes outside this feature;
  they are excluded from this commit.
- `scripts/test-desktop-lyric-geometry.ps1`: 38 checks passed, including both
  entry boundaries, hysteresis/release, 3x density, near-full/full/oversized
  windows, screen edges, odd widths, re-entry and centered width changes.
- `flutter test --no-pub test/desktop_lyric_drag_test.dart
  test/desktop_lyrics_test.dart test/desktop_lyric_lock_persistence_test.dart`:
  14 passed.
- Connected device: 22041216C, Android 16 / OS3.0.308.0.WPSCNXM, 1080x2460,
  density 440 dpi. Individual ordinary ADB swipes verified with WindowManager:
  - Entry from left: raw target x=343, actual x=363 for width=354 (center=540).
  - Hold: +50px horizontal input retained x=363 while y moved 360 -> 450.
  - Release: +100px horizontal input moved x=363 -> 462 (pixel rounding).
  - Re-entry from right returned x=363 and y=250.
  - Force-stop/relaunch retained centered x=363; existing normalized vertical
    persistence rounded y=250 to 249.
  - Expand/collapse: x=54,width=972 -> x=363,width=354; both center at 540.
- Initial batched ADB attempts included missed gestures; the individual checks
  above were repeated with settled window bounds. This does not establish
  release-build or other-device behavior. No physical rotation was tested;
  the changed-width calculation is covered by the native checks.
