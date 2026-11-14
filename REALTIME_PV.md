# Real-time PV player

Select **Settings → Player appearance → Player style → Live PV**, or use the
player's settings panel. The selection is shared by local and online playback.
Opening this style requests landscape; closing the player or choosing another
style restores the application's unrestricted orientation. Selecting it in
Settings alone does not rotate Settings or start playback.

The player renders a lyric motion video in real time. It reuses the existing
audio session, seek controls, queue, lyric loader, lyric offset and playback
speed clock. Tap to show controls; controls hide during uninterrupted playback
and stay available while paused, using accessible navigation, or in a popup.
**New variation** changes the arrangement without changing the song or position.
Top/bottom controls reuse the home dock's `GlassDockSurface` (live blur,
rounded floating outline and glass highlight), with a white 12.5% translucent
surface and a light glass rim, without the dark drop shadow. Controls adapt their ink to the scene brightness.
The home dock keeps its existing default surface settings.
The style selector has no explanatory subtitle.

## Lyric decision

Keep timed words. Do not flatten the source document into line-only lyrics.

- Word-timed lyrics retain native start/duration values. Rust maps them to
  Unicode grapheme selections and computes fill; Flutter shapes and paints the
  selections, including right-to-left reading direction. Timing subdivision
  inside a multi-grapheme timed word follows the existing lyric glyph planner.
- Line-timed lyrics use complete phrase entrances, holds and exits. They do not
  acquire invented per-character singing times.
- Translation and romanization use the existing visibility settings. They are
  secondary text, rather than independent cuts. Ruby and word-timed romanization
  presentation are pending in PV; their source data is preserved.
- True vocal end times and overlaps are preserved, with up to four simultaneous
  voices. Foreground/duet voices take priority over background vocals.
- Blank timed rows end inferred line-only phrases. Without an explicit vocal
  end, inferred line-only vocal bounds end at the next boundary, capped at eight seconds;
  an unknown final boundary falls back to four seconds. These inferred bounds
  are presentation policy, not detected vocal timings.
- Before the first lyric, or with no lyrics, the track title is shown. Vocal
  end times do not clear the PV: the last scene, background and completed word
  fills remain visible until the next foreground phrase, including instrumentals.
  This extends only the visual scene, not the source vocal/word durations. Untimed
  multi-line lyrics show a timing-unavailable message, without invented sync.

## Architecture and reference

Reference inspected: `D:\Github\Music\JIZURA`, v0.13.0,
commit `4c8278cef161b38b132055e7b5efa112a5d41790`.

Reference paths: `src/08_planner.js` (seeded cuts and timing),
`src/09_render.js` (layered renderer), `src/04_styles.js` (palettes),
`src/05_anim.js` and `src/06_layouts.js` (motion and typography).
This is source inspection, not proof that the reference app was run.
JIZURA-derived palette material retains its MIT notice in
[JIZURA-MIT.txt](third_party/licenses/JIZURA-MIT.txt).

`rust/crates/baka-ffi/src/realtime_pv.rs` constructs an immutable plan with stable
track/text seeds, strict timed boundaries and UTF-16 grapheme selections. It
provides allocation-free, stateless frame evaluation into four reusable numeric
slots. Seeking backwards, pausing and resuming do not rerandomize the plan.
Inputs are bounded to 4 MiB/20,000 lines. Handles and returned strings have explicit
ownership; invalid/undersized frame buffers fail before writing. No network,
dynamic scripts, WebView or extra audio decoder is introduced.

Flutter owns text shaping, line breaks, bidi selection boxes, masks, compositing,
layout and gestures. A repaint listener drives only the canvas, not a complete
widget rebuild on each clock tick. Active text layouts are cached and released
when their scene or palette changes. The regular lyric viewport's timeline work
is suspended while PV is active. Rotation requests are serialized and scoped to
the mounted surface; the frame still fits if the platform refuses rotation.

## Port coverage and remaining work

Implemented: six basic composition variants (center, diagonal, left/right
offset, outlined frame, oversized ghost), four JIZURA-derived palettes,
phrase entrance/hold/exit motion, rings/diagonal rules, subtle camera drift,
word fill, repeated-line consistency, manual variation, and reduced motion.
Reduced motion removes scene translation, zoom, rotation and camera drift;
word fill remains synchronized. Full-screen flashes and strobing are absent.

