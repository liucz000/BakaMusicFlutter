# Playback page idle-work reduction (2026-09-13)

## Scope

This is the first, presentation-preserving pass. Production still uses Flutter
text shaping, cached text images and GPU-backed drawing/compositing. Rust still
owns lyric parsing, timelines and numerical motion. No renderer feature, shader,
glow, per-word effect, frame-rate cap or audio service was changed.

- **Time labels:** a local listener compares the displayed elapsed/remaining
  seconds. Unchanged labels retain their widgets; the seek thumb still uses the
  original vsync position. Duration updates, preview rounding/clamping and
  backwards seeks remain immediate. No polling timer is added.
- **Paused background:** the motion controller stops at its current phase and
  resumes from that phase when playback resumes. Artwork and its existing
  loading/crossfade remain mounted. Reduced-motion behavior remains supported.
- **Hidden lyrics:** only a completely covered, narrow-layout lyric page mutes
  its row tickers and stops lyric-position notifications. The shared audio clock
  continues for the seek thumb, and incoming playback samples/offsets stay
  current. Any exposed lyric pixels, including a swipe that has not crossed the
  page-selection midpoint, keep their original animation cadence.
- **Return/rotation:** restore the latest lyric time before an incoming swipe
  paints. A dependency pass primes newly exposed split-layout lyrics; their new
  measured geometry corrects the retained scroll position before list painting,
  not against the previous viewport's extent or in a later frame. Missed release
  animations settle rather than replay. Manual browsing, state and text caches
  remain retained; the existing manual inactivity timeout still applies.

The foreground lyric painter and native motion functions are unchanged. This
does not claim reduced GPU work while viewing continuous full-effect lyrics;
draw-call/shader optimization is deferred until profiling and visual comparison.

## Validation

Environment: Windows / Flutter 3.47.2 / Dart 3.13.2. The existing Windows FFI DLL
is used; this pass has no Rust or ABI change. Run from the repository root:

```powershell
$env:NO_PROXY = '127.0.0.1,localhost,::1'
flutter test --no-pub --concurrency=1 `
  test/player_time_labels_test.dart test/flowing_background_loading_test.dart `
  test/lyric_clock_idle_test.dart test/lyric_pager_regression_test.dart `
  test/lyric_presentation_test.dart test/player_landscape_test.dart `
  test/flutter_lyric_rendering_test.dart test/lyric_texture_motion_test.dart `
  test/immersive_lyrics_test.dart test/lyric_offset_test.dart `
  test/lyric_display_settings_test.dart test/lyric_viewport_test.dart `
  test/native_lyric_math_test.dart test/app_page_transitions_test.dart `
  test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart
flutter analyze --no-pub
flutter test --no-pub --concurrency=1
```

New regressions check subsecond text widget identity, uninterrupted seek-thumb
updates, frozen background transforms/no paused animation callbacks, hidden lyric
notification/ticker counts, offset/seek catch-up, Android/iOS light/dark partial
and cancelled swipes, retained state/manual scroll, and the first split-layout
frame after hidden playback advances. Existing lyric pixel/motion tests and the
three navigation transition guards remain part of acceptance.

Initial validation found a missing animation-start pump in the new pager fixture
and a real stale-row first frame on hidden-to-split rotation. The fixture timing
and pre-paint scroll correction were fixed separately. Logs, including failed
attempts, are retained locally under ignored `artifacts/player-idle-work/`.

Final command outcomes are recorded below after execution. Host tests establish
scheduling/layout invariants, not physical-device power or visual parity.

## Device follow-up

Use the same physical device, build mode, brightness, refresh rate, audio file,
output route and network conditions for repeated before/after runs. Compare
foreground full lyrics, cover-only playback, paused playback and screen-off
audio separately. Record UI/raster timings, CPU/GPU activity, temperature and
energy; do not infer battery savings from frame timings alone or debug builds.
`BAKA_FRAME_TRACE=true` provides the existing opt-in timing logs in profile mode.

Android/iOS device power and visual checks, Apple builds, existing lyric parity
work and free-account signing/renewal remain pending. No percentage power-saving
claim accompanies this change.
