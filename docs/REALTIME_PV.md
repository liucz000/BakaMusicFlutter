# Real-time PV player

## Delivery scope (2026-11-15)

The agreed scope is a useful set of major effects, not a complete JIZURA port.
Keep the current variety of entrances, exits, glyph deformation, masks, cameras
and beat response. Do not reduce it to a small fixed set of combinations or a
single palette per song. Flips, strong shakes and glitch flashes remain spaced
and cannot stack multiple intense channels on the same phrase.

The 66 registered numerical definitions are the current effect scope; they are
not 66 independently device-verified styles. Earlier full-catalog inventory and
pending counts below are historical port accounting, not release requirements.
Additional effect packs, the reference editor/export pipeline and exhaustive
reference parity are deferred. Finish timing, continuity and validation instead.

### Effect timing

Rust now applies the reference planner's recipe-specific entrance/exit duration
rules to actual vocal/line lengths. Long retained instrumental tails do not slow
the entrance down. Incoming/outgoing durations share at most 92% of a phrase;
rendering retains the reference's 10 ms entrance floor for very short phrases.
Typewriter timing counts ECMAScript non-whitespace Unicode code points, while
painting and matching continue to preserve shaped grapheme clusters.

The primary scene stays visible after its vocal end until its replacement.
Outgoing effects start at replacement and use their own recipe duration; a cut
exit leaves immediately. Source word/vocal timestamps are unchanged. Shared-glyph
morphing keeps the existing 420 ms duration, independent of this recipe timing.

### Closeout validation

- `cargo test -p baka-ffi realtime_pv --lib`: 26 passed on Windows. Includes
  14,976 timing cases from the executed upstream planner and nine Unicode count
  cases, retained gaps, outgoing boundaries, microsecond phrases and seek replay.
  Regenerating the timing fixture from the pinned reference matches byte-for-byte.
- Updated host DLL: 86 Flutter regressions passed across `realtime_pv_test.dart`,
  `player_screen_awake_test.dart`, `player_landscape_test.dart` and
  `home_discovery_dock_test.dart`. All current definitions paint through real FFI;
  sampled intermediate and glass-control captures were inspected on the host.
- Targeted Flutter analysis and `node --check` passed. Apple source ABI still
  checks 52 production symbols; this does not establish Apple linking/device
  support. Clippy completes with 56 existing diagnostics, none in this change.
  Generic quality scanning retains the planner/glyph file-length warnings.
- Connected ARM64 Android 17/API 37 native executable: 26 PV tests passed
  (0.76 seconds). The temporary executable was removed. This tests native CPU/C
  ABI behavior, not the Flutter app's actual playback or sustained frame pacing.
- Shared `D:\flutter` release build passed. The final testing package is
  `artifacts/realtime-pv/BakaMusic-PV-final-arm64-v8a.apk`, 23,470,735 bytes,
  SHA-256 `36d98c437cb0618a728d5ba83900972d067c5dead32489a79a2ec8293ea73fd0`.
  All five native libraries are arm64 ELF machine 183; PV/JNI symbols are present
  and loadable native segments match this release build.

Evidence is under ignored `artifacts/realtime-pv-finish/`. Full-song device
listening across fast/slow songs, word/line lyrics and long instrumentals, real
screen/orientation behavior, synchronization, thermal/frame pacing and Apple
build/device checks remain manual acceptance work. The current implementation
closeout does not claim those checks or exhaustive JIZURA parity are complete.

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

## Stretch exit smoothness fix (2026-11-15)

Whole-run exits no longer unconditionally enter the per-glyph painting path.
Stretch still keeps its scale/squash and three trails, but paints the shaped run
as a whole unless a glyph hold, tracking or morph actually requires individual
glyphs. Scatter continues to use individual exit transforms. This avoids
replaying a clipped paragraph for every glyph of every trail; slice/glitch bands
also benefit when no glyph transform is needed. Source recipe curves are unchanged.

An outgoing foreground now keeps the same retained scene duration used just
before replacement. Previously, after an instrumental, its hold clock clamped
back to the vocal end, jumping breathe/tracking/wave motion at exit start.
Word/vocal timing and recipe exit duration remain unchanged.

Regressions cover a long-line paragraph draw budget across stretch exit and
backward seeking, plus retained drift/breathe/wave continuity at the replacement
boundary. Each regression fails with its corresponding old behavior restored.
Windows validation: 27 Rust PV tests and 87 Flutter regressions pass; targeted
analysis and the 52-symbol Apple source ABI check pass. These checks demonstrate
continuity and reduced draw commands, not a physical-device frame-rate result.
Connected ARM64 Android native testing also passes all 27 PV tests (0.80 s).
The shared arm64 release build and native-segment/ABI audit pass. Repair package:
`artifacts/realtime-pv/BakaMusic-PV-stretch-fix-arm64-v8a.apk` (23,470,735 bytes),
SHA-256 `115e97cd7794e9bb6fa712b825deb3fdaa7d26110630a02e6b3caa03432a1148`.
All five packaged native libraries are arm64. On-device Flutter observation of
the reported transition remains to be confirmed with this package.

## Performance pass (2026-11-15)