This is the native core mode, **not the complete 1,715-part JIZURA effect set**.
Pending parity: phrase subcuts and word-specific kinetic entrances, vertical
typesetting, full layout/effect registries, transitions/morphs, multi-theme
selection, font-role matching, grain/chroma/post effects, actual beat/energy
analysis and beat-snapped cuts. Motion currently follows lyric time, not audio
amplitude. Video rendering/export and the JIZURA editor are outside this player
mode. Native texture lyric rendering stays archived and disabled.

## Validation

Run Rust tests with `cargo test -p baka-ffi realtime_pv --lib` from `rust/`.
Rebuild the host FFI library before Flutter tests. Run `test/realtime_pv_test.dart`,
`test/player_cover_preferences_test.dart`, `test/player_appearance_settings_test.dart`
and `test/player_landscape_test.dart`. Navigation changes also require
`app_page_transitions_test.dart`, `secondary_navigation_test.dart`,
`adaptive_detail_workspace_transition_test.dart` and `player_page_route_test.dart`.

Optional host screenshots use `pv.qaDirectory`, `pv.qaFont` and `pv.qaIcons` Dart
defines. Host tests/screenshots establish host behavior only. Android rotation,
predictive back, frame pacing, thermal/battery cost and background/resume require
device checks. Apple linking/XCTest, rotation and gesture checks remain pending;
iOS parity and free-account signing/renewal limits remain unchanged.


Host results for this commit (2026-11-15, Windows, D:\flutter):

- Flutter: 152 tests passed across the nine files above. These include real
  PlayerPage style switching in local/online sessions and PV push/pop/drag over
  WorkspaceShell, plus the existing predictive-back/iOS gesture transition suite.
- Rust: all four `realtime_pv` tests passed, including malformed input, Unicode,
  inferred boundaries, overlap, deterministic seeks and FFI buffer/ownership.
- Targeted Flutter analysis: no issues. Apple source ABI check: 49 production
  symbols, including all four PV exports. `git diff --check` passed.
- Clippy `--no-deps` completes with zero PV-file diagnostics (55 existing warnings
  elsewhere). Strict dependency-wide `-D warnings` is blocked by existing crypto
  and DTS lint failures; it is not recorded as a pass.
- Host visual review: 844×390 and 640×240 captures, with a real CJK font and
  Material icons. Portrait fallback/large text/reduced motion are host-tested.
  The host CJK font lacks the sample emoji glyph; Unicode selection correctness
  is tested independently. Device font fallback remains a device check.
- Generic skill security scanner does not support Dart/Rust, so its empty scan
  is not security evidence. Manual review covered borrowed pointer contracts,
  frame buffer validation, size limits, handle/string lifetime and no dynamic
  execution/network in the new pipeline. Rust quality scan: one file, no findings.


UI revision in this commit: removed the Live PV selector subtitle; replaced both
opaque control strips with the same shared glass surface as the home dock, with
16 px side gaps, 8 px vertical gaps and a 960 px maximum width. The glass is
scoped to the dark PV theme; home dock parameters are unchanged. 104 relevant
Flutter regression tests passed again after this revision, targeted analysis is
clean, and updated large-text host screenshots were visually reviewed.


Continuity and screen-awake correction: Rust now tracks foreground scene lifetime
separately from actual vocal end times. Tests cover immediately before/at/after
word end, the entire gap, the next cut and backwards seeks; the scene never
falls back to the black title screen once lyrics have begun. Scale/progress are
clamped during retained tails. PV reuses MV's `PlayerScreenAwake` override while
playing: pause, background, a covering route and disposal release the PV owner;
return/resume reacquires it. Saved music-screen preferences are not modified.


Final correction validation: 175 Flutter tests passed across 13 files (PV,
progress/time labels, screen-awake ownership, home dock, complete player,
settings and navigation). Four native PV tests passed after scene retention was
added. A further 15 PV/home-dock tests passed after removing the shadow from
white PV glass; updated screenshots confirm a light translucent surface rather
than the previous gray panel. Targeted analysis and the 49-symbol Apple source
ABI check are clean. Android/iOS physical-device proof remains pending.