- Control/pause rebuilds retain the same painter and shaped geometry when render
  inputs agree. Changing lyric/model, font, direction, motion preferences or
  translation/romanization still replaces and disposes the painter.
- Paper rules/circles use at most two cached vector display lists per palette.
  They keep their original camera/drift transforms and are disposed on palette
  changes/exit. The pre-lyric title reuses its shaped paragraph.
- Glyph-to-timed-box intersections and immutable box rectangles are computed at
  shaping time. Drawing preserves selection order, fill, bidi, clipping, filters
  and isolated glyph layers. No effect curves, render scale or cadence changed.
- The numeric FFI view is allocated once per model. Glass ink uses Rust's
  `baka_pv_primary` binary scene lookup rather than another full animation frame.
  It shares foreground/retention selection with the frame planner, does not
  observe audio or write frame data, and is covered against frame results at
  gaps, overlaps, backward seeks, invalid times and empty/untimed lyrics.

Windows host validation: 28 Rust PV tests, 88 Flutter regressions, targeted
analysis and the 53-symbol Apple source ABI inventory pass. Connected ARM64
Android native testing passes all 28 PV tests (0.73 s); this is CPU/C ABI testing,
not Flutter frame-rate evidence. All 81 captured before/after images match
pixel-for-pixel, covering the current recipes, cameras, morph/seek, word fills
and glass controls. Evidence/diagnostic benchmark: `artifacts/realtime-pv-perf/`.

The warm 52-glyph wave sample previously recorded 93 paper line commands per
frame; it now replays one vector picture. Paragraph and isolated-layer counts
remain unchanged. In isolated host samples, 1,000 old full-frame ink probes took
11-14 ms versus roughly 0.5-0.7 ms for the new query. These are debug host CPU
observations, not an overall FPS/power improvement claim; complete paint timings
were noisy under concurrent tests/builds. GPU effects and blur quality are kept.
Removing glyph isolation or caching glyph pictures caused small raster edge
differences in experiments and is deliberately excluded from this change.

The added FFI symbol is included in the generated Apple header/XCTest inventory.
Deploy Dart and native together. Apple linking/device tests and sustained device
Flutter playback, thermal/power and frame-pacing profiling remain unverified.
The shared `D:\flutter` arm64 release build passes. Package:
`artifacts/realtime-pv/BakaMusic-PV-performance-arm64-v8a.apk`, 23,474,831 bytes,
SHA-256 `35e014476d3f96f9ae1f578459e8020875c03b500ccda45683809e2cea9abe69`.
All five packaged native libraries are arm64 ELF machine 183; the new query and
existing PV/JNI exports are present, and native loadable segments match this
release build. Clippy completes with five existing diagnostics, none in PV;
generic Rust quality scanning retains the existing planner/glyph length warnings.

## Recovery from glyph-isolation regression (2026-11-15)

The paint-isolated transparent-span approach in `d624992` is withdrawn. On the
user's Android device, complete NEON phrases lost halves of characters and
flickered during animation. The isolated-glyph host snapshots and geometry
checks did not cover that complete-sentence/device behavior and were insufficient
to call the change fixed. Their targeted test is removed with that implementation.

Production sources are restored exactly to `7a0dfb0`, preserving its performance
caches, native scene lookup and stretch-exit continuity fixes. Use the verified
`artifacts/realtime-pv/BakaMusic-PV-performance-arm64-v8a.apk` to recover, SHA-256
`35e014476d3f96f9ae1f578459e8020875c03b500ccda45683809e2cea9abe69`.
This is the existing known-readable performance build, not a newly device-tested
rendering fix. The smaller original W/y/g clipping/fragment problem remains open.
Do not reintroduce transparent per-character paragraph variants as a fix.

A new full-sentence regression uses both reported NEON phrases with timed fills,
per-glyph wave, entry/hold/replacement and backward seek. It requires reusing the
same shaped runs instead of a separate transparent-span paragraph for each
character. This is a structural regression guard, not proof of Android pixel
parity. Any future ink fix needs complete-scene font/ligature/highlight coverage
and Android animated playback evidence before being described as device-fixed.

Recovery validation: 89 Flutter regression tests pass, targeted Flutter analysis
is clean, and the source ABI check passes all 53 symbols. The new sentence guard
rejects the withdrawn painter (58 distinct shaped paragraphs against a limit of
8 at 1200 ms). Production directories match `7a0dfb0` exactly; the archived
recovery APK hash was rechecked. Android animated playback after recovery and
Apple rendering remain unverified.

## Ink-fragment diagnosis (2026-11-15; no production rendering change)

ADB captured the current NEON player paused at 2657 ms. The first-line `beyond`
`y` has a separated bottom fragment. The installed APK SHA-256 equals the
performance build recorded above, confirming this is the restored build rather
than the withdrawn transparent-span build. Reading the screen/session and font
files did not change playback. The screenshot is kept locally at
`artifacts/realtime-pv-diagnosis/device-current.png`.

Two defects share the existing `_glyph` strategy: draw the entire shaped
paragraph through a per-character selection rectangle, then independently move
that rectangle. A selection rectangle describes layout advances/font metrics,
not ownership of outline pixels:

- Vertical selection boxes overlap adjacent lines. With device Roboto instantiated
  at weight 900, 138 px text has 182.001 px selection height but 163 px line spacing.
  For the complete `We go higher higher higher` probe, the first `g` contributes
  205 + 197 visible outline pixels to next-line `h`/`e` boxes; another `g`
  contributes 402 pixels to a next-line `g` box. They are repainted and then move
  with unrelated letters, producing duplicated, detached descender fragments.
- Horizontal advances can exclude outline pixels due to kerning/overhang and
  anti-aliasing. In the same complete phrase, one visible `W` edge pixel belongs
  to the neighbouring `e` selection box. `y`, `j`, `k` and other overhanging
  outlines also cross advance boundaries; the exact affected set depends on
  font, size and neighbouring letters. This explains why all letters are not
  affected uniformly. Expanding every crop would capture still more foreign ink.

For the currently displayed complete NEON sentence, the production sizing rule
reduces font size to 110.061 px. Selection height is 145.154 px against 130 px
line spacing: first-line `beyond`'s `y` contributes 121 + 56 visible outline pixels
inside the next-line `a`/`n` selection boxes. Its side edges also cross its own
advance boundary by a few pixels. This is a concrete source of the duplicate
bottom fragment seen in the device screenshot.

The opt-in `tool/diagnostics/realtime_pv_ink_test.dart` loads an explicit real font,
checks all 52 Latin letters, attributes outlines in three complete reported
phrases, and captures 30 consecutive wave frames per phrase. Attribution uses
standalone Latin outlines positioned at the full paragraph's shaped advances
and baselines; it first requires their reconstructed coverage to match the
whole shaped paragraph (zero pixels differing by more than 4 alpha units in all
three probes). This restricted diagnostic is not a general-purpose per-character
renderer, and does not justify changing production shaping/ligatures.

The pre-optimization painter from `7a0dfb0^`, recreated on every frame, and the
current retained painter produce identical pixels in all 90 host frames using
the device font. The Rust frame change only extracts the same primary lookup;
its motion/clip math is unchanged. Thus the crop mechanism predates that
performance commit; these checks do not establish why it first became noticeable
after optimization or rule out additional Android/backend/cache interactions.
A full older-APK/device A/B has not been performed. Captures are host raster
results; only the current screen and installed APK hash are direct device proof.

Reproduction (Windows shared Flutter SDK): pull the device's
`/system/fonts/Roboto-Regular.ttf`, instantiate its `wght` axis at 900 with
fontTools, then run:

```powershell
D:/flutter/bin/flutter.bat test tool/diagnostics/realtime_pv_ink_test.dart --no-pub --dart-define=pv.qaFont=artifacts/realtime-pv-diagnosis/Roboto-Black.ttf --dart-define=pv.qaDirectory=artifacts/realtime-pv-diagnosis/current
```

Outputs: `report.json` (alphabet crop loss and selected effects), `ownership.json`
(verified outline attribution), and complete-scene PNG sequences. Diagnostic
execution and targeted analysis pass. Production sources remain unchanged.
The original ink bug stays open. A safe correction must separate glyph ink
ownership while retaining whole-context shaping; neither arbitrary rectangle
inflation nor the reverted per-character transparent-span reshaping qualifies.

## Owned glyph ink correction (2026-11-16; Android user playback confirmed)

Replace moving full-paragraph selection crops with cached independent outlines
for context-independent Latin/CJK/emoji graphemes. Reuse each distinct grapheme's
base/bright painters within its scene, placing it at the original paragraph's
shaped advance and baseline. Original paragraph shaping still determines wraps,
kerning positions, native motion anchors and line metrics; blank lines count.
Moving glyphs have padded filter layers, without an advance-box crop. Recipe
clips, replacement glyphs, blur, transforms, outgoing/morph clocks and native
beat/camera definitions remain. Whole-run draws retain the original paragraph.

Timed highlights match UTF-16 ownership and the correct shaped line, rather
than arbitrary rectangle intersections. Complete fills paint the whole owned
outline; partial fills clip only along the singing direction. This prevents
vertical descender clipping and highlights borrowed from adjacent lines.

This differs from the withdrawn transparent-span patch: moving painters contain
only their actual grapheme, with no invisible surrounding paragraph. Arabic,
Indic and other contextual scripts, plus Latin ff/fi/fl sequences, conservatively
retain whole-run shaping/motion instead of independent per-letter transforms.
Typography takes precedence in that fallback; whole-scene motion remains.
No glyph-atlas/native-font parser or new JS runtime is introduced.

A real-font regression reconstructs five complete strings, including all three
reported phrases, Flashing neon yeah and an empty-line fixture, then compares
RGBA coverage (4-unit channel tolerance). Moving draws must contain only short
owned runs and no selection crops. A separate guard continues to reject many
full-width transparent-span variants.

The first owned-outline test APK still produced half-letter flicker in user
playback. It is superseded: removing the old finite crop also exposed native
`+/-1e9` unbounded clip sentinels directly to Canvas after font/advance scaling.
The old crop had bounded those coordinates first. The source fix now clamps
recipe clip coordinates to the padded owned-outline bounds before creating the
GPU clip, skips an identity clip entirely, and uses finite outline bounds for
partial highlights. No billion-scale coordinates reach these Canvas clips.
This is a concrete numerical hazard, not a claim that host testing proves the
reported Android flicker resolved. The new continuous-frame guard rejects clip
coordinates outside the designed scene scale.

Validation: 95 Flutter regressions pass, including the six new ink checks;
real device-font host ink checks also pass. Targeted Dart analysis is clean and
the existing source ABI check passes all 53 symbols. Generic quality scripts do
not parse Dart and are not evidence of Dart correctness. The formal arm64-only
APK is rebuilt with explicit `--target lib/main.dart`, checked for native ABI
and loadable-segment consistency, and excludes the unrelated device-probe entry.
After the user authorized ADB installation, the bounded-ink APK below installed
successfully. The user then confirmed playback: "已修复。一切正常。" This closes
the reported Android ink-fragment and half-letter flicker regression by user
manual verification. It is not an instrumented FPS measurement or Apple proof;
Apple rendering verification remains pending.

User-verified Android package: `artifacts/realtime-pv/BakaMusic-PV-bounded-ink-arm64-v8a.apk`,
23478927 bytes, SHA-256 `fd7f677020499b19f29b1e2c99dc9be88e3a66797f63b03203ebc9b734027cef`.
The preceding owned-glyph APK is superseded and must not be used for this retest.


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
[JIZURA-MIT.txt](../third_party/licenses/JIZURA-MIT.txt).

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
Pending parity: phrase subcuts, vertical typesetting, full layout/effect
registries, complete scene-matrix morphs, multi-theme selection, font-role
matching and grain/chroma/post effects. Android now observes real PCM energy
and tempo as described below; other platforms still follow lyric time.
Video rendering/export and the JIZURA editor are outside this player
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

## Effect-library migration, audio cuts and glyph motion (2026-11-15)

`node tool/import_jizura_catalog.cjs D:/Github/Music/JIZURA` reproduces the
complete upstream registry inventory in `reference/jizura/effects.json`:
364 layout, 251 enter, 102 hold, 221 exit, 260 decor, 122 treat, 130 bg,
71 cam, 138 fx and 56 trans = **1,715 registered definitions**. Each includes
its source path, definition fingerprint and explicit implementation status.
This inventory is development reference data, not a runtime effect library.
At commit `29b3cad`, five core entrance numerical recipes had native-port status:
cut, type, pop, drop and spin. Current coverage is listed in the next section.
The importer also executes the actual upstream functions to generate 350
motion traces; Rust tests compare the native results against those traces.
The upstream font/layout environment is not yet replicated.
No upstream JavaScript is executed by the production app.

Android's vendored just_audio wraps both Media3 sinks with `BakaPvAudioSink`.
It borrows decoded direct PCM buffers once per timestamp/buffer, preserving
sample format, channel count, float precision, buffer positions and delegate
partial-write behavior. Compressed passthrough/offload remains untouched and
does not provide analysis. PCM is never sent through Dart or copied for PV.
Only an active PV surface owns analysis. Rust uses bounded 50 Hz RMS/high-pass
energy and log-onset history, tempo autocorrelation (70–180 BPM), phase search
and confidence gates, based on `src/10_audio.js`. It needs approximately four
seconds of usable PCM, resets on format changes/seek/flush, and never fabricates
a BPM for silence. This online windowed analyzer adapts the upstream whole-file
analysis; it is not an offline song beat map. It does not infer time signatures.

With a confident estimate, the layout changes every four detected beats and
scale responds to the measured pulse. The actual playback clock drives audio
analysis; lyric offset only shifts lyric rendering. No confidence/offload/no
PCM keeps the deterministic lyric arrangement. Reduced motion disables pulse
and beat-driven layout changes. Audio/UI access uses try-locks; a recent
observation bridges brief analyzer contention instead of flashing the layout.
Apple/desktop PCM observation is pending; shared ABI and lyric motion work
without pretending those platforms have audio analysis.

Rust now keeps independent UTF-16 grapheme shape ranges alongside timed lyric
fill ranges. Up to 256 graphemes per line receive individual transforms; longer
lines retain normal phrase painting and word highlights. Cut/type/pop/drop/spin
use the upstream easing, staggering, bounce and deterministic numeric hash.
Non-overlapping foreground phrases greedily match each old grapheme at most
once, using `09_render.drawMorph`'s matching rule and cubic easing. Shared
characters glide between shaped positions and font sizes; unmatched old glyphs
drip/stretch/blur away, and new ones condense from blur. Flutter clips existing
shaped runs, preserving karaoke highlights. Settled frames use whole-run paint
instead of per-glyph layers. RTL keeps whole-run painting. This is a glyph-level
adaptation: complete old/new global scene matrices, colors and stroke-piece
assembly are still pending. It does not change source lyric timestamps.

Narrow-window fallback places the progress bar above transport buttons; the
toolbar omits the small mode badge where needed. Large-text portrait fallback
is covered even if the OS refuses landscape.


This migration batch: 146 Flutter tests passed across eight PV/player/dock/
navigation/screen-awake files. Ten native tests passed, including the 350 actual
upstream recipe traces, PCM 120 BPM detection, silence/seek/format reset, float
NaN handling, confidence gates, reduced motion and one-to-one Unicode morph
mapping. Seven PV tests passed again with the final host DLL and real CJK font;
intermediate morph frames were visually inspected. Both Java PCM sink tests
passed and Android JNI cargo check passed. Targeted Dart analysis is clean;
Apple source inventory checks all 51 symbols. No Apple/device runtime proof.
The generic quality scan finds the PV file-length advisory and one long ABI
comment; this is not a compiler/security failure.

## Core recipe and camera expansion (2026-11-15)

At commit `ea9e39f`, the native numerical registry covered **38 definitions**
(33 added in that batch); **1,677 remained pending**, including layout/decor/treat/bg/fx/
transition packs. These counts track actual source recipes, not aliases or
metadata-only registrations. They do not establish complete visual parity.

- 11 entrances: cut, type, pop, drop, spin, stretch, wipe, blur, zoom, flicker,
  slice. Type now paints its cursor against shaped boxes. Stretch includes
  multiple streak copies; wipe clips in its seeded direction; slice uses
  deterministic irregular horizontal bands.
- All six original holds: still, jitter, drift, breathe, wave, glitchtick.
- Eight exits: cut, slice, wipe, shrink, blur, stretch, scatter, glitch.
  Stroke-piece assemble/explode/fall/drift and scramble substitution are pending.
- 13 cameras: push, orbitDrift, barrelRoll, pendulumSway, focusIn, rackFocus,
  earthquake, floatNoise, vertigo, tiltDown, spiralIn, snapPan, jelly. Native
  Mulberry32 parameter generation and camera curves match the reference. Real
  measured beat envelopes feed earthquake/jelly. SnapPan currently uses its
  seeded cut-relative time; selecting an offline beat-map boundary is pending.

Rust composes additive translations/rotations and multiplicative scale/opacity,
plus item size, blur, tracking, clips, bands, streaks and camera transforms.
Flutter paints these with shaped lyric masks; existing word-fill timing stays
independent. Item tracking is adapted to shaped grapheme positions instead of
reflowing with JIZURA's font measuring system. RTL and over-256-grapheme lines
retain whole-run painting. Camera skew uses the tangent matrix coefficient.
Transient camera/effect motion can intentionally travel beyond the designed
frame; reduced motion keeps the complete static fitted frame.

Outgoing effects start only after incoming content exists. Old/new foregrounds
share the same row rather than creating an extra duet row. Dense matching
phrases use the existing morph; other phrases use the seeded entrance/exit.
Gaps retain the old scene without running its exit. Reduced motion disables
all recipe/camera transforms and outgoing tails. Identity item effects avoid
additional saveLayers; blur/streak layers are limited to the designed viewport.

`core-recipe-fixtures.json` records 1,788 real upstream recipe evaluations;
`camera-fixtures.json` records 520 evaluations, including seeded planning,
short/long cuts and available/unavailable beats. Together with the original
350 entrance samples, native tests compare 2,658 reference evaluations.
The importer regenerates these fixtures and current per-definition status.
Physical-device frame time, memory/thermal behavior and Apple linking/rendering
remain pending; host rendering does not establish those acceptance gates.

Validation for this batch: 13 Rust tests passed, including all 2,658 upstream
evaluations and the new replacement-before-exit/reduced-motion regression.
84 Flutter tests passed across PV, actual landscape player, screen-awake and
home dock. The PV test paints all 38 seeded recipe selections; eight PV tests
passed again after the final cursor/wipe-bar/streak-alpha correction. Targeted
Dart analysis and the 51-symbol Apple ABI inventory check are clean. Clippy
`--no-deps` completes with the same 55 existing warnings and no PV diagnostics;
the literal 6.28 in upstream seeded camera planning is intentionally preserved.
The generic quality scan retains the main PV file-length advisory; it reports
no findings in the new recipe/camera modules. ARM64 native compilation passes.

## Shaped geometry and glyph masks (2026-11-15)

Current numerical coverage: **52 definitions; 1,663 pending**. Added 14 actual
`11p_enter.js` recipes: riseMask, dropMask, slideL, slideR, domino, bounceBig,
squashDrop, rubber, skewIn, blurStagger, fadeStagger, waveIn, spiralIn, magnet.
These are native calculations with the original staggering, spring/pivot math,
mask windows, seeded directions and geometry-dependent offsets, not aliases.

`baka_pv_geometry` accepts shaped rest geometry once per cached cut/font revision:
font/item metrics plus glyph x/y, advance/height, line/column/count, font factor
and rotation. Flutter supplies real TextPainter positions; Rust validates and
copies borrowed data transactionally. Bad counts, nonfinite values, invalid
metadata, cuts and ranges leave the previous geometry intact. Calls share the
UI owner's plan and must not run concurrently with frame evaluation/free.
Newline UTF-16 offsets are retained, but newline separators are excluded from
the animated glyph sequence. Whole-run fallback remains for over-256-grapheme
lines; empty shape sequences skip geometry upload. Emoji/combining graphemes
are never split to manufacture geometry.

The glyph frame now has 12 values: dx/dy em, sx/sy, rotation radians, alpha,
blur em, skew radians and clip X/Y intervals relative to the glyph centre.
Flutter applies rotation, shear, scale and clipping in upstream order and
preserves timed word masks. Layout/shaping revisions upload before evaluating
the first rendered frame. This is a shared C ABI addition (52 symbols); Apple
link/device execution remains pending. This batch does not change Android PCM
observation or the existing no-black-gap/screen-awake/glass controls.

`glyph-fixtures.json` adds 4,704 executions of the actual upstream recipes with
supplied geometric test inputs (42/138/360 px, narrow/wide glyphs, singleton/
six-glyph sequences and rotated glyphs). The fixture harness supplies measurement
geometry; it does not prove upstream fonts or its reference UI were run.
Total numerical fixture executions: 7,362. Separate host rendering covers real
TextPainter geometry and all 52 selectable definitions, with representative
mask/skew/spiral frames inspected using a CJK font. RTL retains whole-run drawing;
full vertical/font-role/typesetting and reference visual parity remain pending.

Validation: 16 native tests passed, including 7,362 source evaluations and
transactional geometry/Unicode checks. 84 Flutter regressions passed across
PV, player, dock and screen-awake; ten PV tests then passed with added measured-
width/word-timing, multiline grapheme, RTL and long-run fallback cases. Targeted
analysis is clean. Clippy `--no-deps` completes with 55 existing warnings and no
PV diagnostics. Android JNI cargo check and the 52-symbol Apple source ABI check
pass. No new release APK or device/Apple runtime verification is claimed here.

## Completion gates for the active full-port goal

Clock correction (2026-11-15): random recipes now receive the main timeline's
24 Hz tick (`floor(t*24+1e-6)`), matching the zero-koma random-clock rule in
`09_render.js`, instead of a 60 Hz cut-local counter. Flicker, jitter,
glitchtick, glitch exits and earthquake use the same global tick. Continuous
motion and real lyric/word timing stay independent. Source fixtures now include
both zero and 3.25-second cut starts (3,576 core and 1,040 camera evaluations),
and a repeated-line regression covers same-tick stability, crossing a tick,
cut changes and backward seeks. Full project FPS/koma motion quantization and
time-lagged chromatic passes remain part of the pending planner/render port.

The full-port verification checklist remains open; product tuning below does
not establish complete runtime coverage:

1. All 1,715 definitions have their real runtime implementation and verified
   source mapping. Inventory rows, aliases and numerical-only status are not
   proof of complete rendering.
2. Layout, decor, treatment, background, camera, post-effects and transitions
   render through their required primitives, including multi-item compositions,
   typography/vertical text, stroke pieces, chromatic passes and whole-scene
   morph matrices. Compare representative renders against the actual reference.
3. The planner integrates those effects, phrase/subcuts and reliable audio-beat
   boundaries while preserving word/translation/romanization/vocal semantics,
   deterministic seeking and the existing playback session.
4. Preserve shared local/online settings, landscape lifetime, bright transparent
   controls, continuous scene retention and MV-style screen-awake ownership.
5. Relevant Rust/Flutter/native checks, source ABI and release package checks
   pass; device evidence establishes playback synchronization, frame pacing,
   orientation, background/resume and memory/thermal behavior. Keep platform
   capabilities and unverified Apple/device work explicit.
6. Finish atomic source commits, license attribution and accurate documentation;
   no pending implementation or acceptance gate is relabeled as complete.

Clock correction validation: 18 native tests and ten real-FFI PV Flutter tests
passed; total current fixture evaluations are 9,670. This does not close the
remaining planner, render or device-parity gates.

## Product direction and physics entrances (2026-11-15)

The user revised the target from exhaustive JIZURA parity to adaptation for this
player, then explicitly retained the existing rich visual direction. Effects
continue to expand. A small fixed set of quiet compositions, a fixed per-song
palette and removal of beat-driven layout changes were rejected and are not
shipped. The complete upstream inventory remains reference material. Its 1,715
rows alone do not establish runtime coverage; pending definitions remain
visible while the native port continues. Frequency tuning does not remove that
work or establish completion of the full-port checklist.

This batch adds four actual `src/11p_enterB.js` glyph recipes: `springIn`,
`rollIn`, `rockSettle` and `stopMotion`. They provide spring velocity stretch,
distance-coupled rolling, geometry-based corner landing/rocking and five held
key poses. Rust evaluates motion; Flutter uses its existing shaped glyph/mask
renderer. RollIn uses the product's existing 0.7 motion amount. All four use the
existing horizontal typesetting path; this does not establish vertical parity.
The native numerical library now covers 56 definitions. Reference fixture
evaluations total 11,014, including 6,048 shaped glyph cases.

Only high-intensity effects are rate limited. At most one foreground per eight
is eligible for one intense channel (entrance, hold, exit or camera), with at
least four seconds between selected accents and no backing-vocal accents.
Spin/flicker/spiral/rolling/stop-motion entrances, jitter/glitch holds, glitch
exits and barrel-roll/earthquake/jelly cameras retain a chance to appear.
They cannot stack on the same phrase. Other entrances, palettes, layouts,
word timing, repeated-glyph morphs and beat-driven changes retain their prior
behavior. Planning remains deterministic across seeks.

Validation for this batch: 19 native PV tests pass, including executed source
fixtures and a multi-song scheduling regression that verifies spacing,
non-stacking and preservation of all 29 entrances. 86 Flutter tests pass across
PV, screen-awake ownership, landscape/full player and home dock; the painter
test reaches all 56 definitions after rate limiting. Targeted analysis and the
52-symbol Apple source ABI check pass. Host CJK captures of the new entrances
were reviewed. Device frame pacing, synchronization, thermal cost and Apple
build/device checks remain unverified.

ARM64 release package for this batch:
`artifacts/realtime-pv/BakaMusic-PV-physics-arm64-v8a.apk` (23,458,447 bytes),
SHA-256 `f74f5630c152623d6f645bdcd19c12e3141b0354ec4801827b28e5b845ccfa04`.
Built with `scripts/build-arm64-v8a.bat release` using `D:\flutter`.
All five packaged native libraries are arm64 ELF machine 183; PV geometry,
frame/audio and JNI observer symbols are present. Loadable native segments
match this batch's Rust release output. This is package evidence, not device
playback/performance evidence.

## Glyph ink, back faces and cylinder (2026-11-15)

Added actual `src/11p_enter.js` recipes `flipX`, `flipY`, `fold`, `randomOrder`
and `src/11p_enterB.js` `cylinder`: the card's accent-colored square back,
front/back shading, signed vertical scale, alternate edge folding, random
accent reveals and width-dependent drum projection. The foreground glyph path
uses the existing shaped Unicode selections. Vertical layout and alternate
accent-role items remain part of pending layout/treatment work.

The native frame now has 14 values per shaped glyph. The last two are an ARGB
ink override (-1 retains source ink) and a replacement Unicode code point
(0 retains source glyph). Native channel interpolation matches upstream
`J.mix` rounding. One shared palette array is serialized with the plan, so
Flutter background/ink and Rust shading use identical colors. Overlapping and
outgoing voices use the primary visible scene's palette. The plan publishes
`glyph_width`; Dart rejects an incompatible native binary before frame access.
Dart and native artifacts must be deployed together.

Flutter applies ink through the existing glyph layer, and caches replacement
TextPainters per active scene/font. A square back uses its own advance rather
than clipping to a narrow source letter. This introduces no per-frame string
parsing or per-glyph text shaping; the cached square is released with the scene.
Source word/voice timing and final karaoke fill remain unchanged. FlipX, flipY
and cylinder join the existing intense-effect spacing/one-channel rule.

Numerical coverage now includes 61 definitions (1,654 still pending). Executed
source fixtures cover 17,734 inputs, including 12,768 glyph cases. New colored
recipes run against all four palettes; cylinder fixtures carry measured item
width, and glyphs vary in width, font size and line metadata.

Validation: 20 Rust PV tests and 86 Flutter regressions passed. A native overlap
test checks common visible ink, card backs, exact word fill and reduced motion.
The real-FFI Flutter painter test reaches all 61 definitions, including the
low-frequency flips. Targeted Flutter analysis and the 52-symbol Apple source
ABI check pass; CJK captures of all five entrances were reviewed. Generic quality
checks report the existing planner length and the growing glyph module length
(980/588 lines), with no error. Apple linking/device checks, Android device frame
pacing/synchronization and broader reference-render parity remain unverified.

Clippy `--no-deps` completes with 56 existing diagnostics, including a
`collapsible_match` suggestion in the unchanged core recipe module; changed PV
files have no Clippy diagnostic. The release APK is
`artifacts/realtime-pv/BakaMusic-PV-glyph-color-arm64-v8a.apk` (23,462,543 bytes),
SHA-256 `15096bb9cad0c10fa7de35d9e4e48a61b9d51a8358a2b86b9055947f710fc5c2`.
Built with the shared `D:\flutter` arm64 split script. All five packaged native
libraries are arm64 ELF machine 183. PV geometry/frame/audio/JNI symbols are
present, and loadable native segments match this Rust release build. This does
not establish physical-device playback or performance.

## Graphic masks and post-decoration commands (2026-11-15)

Added actual `src/11p_enter.js` `shutter`, `iris`, `diagWipe`, `blinds` and
`checker` entrances. These use rectangular/circular/polygon clipping, opening
accent rails, an expanding circular outline, a slanted cover/reveal block and
seeded checker tiles. Source hooks are executed by the build-time importer:
720 cases capture 9,408 clip commands and 1,590 post commands, including zero,
intermediate and settled progress, three font sizes, wide/multiline/narrow
shaped boxes and two seeds. This is supplied-geometry source execution, not a
comparison of fully rendered upstream typography/camera/layout combinations.

`realtime_pv_graphics.rs` emits a fixed numeric command buffer. Each command
has an opcode, up to eight coordinates, opacity and stroke width. Clip geometry
and post-decoration have separate lists; Flutter applies the clip only while
painting the lyric, then draws accent decoration after restoring that clip.
Translation/romanization remain secondary text outside this lyric mask. Iris
scales both the shaped text and its graphics, including the minimum pixel
stroke. Graphic entrances reuse whole-run text painting unless a hold/morph
requires per-glyph motion.

The plan publishes `graphics_format: 1`, offset and payload size. Dart rejects
an incompatible format before frame access; native and Dart releases must be
deployed together. Space is reserved only when a plan contains a graphic
entrance: two lists of at most 512 twelve-double commands, plus six header
values, add 393,408 bytes across four slots. Frames allocate no command vectors.
Degenerate/unavailable shaped geometry retains the complete lyric without a
mask. An extreme checker aspect ratio beyond the fixed command budget also
falls back as a whole instead of drawing a truncated grid. This is an explicit
bounded fallback, not evidence of unrestricted geometry parity.

Shaped geometry now retains original pixel extents as well as em coordinates.
This avoids an em/pixel round-trip changing ceil-based strip counts. The oracle
uses exact supplied rest extents and applies font scaling once; a 109.2 px
multiline box exercises the integer-boundary regression. The glyph recipe
range is explicit, so adding whole-item entrances no longer shifts the previous
geometry-dependent glyph dispatch boundary.

Native numerical coverage is now 66 definitions, with 1,649 pending. There are
18,454 reference fixture inputs across the five fixture files. Host validation:
23 Rust PV tests and 86 Flutter regressions pass; the real-FFI painter reaches all
66 definitions, validates nonempty native clip paths and renders CJK intermediate
captures for all five masks. A planner regression covers word fill, a six-second
retained tail, clearing graphic state at the next cut/reduced motion and exact
backward seeking. Targeted Flutter analysis, diff checks and the unchanged
52-symbol Apple source ABI check pass. Clippy `--no-deps` completes with 56
existing diagnostics (one in the unchanged core recipes); changed PV files have
none. Generic quality checks retain file-length warnings for the growing planner
and glyph module; the new graphics module has no quality finding.

Connected-device native validation: ARM64 Android 17/API 37, model 22041216C.
Built with the NDK 29.0.14206865 aarch64 Android-24 toolchain, copied the stripped
native test executable into `/data/local/tmp`, and ran its `realtime_pv
--nocapture` test filter. All 23 PV tests passed on the device (0.85 seconds),
including the executed-source fixtures, buffer/geometry validation, actual-PCM
analyzer, retained scenes and seeks. The temporary executable was removed after
the successful run. Output is kept in the ignored
`artifacts/realtime-pv-masks/device-native-tests.txt`. This is native CPU/C ABI
evidence, not Flutter playback, screen-awake, rotation, frame-pacing, thermal or
end-to-end audio-sync evidence. Those device checks and Apple build/device
validation remain open, as does the full effect-library port.

Release artifact: `artifacts/realtime-pv/BakaMusic-PV-masks-arm64-v8a.apk`
(23,470,735 bytes), SHA-256
`b26f262384d4a3373375906e2c640a7f5bf52074871af86a5fe41da1e8c1ebda`.
The shared `D:\flutter` arm64 build script completed successfully. All five
packaged native libraries are arm64 ELF machine 183; geometry/frame/audio/JNI
symbols are present, and the loadable native segments match this release build.
This package has not been used to establish end-to-end device playback evidence.

## Android PV controls accessibility fix (2026-11-16)

The reported always-visible toolbar and transport were observed during active
PV playback on Android 17/API 37. Device accessibility diagnostics showed GKD
and a wallet automation service declaring spoken feedback while touch
exploration was disabled. The PV surface used Flutter's general
`accessibleNavigation` flag to disable its idle timer, so those background
services could keep both bars visible indefinitely.

Android now reads `AccessibilityManager.isTouchExplorationEnabled` and listens
for actual touch-exploration changes through an engine-owned plugin. The
subscription survives Activity recreation and is removed when the engine or
last Dart listener detaches. PV controls hide after five idle seconds during
playback when touch exploration is off. Touch exploration, pause and open
settings/queue popups keep them available. Native updates cannot reenable the
timer while a popup is open. Other platforms and unavailable native readings
retain Flutter's accessibility behavior.

Validation: `flutter test test/realtime_pv_test.dart
test/immersive_lyrics_test.dart --no-pub` passes all 21 tests. The added cases
cover the reported general-accessibility/automation combination, actual touch
exploration, unavailable native readings, live changes, popup completion,
position updates, touch restoration and subscription cancellation. Targeted
Dart analysis and diff whitespace checks pass. The shared `D:\flutter` ARM64
release build succeeds; all five packaged native libraries are arm64 ELF
machine 183. Test artifact:
`D:/Downloads/BakaMusic-remote-adb/pv-controls-20261116/BakaMusic-PV-controls-arm64-v8a.apk`,
24,146,776 bytes, SHA-256
`796e28eb48b16b8b0e2ac7798831ae2b75dc6718210e1bca781605f1146a9f4e`.

Remote installation attempts failed during the ADB transport handshake before
any APK upload or package-manager invocation. The user then requested ending
device verification and closing the temporary relay. This commit has no
post-install device proof or actual TalkBack interaction proof; the original
device screenshots/diagnostics are kept privately outside the repository.
