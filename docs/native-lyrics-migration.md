# Native lyric migration

## Continuous auto-follow trajectory (2026-10-29)

The user's motion feedback supersedes the PC scroll-spring presentation below.
Auto-follow now uses a Rust quintic trajectory with gentle rest-to-rest departure
and arrival, and continuous position, velocity and acceleration on retargets.
Flutter retains the list, typography, per-row paint transforms and gestures.
The bounded duration depends on displacement and the existing native tempo hint;
near-target corrections shorten their horizon while retaining derivatives.
The previous native spring remains available for other lyric motion.

The row follow wave is 18 ms per subsequent group, capped at 72 ms and reduced
for large displacements. Moving rows and same-anchor geometry corrections never
restart that delay. This fixes repeated layout corrections freezing a delayed
row, instead of merely changing when the overall scroll starts. Interludes and
the prior release/scroll overlap remain; incoming lyric activation still follows
vocal time. Reduced motion and hidden-page reflow keep their snap paths.

The additive `baka_lyric_scroll_motion` ABI evaluates position, velocity,
acceleration and duration without allocations. Apple C declarations, Swift
symbol-retention inventory and the source inventory test are synchronized.
Host verification and remaining device gates are recorded in IOS_STATUS.md.
No subjective device smoothness or frame-time result is inferred from unit tests.

## Overlapping release and auto-follow (2026-10-29)

Rust's grouped follow timeline now advances the scroll anchor to the upcoming
main group as soon as the previous vocal buffer releases during an ordinary
gap. Previously, release ink began at the previous line's end while the scroll
anchor remained there until the next vocal started, making the two animations
appear serial. Flutter's existing release and velocity-preserving scroll
springs now run together; upcoming rows are not marked hot or buffered early.
Overlapping voices retain their buffer policy, and the final row stays anchored.

Long interludes keep the waiting anchor while the native interval is present.
At its exit, auto-follow advances immediately, overlapping the retained 250 ms
waiting-presence fade instead of waiting for the next vocal. Explicit seeks,
hidden-page restoration and reduced-motion snapping retain their existing paths.
Desktop overlay vocal selection still uses its independent timeline.

Host validation: all 18 Rust `lyric_follow` tests pass, including short-gap
release, long-wait exit, overlap, seek and tempo cases. The Windows debug DLL
was rebuilt for Flutter tests. Actual PlayerPage widget tests verify that scroll
offset has advanced 100 ms into the outgoing opacity fade while the next row
is still inactive, and that reduced motion snaps both effects. This is host
test evidence; no new Android or Apple device/frame-time proof is claimed.

`cargo test -p baka-ffi lyric_follow --lib`, `rustfmt --check --edition 2024
rust/crates/baka-ffi/src/lyric_follow.rs` (from the repository root for rustfmt)
and `dart analyze test/player_landscape_test.dart` pass. The six Flutter suites
player_landscape, lyric_group_timeline, lyric_group_effect, lyric_scroll_timing,
lyric_interlude_dots and desktop_lyric_interlude pass 86 tests with
`--name "^(?!local listen)"`. The unrestricted run reports three local-home
assertion failures (missing empty-home title, populated-home greeting and artist
placeholder); `--plain-name "local listen"` reproduces all three independently
of the new tests. Both runs reach teardown without completing and were stopped.
Those homepage expectations remain unresolved and are excluded only from the
reported passing run, not changed or marked skipped in source.

## App typography hierarchy with a shared release (2026-10-09)

The accepted mobile presentation overrides PC's equal .618/.3 secondary alpha
and its independently delayed secondary transition. Keep the existing original,
translation and romanization size ratios 1/.8/.7, weights 600/400/400, line
heights, ordering, padding and user font-size range unchanged.

Translation opacity now follows 70% of the original bright-mask ink; romanization
follows 60%. This refers to the original's bright layer, not every unsung glyph:
the existing karaoke dark mask must still distinguish unsung words. Both roles
share the actual original release/attack progress on every frame, including
rapid reversal, pause and resume revisions; there is no new subtitle ticker or
250ms delayed subtitle tail. At a settled dynamic original alpha .2, secondary
alpha is .14/.12 before shared group/background opacity, so the former .2 main
versus .3 secondary inversion is gone. Whole-document plain text keeps its
single group fade and uses the same .7/.6 role ratios inside that group.

Rust baka_lyric_secondary_alpha(primary_alpha, base_alpha, romanization) returns
the bounded relative opacity. Dividing by the base ink alpha first ensures that
semi-transparent palettes are attenuated exactly once. Zero/nonfinite base or
primary values are safe. Flutter LyricSecondaryOpacity applies that factor over
unchanged subtitle ink/styles, preserving text layout caches. The old
LyricSublineOpacity and native delayed-CSS helper remain compatibility/reference
components, but PlayerPage no longer renders through them.

Production C ABI gains this scalar helper (40 symbols); iOS header and Swift
inventory are synchronized. Ordinary Gaussian edge blur, direct lyric seek,
natural follow while browsing, original mask dynamics and layout remain unchanged.
Host tests do not prove wallpaper contrast, Apple compilation or device visuals;
commands/results and pending device gates are recorded in docs/IOS_STATUS.md.


## Ordinary Gaussian edge blur in viewport coordinates (2026-10-09)

The latest user request supersedes the earlier pixel-sampling edge shader.
Remove lyric_edge_blur.frag and its asset registration. Like PC 72864ab's CSS
blur, use the engine's ordinary ImageFilter.blur rather than manual texture
sampling. There is no shader backend gate, shader load, texture-size/DPR
conversion or duplicate lyric tree.

The viewport is a full-sized RenderProxyBox marker. Each main/background row
computes its painted center through getTransformTo(viewport), including scroll,
row spring transforms, background placement and line scale. The unchanged Rust
edgeBlur profile supplies a continuous sigma by logical viewport position:
short top/bottom bands (8% height, bounded 12..48 logical px), max sigma 1.4,
zero in the middle. This is per-row natural Gaussian blur with continuously
varying strength, not a per-pixel shader or fixed three-row cutoff. Buffered
current rows remain sharp like PC. Intro first rows positioned in the middle
are not mistaken for the top of a cropped input texture.

Mobile sliver row repaint boundaries are disabled so each scroll/spring paint
updates position-dependent blur; the existing inner glyph RepaintBoundaries
still cache shaped ink. There is no polling ticker or geometry post-frame
setState. The filter layer uses one local paint offset, and enabling/disabling
invalidates rows across the viewport's retained repaint boundary. High contrast
and manual browsing retain their existing clear-text policy. Wide layouts keep
the prior PC group-distance blur. The viewport alpha fade remains unchanged.

Host regressions cover actual Gaussian pixel contrast at both edges, sharp
middle ink, first-row top padding, real scrolling, nonzero viewport origin,
DPR-independent coordinates, resize, high contrast/disable, retained taps and
transform-only movement. Device rendering/GPU timings still require separate
verification; see docs/IOS_STATUS.md for commands and results. No Rust ABI change.


## Live-scale bright/dark masks (2026-10-09)

Compared with PC BakaMusic 72864ab, dom/lyric-line.ts updateMaskAlphaTargets
and applyAlphaToDom. Rust now calculates the clamped (scale - .97) / .03
factor, the default .2 inactive brightness, gradient bright .2..1 and dark
.2...4, and solid bright=dark. Brightening uses exp(-50*dt), release uses
exp(-7*dt), with PC's .001 snap threshold. Background rows retain their own
.75..1 scale and existing outer .4 opacity.

LyricLineScale drives the native scale spring and both mask alphas on one
retained ticker, publishing exactly the painted scale and ink through a
ValueListenable scope. It keeps spring velocity and alpha during rapid retargets,
then stops after both settle. Resume revisions, reduced motion and disabled
motion settle immediately; paused inactive rows use the PC scale=1 solid target.
PlayerPage uses these masks directly for original lyric ink rather than
multiplying the old independent release color envelope. That existing envelope
still controls word motion and the frozen trailing karaoke position, not the
live-scale brightness. Standalone tile callers without a scale scope keep their
legacy fallback. Whole-document plain lyrics and independent secondary ink
remain unchanged; no extra dimming is added to plain lines.

Production ABI adds baka_lyric_mask_alpha(scale, current, delta, solid, bright).
Negative delta settles; nonfinite scale/current are handled safely. iOS header
and Swift production symbol inventory now contain 39 symbols. Phone boundary
blur, direct click seek and continuous natural follow during browsing are
unchanged. Validation results are recorded in docs/IOS_STATUS.md; host tests and
source comparison are not paired PC/mobile device visual proof. Remaining parity
includes exact anchors/spacing, per-character emphasis and inline roman-word layout.


## Natural follow continues during lyric browsing (2026-10-09)

The latest user request overrides the prior manual-browse freeze. PlayerPage
continues scheduling native spring follow targets and applying natural displacement
while the listener browses. The natural baseline is separate from the displayed
browse offset; a custom Flutter ScrollPosition adds playback deltas without
jumpTo cancelling DragScrollActivity or BallisticScrollActivity. Ballistic setPixels
retains cumulative playback displacement until the activity is replaced. Bounds
protect existing overscroll instead of inventing a copy of playback time.

Retargeting can start from the natural baseline, preserving current spring
velocity. Nonanimated/reduced-motion settlement applies a delta too, not a jump
to the active row. BG/subline animation stays live; manual browsing disables only
the additional per-row follow transform that would cancel a finger's movement.
The shared Rust spring still advances the viewport. Reflow retains the reader's
anchor and rebases natural geometry. The five-second return starts after scroll
activity ends, and a new drag cancels it. Explicit lyric taps keep direct seek.
Edge blur's prior browsing/contrast behavior is unchanged.

Validation: 107 Flutter checks across 24 lyric/service files, including real
Clamping/Bouncing drag and ballistic activity identity, continued inertial ticks,
spring retargeting with retained browsing displacement, nonanimated settlement,
end clamps and production scheduling wiring. Five scoped Dart files analyze
clean; flutter build bundle succeeds. Rust spring formulas/ABI/native libraries
are unchanged. Full PlayerPage real-playback browsing/reflow/hidden-resume,
APK installation, Apple builds and physical-device visual/GPU proof remain
pending; host activity tests are not device proof.


## Viewport-edge gradient blur for phones (2026-10-09)

User clarification supersedes copying PC distance blur on phones: blur belongs
near the top/bottom viewport boundaries, continuously graded, not a fixed
number of lyric rows. The uncommitted three-neighbor proposal was removed.
Each band is 8% of viewport height (12..48 logical px, bounded by half-height
for tiny viewports). Sigma follows symmetric smoothstep from 1.4 logical px at
the edge to zero inward. Ordinary viewports retain a sharp central region.
Phone shortest-side or lyric-pane width below 600 selects this policy; wider
layouts retain existing PC groupBlur. Mobile group ImageFiltered is explicitly
disabled, including during breakpoint changes, to avoid double blur.

Rust exports baka_lyric_edge_blur for band/profile parameters. Flutter owns
shaders/lyric_edge_blur.frag and the single-child viewport filter. A small
Gaussian kernel with explicit bilinear interpolation avoids sampling steps;
GLES texture y inversion is handled. The shader reads the current painted
lyric texture, including row springs, without duplicate widget trees, frame
readback or a new ticker. Manual browsing/high-contrast disables it; the
existing edge-opacity mask is retained independently.

ImageFilter.shader requires Impeller. Unsupported backends or load failures
retain sharp text and existing edge fade, not a fake Skia gradient blur or
wide-distance fallback. This backend limitation stays visible until a validated
alternative exists; do not equate host shader pixels with Impeller device proof.

Validation: 101 Flutter checks in 23 lyric/service files, including shader pixel
contrast and monotonic edge strength, retained child/taps, and disabling old
row filters; 18 Rust lyric_render tests; 34 iOS script tests and 38 production
ABI symbols. Scoped Dart analysis clean. flutter build bundle packages the
compiled fragment asset. ARM64/x86_64 Android libraries rebuilt and both export
baka_lyric_edge_blur. No APK install, Apple build, native Impeller/Vulkan/GLES
visual or GPU frame-time proof. Live-scale masks, precise anchors and inline
roman-word layout remain separate pending work.


## Three-dot intro/interlude waiting row (2026-10-09)

Compared PC 72864ab src/amll-core/lyric-player/dom/interlude-dots.ts,
base/layout.ts, base/index.ts and styles/lyric-player.module.css. Rust now
owns the interval (20ms anticipation, gap at least 4 seconds, next lyric minus
250ms, no trailing wait), breathing/progressive dot alpha, 2s entrance,
750ms scale exit and final 375ms fade. A bounded next-group lookup retains
phase during pause/hidden catch-up; explicit lyric/slider seeks restart it.
The additive interlude-frame ABI leaves the existing follow output intact.

Flutter paints the dots outside group blur/opacity using the shared audio
clock, not another ticker. The next lazy item owns leading space without
adding fake groups: intro leaves the next verse below the dots; interlude
shifts prior rows upward. Raw group measurements remain separate from waiting
space. Default duet direction and alignment settings are respected; a
scale-down fit protects narrow screens/large fonts. Reduced motion disables
breathing while audio-driven countdown alpha remains available.

Validation: 96 Flutter regressions across 22 files, 17 Rust lyric_render tests,
5 Dart files analyze clean, 34 iOS build-script tests and 37 production ABI
symbols. Android ARM64/x86_64 release libraries rebuilt; llvm-nm confirms
interlude_frame/interlude_motion and the previous subline alpha/motion exports
on both architectures. No APK install, Apple build or physical-device visual,
GPU/frame-time proof. Reading PC source is not reference-app runtime evidence.
Remaining: live-scale bright/dark masks, exact anchor spacing and inline
roman-word layout; this does not declare full PC lyric parity.


## Mini cover preview waiting row (2026-10-17)

The portrait and landscape mini lyric previews now receive the existing
`NativeLyricInterlude` from PlayerPage's follow timeline and paint the shared
`LyricInterludeDots` instead of holding a sentence throughout an intro/interlude.
Interval eligibility, breathing, progressive alpha and entrance/exit calculations
remain in Rust; this change adds no dedicated timer, repeating ticker, ABI or
parallel timing logic.
It retains the existing four-second threshold, next-line anticipation and absence
of a trailing wait.

The compact geometry omits the full lyric viewport's width-proportional vertical
padding and scales dots to the mini type size, keeping shared margins inside the
reading window. The preview keeps its document-sized
reading window, so transport controls and artwork do not move between text and
dots. The next vocal owns default duet direction; explicit alignment, large text,
narrow widths and reduced-motion behavior use the existing shared components.
Pause freezes the position-driven dots. Seeking within the same waiting row
updates its native phase without creating duplicate AnimatedSwitcher entries;
replacing the document drops outgoing text/dots immediately. Tapping the waiting
row still opens the full lyrics through the original preview tap target.

The desktop overlay was unchanged by the mini-preview commit; the following
desktop addition records its separate implementation and validation.

Validation on Windows: 93 Flutter tests across mini_lyric_preview,
lyric_interlude_dots, player_landscape, flutter_lyric_rendering,
lyric_secondary_ink, desktop_lyrics and lyric_clock_idle; 22 Rust lyric_render
tests passed with two manual timings ignored. Four changed Dart files analyze
and format cleanly. The new real-PlayerPage fixture covers intro, active verse,
interlude and post-song states in portrait/landscape. Host raster captures in
ignored `build/mini_waiting_qa` were inspected for row placement and bounds;
test-font captures are not device typography, physical-device motion or GPU
performance proof. No Android APK or Apple/device build was performed. Existing
video_download test-helper warnings remain unrelated.


## Desktop overlay waiting row (2026-10-17)

The desktop overlay now displays the same compact, centered three-dot wait for
native-qualified intros/interludes. It uses the configured sung color, the shared
position notifier and LyricInterludeDots, with no dedicated timer, repeating
ticker, new preference, native ABI or application-side timing formula. Pause and
buffering freeze the existing snapshot clock; reduced motion retains the shared
static-scale/countdown-alpha behavior. There is no post-song waiting indicator.

The original NativeLyricTimeline still selects actual concurrent main/duet/BG
vocals and measures the document's largest stack. A separate follow handle is
created/reset with the document and released on disposal, supplying only the
existing Rust waiting interval; it is queried only when no actual voice is
active. This avoids changing desktop voice selection to buffered follow groups
or hiding an overlapping/background voice behind the wait. The waiting row
occupies the already-reserved lyric area in compact and expanded modes, so
entering/leaving a wait does not resize the native window. Tap-to-expand, playback
buttons, drag handling, lock/persistence, color presets and empty-document status
remain owned by their existing paths.

Validation on Windows: 75 Flutter tests passed across all
`test/desktop_lyric*test.dart` files plus mini_lyric_preview,
lyric_interlude_dots, lyric_clock_idle and lyric_offset. Seven new overlay tests
send real platform-channel document/settings/snapshot messages and cover intro,
interlude, next-line anticipation, no trailing wait, pause/resume, periodic phase
retention, seeks/offsets, document replacement/empty state, active overlapping
vocals, short gaps, color/word-mode edits, expanded controls/drag, unchanged resize
count, and narrow scaled text at minimum/maximum font size. The existing 22 Rust
lyric_render tests pass (two manual timings ignored); changed Dart files analyze
and format cleanly. These are host/service/widget checks, not Android floating
window/device motion, Apple build or GPU/performance evidence; no APK install or
physical-device validation was performed.


## Delayed subline and background alpha (2026-10-09)

PC 72864ab dom/lyric-line.ts setTransform and styles/lyric-player.module.css
set dynamic sublines to 0.618/0.3, plain sublines to 0.5, with 250ms delay and
200ms CSS ease; background rows use a separate 0.4 alpha. Rust exports
baka_lyric_line_alpha and baka_lyric_subline_motion for targets, delayed cubic
Bezier interpolation and velocity. Flutter retains content, scopes opacity once
per layer, freezes subline changes while manually browsing and settles on resume
or reduced motion. Timed standalone romanization keeps its timing/motion data,
but uses uniform ink like PC's standalone romanization text; inline roman-word
layout is not declared complete. Main-line release and grouped geometry are
unchanged. Rapid reversal starts from the rendered value with a fresh delay;
exact browser CSS reversing-shortening behavior has not been runtime verified.

Host validation: 90 Flutter tests, 14 Rust lyric_render tests, eight Dart files
analyze clean, 34 iOS script tests and 35 production ABI symbols. Android export
verification follows in the separately requested interlude-dot change. No Apple
build, APK installation or physical-device visual/frame-time proof is claimed.
The formerly pending three-dot row is implemented above; live-scale bright/dark
masks and exact anchor spacing remain. Source comparison is not PC runtime evidence.


## Group opacity and plain lyric ink (2026-10-09)

Reference: BakaMusic checkout 72864ab, src/amll-core/lyric-player/base/index.ts
setLyricLines document-wide isNonDynamic classification, base/layout.ts
computeGroupPresentation, dom/lyric-line.ts rebuildElement/setTransform and
styles/lyric-player.module.css. This is source parity, not a PC runtime capture.

Rust baka_lyric_non_dynamic classifies the entire parsed document: any original
line with more than one word makes it dynamic, including background lines.
Zero/one-word rows in a mixed document must not switch the whole player to plain
mode. Flutter sends counts once while loading the grouped timeline, reusing the
mapping scratch allocation before grouping overwrites it; disposal/empty input
reset the mode. The scan is bounded to 20,000 rows and runs allocation-free.

Rust baka_lyric_group_opacity returns 0.85 for buffered groups, otherwise 0.2
for a plain document and 1.0 for a dynamic document. These are the PC defaults
with hidePassedLines disabled. Flutter animates the group opacity for 400ms with
CSS ease independently from blur. Updating either property does not restart the
other; rapid reversals retain the rendered value. Hidden restoration and reduced
motion settle both controllers, including unchanged targets, without replacing
row state or disabling direct-click seeking.

Plain documents render full-strength main ink and half-strength translation/
romanization ink, then multiply by the group opacity exactly once. Thus inactive
plain main ink is 0.2 (not 0.2 times the old palette normal alpha), while buffered
main ink is 0.85. One-word timing and romanization timing do not accidentally
activate karaoke in a plain document. The old one-second per-word release ticker
is stopped for plain rows, because the group transition owns their fade. Dynamic
rows retain their existing karaoke and release pipeline; their group opacity is
now aligned, but their internal mask alpha is not declared fully aligned.

Validation: 87 Flutter tests across 20 lyric/service files, Rust lyric_render
13 tests, seven scoped Dart files analyze clean, 34 Python iOS build tests and
33 production FFI symbols. Apple header/Swift smoke inventories include both new
exports. Android build/export status is recorded in IOS_STATUS.md; no APK install,
Apple build, physical-device rendering or GPU/frame-time proof is claimed.

Remaining: dynamic bright/dark masks coupled to live row scale, dynamic subline
0.618/0.3 targets with the PC 250ms delay/200ms transition, background-line alpha,
interlude dots and exact anchor spacing. Plain document composition and group
opacity are implemented, not a claim of complete PC lyric-page parity.

## Group blur parity (2026-10-09)

Reference: BakaMusic checkout 72864ab, src/amll-core/lyric-player/base/layout.ts
computeGroupPresentation/computeLineBlur, dom/lyric-group.ts renderStyles and
styles/lyric-player.module.css; MusicDetail/widgets/Lyric enables blur.
Source inspection is not a PC runtime capture.

Rust baka_lyric_group_blur calculates distance using group indexes, never the
original background-row indexes. Buffered groups and the range between the
anchor and latest buffered group stay sharp. Before the anchor distance is
measured from the anchor; after it, from max(anchor, latest). Compact windows
(width <= 1024 logical pixels) have a one-group sharp radius and multiply blur
by 0.8; wide windows use two groups. Beyond that radius the PC formula is
0.65 + distance * 0.85, capped at sigma 5 by the DOM rendering rule.
Manual browsing clears blur; auto-follow restores it. Flutter applies one
ImageFiltered around the whole group (main/translation/romanization/background),
not a backdrop filter or a geometry-changing effect. The zero-sigma filter is
disabled. CSS ease is mirrored by Cubic(0.25, 0.1, 0.25, 1) over 400ms;
interruption starts at the current rendered sigma. Hidden restoration and reduced
motion snap and stop the ticker even when the target did not change, preserving
child state and direct-click seeking. No additional opacity is multiplied into
the existing palette/release pipeline in this change.

Validation: 83 Flutter tests across 20 lyric/service files; Rust lyric_render
12 tests; scoped Dart analyze clean; Python iOS build tests 34, production FFI
inventory 31. Apple headers and Swift link smoke inventory include the new
symbol. Android build/export validation and device limitations are recorded in
IOS_STATUS.md. No APK installation or device/Apple rendering proof this turn.

At the blur commit, pending work included group opacity/plain ink (now
implemented above), dynamic brightness composition, interlude dots, exact
anchor spacing and word/subline compositing.
These require a coordinated color pipeline rather than stacking another alpha
on already dimmed Flutter ink. Group blur is implemented, not GPU/frame-time
verified on a physical device.

## Line scale and continuous background geometry (2026-10-09)

Reference remains BakaMusic checkout 72864ab: base/group.ts, base/index.ts
scaleSpringParams/scaleForBGSpringParams, dom/lyric-group.ts renderStyles,
styles/lyric-player.module.css and utils/spring.ts. Source inspection does not
constitute running the PC reference.

Rust now supplies whole-row scale targets and springs through
baka_lyric_line_scale(time, start, velocity, active, playing, background, kind).
Kind 0 returns scale, kind 1 velocity and kind 2 target. Inactive playing main
rows target 0.97 with mass 2, stiffness 100, damping 25; background inner rows
target 0.75 with mass 1, stiffness 50, damping 20. Active or paused rows target
1.0. The PC soft-critical/underdamped solver is shared with Y motion, without
changing its default parameters. Flutter scales retained ink around the shared
left/center/right pivot, preserving velocity on interruption and snapping on
hidden restoration, manual mode or reduced motion. Background inner scaling
is separate from its existing 0.8..1 wrapper scale.

One retained slide spring drives both wrapper paint and before-background
occupied height, using Rust's clamped progress. Before rows enter/leave with
continuous negative-margin-equivalent geometry; after rows reserve height only
while active, as on PC. Pause moves the wrapper to zero, including before-row
space, but inactive background opacity and tap exclusion remain unchanged.
The wrapper now uses the main duet/display alignment for its transform origin.

Variable item extents remain enabled: frame-time geometry reports update the
measured prefix cache before lazy layout, and LyricGeometryRevision coalesces
build-time changes safely. Only the lyric list is invalidated, not the whole
player page. Cached before-height is separate from instant after-height;
reported membership is captured so a clock/ticker handover cannot misclassify
an old after-height as a new before-height. Unmounted groups clear their
transient geometry. Measurement corrections no longer wait an additional
16 ms debounce, which could starve updates at higher frame rates.

Host validation: cargo test -p baka-ffi lyric_render --lib passes 11 tests,
lyric_motion_tests passes 3 tests and
the Windows DLL rebuild succeeds. The 19-file Flutter regression suite passes
80 tests, including native scale/velocity, light/dark geometry, pause/reflow,
rapid reversal, hidden restoration, 8/16 ms simulated frame updates and a
200-group direct jump to group 150 with fewer than 20 built rows. These are
host widgets, not physical-device performance evidence. Targeted analysis,
Apple ABI generation and Android build outcomes are recorded in IOS_STATUS.md.
The Apple inventory adds this one symbol, bringing the production total to 30.

At the scale/geometry commit, remaining parity (blur now implemented above):
viewport opacity, interlude dots, exact anchor
spacing, scale-driven bright/dark mask compositing and subline alpha. Multiple
background rows remain an intentional extension of PC's single background slot.
No APK install, physical Android, Apple build or frame-time profiling is claimed.



## Grouped follow timeline and tempo springs (2026-10-09)

Reference: local BakaMusic checkout 72864ab, src/amll-core/lyric-player/
base/timeline.ts, base/layout.ts, base/group.ts, dom/index.ts and
dom/lyric-group.ts. This is a source comparison, not a PC runtime capture.

PlayerPage uses the new NativeLyricFollowTimeline. Bluetooth metadata and the
desktop overlay retain NativeLyricTimeline and its previous gap/intro semantics.
Rust now owns persistent main/background groups, hot/buffered membership,
seek/gap anchors and tempo-dependent Y spring parameters. Ended overlaps stay
buffered until another hot group arrives or the whole buffer ends; only main
rows create scroll anchors. First-word timing places a background before/after
its main, and plain main-line durations ignore background entries. Missing ends
use the next distinct main timestamp, with bounded sorted lookup for duplicate
start times. Unlike PC's single background slot, multiple background members
are deliberately retained rather than discarded.

Normal transitions use stiffness 170..220 from a clamped 100..800 ms interval,
and damping sqrt(stiffness)*2.2; seeking/interludes use 90/15, mass 0.9.
Parameters change on seeks, anchor/interlude changes, not every ticker frame.
Interlude checks inspect the neighboring groups with PC's 20 ms lead and 250 ms
end trim. Position/velocity use PC's underdamped and soft-critical solvers.
Global and per-group Flutter springs preserve velocity when retargeted.

Flutter renders a retained group stack, reserves background height only while
buffered, inherits main duet alignment and disables inactive background taps.
Background wrappers slide +/-80 percent, scale 0.8..1 and fade over 300 ms ease;
pause, reduced motion and hidden-page restoration settle the appropriate state.
Original row indices still drive direct lyric seeking, with no floating play
button. Seek completion explicitly clears old buffered membership.

FFI ownership: follow_new consumes count*4 finite doubles (start/end seconds,
background flag, first-word start) and writes count*2 signed mapping entries
(main original row index, before/main/after = -1/0/1). Counts are 1..20,000.
The opaque handle is single-owner and not concurrently callable. follow_frame
requires count bytes for flags (buffered bit 0, hot bit 1) and three doubles
(group anchor, stiffness, damping); it returns the original main row index.
follow_free releases once; Dart frees its separate buffers and tolerates repeated
dispose. Creation/release are non-leaf calls; frames allocate no native buffers.
Apple production ABI inventory and link smoke symbols are regenerated together.

Host validation: 73 Flutter tests pass across grouped timeline/layout, native
math, fast releases, scrolling, rendering, paging, idle clock, offset, settings,
Bluetooth publication and desktop lyric motion/service; targeted flutter analyze
has no issues. scripts/test_ios_build.py
passes 34 tests and ios_ffi.py check validates 29 production symbols (the
regenerated inventory also removes an obsolete, unreferenced WebDAV symbol).
cargo test -p baka-ffi lyric_render --lib passes 10 tests, including the
20,000-row grouping boundary; lyric_motion_tests passes 3 tests. The Windows
host DLL rebuild succeeds. scripts/build-plugin-android.ps1 rebuilds both
ARM64 and x86_64 release libraries; llvm-nm confirms all five new exports in
each copied JNI library. No APK rebuild/install or device run is claimed.

At this grouped-follow checkpoint (scale and before-height are superseded by
the implementation above), remaining parity included inner 97%/75% scaling,
PC blur/viewport opacity, interlude dots, before-background continuously animated
margin/height, precise anchor spacing and word/subline compositing remain open.
Group footprints currently switch on membership; wrapper paint motion is
animated. No physical Android or Apple visual/frame-time proof is claimed;
Apple builds and free-account signing/renewal limitations remain open.


## Previous-line release correction (2026-10-09)

The earlier scrolling fix did not align previous-line dimming. BakaMusic
checkout 72864ab, src/amll-core/lyric-player/dom/lyric-line.ts,
applyAlphaToDom uses RELEASE_SPEED=7.0 with 1-exp(-speed*dt). The Flutter
presentation was instead retaining a one-second smoothstep envelope: at
100 ms it retained 97.2% of the highlight difference. Rust motion kind 2 now
uses the equivalent exponential exp(-7*t) over the one-second release window:
49.7% at 100 ms, 12.2% at 300 ms and 3.0% at 500 ms, settling to zero at
one second when the remaining difference is below 0.001. Flutter still owns
painting and the release ticker; no application timing math moves into Dart.

Active overlapping lines remain active according to the native timeline;
starting another vocal line does not forcibly extinguish an ongoing duet or
background vocal. Reactivation, reduced-motion and hidden-page restoration
retain their existing behavior. This aligns the release envelope, not PC DOM
mask/scale/subline compositing or full buffered-group timeline parity.

Validation in this commit: cargo test -p baka-ffi lyric_motion_tests --lib
passes 3 tests; the native host library rebuild succeeds; 41 Flutter regressions
pass across presentation, native math, rendering, scrolling, paging, offset,
clock idle and viewport tests; targeted flutter analyze reports no issues.
The new rapid-line regression first failed against the previous host library
with activity=0.972 at 100 ms, then passed with activity=0.496585 after rebuilding.
No Android package rebuild or physical-device visual validation is claimed.

## Scroll scheduling correction (2026-10-09)

Compared against BakaMusic checkout 72864ab, src/amll-core/lyric-player/base/timeline.ts and
base/layout.ts: playback timeline selection remains in Rust; Flutter schedules
alignment after the current layout rather than waiting an additional 16 ms.
Measured row-height corrections now retarget the live Rust-backed spring with
its current velocity instead of force-settling it. Identical measurements do
not restart the spring or downstream staggered row animations. Explicit initial
placement, reflow, hidden-page restoration and reduced motion still settle.
Newly mounted lazy rows subscribe to the existing target instead of waiting for
another line change. Queued frame callbacks are invalidated on hide, track change,
seek and disposal.
This addresses interrupted scrolling, not full AMLL timeline/group parity or
physical-device frame-rate proof.

Validation in this commit: targeted flutter analyze passes; flutter test passes
40 tests across lyric_scroll_timing, lyric_line_seek_wiring, native_lyric_math,
lyric_presentation, lyric_viewport, lyric_pager_regression, lyric_offset,
lyric_clock_idle and flutter_lyric_rendering. The new motion tests inspect live
intermediate offsets, velocity continuity, delayed rows and explicit settling.
These are host regressions, not physical-device or reference-app visual evidence.

## Superseding decision: Flutter rendering (2026-09-10)

Follow-up: restored the Flutter DPR-aware text texture cache for fractional
word lift and scale, following MusicFree's retained-text transform approach
(`feed228`, `d74f55f`). TextPainter rasterizes once per layout/DPR; animation
draws the cached Flutter image with bilinear filtering. Ruby uses the same
cache path. Layout disposal releases images. Rust timing remains unchanged.

The user stopped the pure Rust renderer migration. Production main-player and
desktop lyrics now use `flutter_lyric_text.dart`: Flutter TextPainter performs
shaping, fallback, wrapping and measurement; Canvas draws timed highlights,
lift, emphasis/glow and ruby. Existing paging, scrolling and release widgets
remain in use. Rust still owns acquisition, decryption, parsing, Baka repairs,
vocal rules, timeline selection, glyph timing plans and numerical motion.

Android no longer registers NativeLyricsPlugin in either engine. Default
baka-ffi builds exclude lyric_surface/lyric_document and their cosmic-text,
jni and unicode-script dependencies. Historical native rendering sources and
tests are archived for reference; tests under tool/archived_native_lyrics need
an explicitly built `--features native-lyric-renderer` library and are not
production acceptance tests. Do not enable this feature in release builds.

This restores the Flutter rendering boundary, not a byte-for-byte recovery of
an earlier checkout (the workspace has no tracked application baseline).
Exact AMLL per-character choreography and ruby spanning multiple visual rows
remain visual parity work. No physical-device frame-rate/power claim is made.
The sections below are historical migration notes, not the current target.

User requirement: prioritize native Rust for all requested features.

Latest rendering boundary (2026-09-10): production main/desktop lyric text is
shaped, rasterized and composited in Rust. Flutter retains viewport positioning,
scroll/gesture integration, accessibility semantics and presentation of native
textures. See "Native text surfaces" below; older sections describe prior stages.

## Retained viewport compositor and first-frame fix (2026-09-10)

### UI-thread contention follow-up

The retained viewport initially regressed interactive performance: synchronous
FFI display-list submission waited on the same scene/row mutexes held during
CPU composition and Android buffer posting. Submission now uses `try_lock` and
returns busy (2) without mutating the last complete frame. Flutter retries the
latest state next vsync rather than blocking gestures or accumulating old frames.
Integer translations use direct premultiplied integer blending instead of the
generic per-pixel inverse-affine/four-sample path. Fractional transforms retain
the existing bilinear path and pixel regressions.

Twelve Rust surface tests pass, including a held-lock nonblocking regression.
Device frame-time improvement remains to be measured; this is not a 60fps claim.
`lyric_document.rs` / `native_lyric_document.dart` are work-in-progress state-machine
infrastructure, not yet connected to the production main/desktop document paths.
Do not label native layout, release state or scheduling migration complete.

Production main and desktop lyrics now use **one retained texture per viewport**,
not one per original/translation/romanization row. `NativeLyricViewport` retains
its scene ID and Android texture across line changes, role insertion/removal,
song loading and viewport resizing. Standalone native-text previews/tests retain
the row presentation path outside a viewport scope.

- Flutter samples visible row affine transforms and ancestor clips after layout,
  including rows below repaint boundaries. Existing scrolling, gestures,
  semantics, release and spring widgets remain intact. Packed scalar display
  lists cross FFI; no bitmap data crosses the Android Dart channel.
- Rust validates and atomically replaces the whole display list, retains row
  scenes with Arc ownership, rasterizes and composites all rows before a single
  buffer post. Premultiplied source-over, fractional sampling and clip coverage
  are native. Superseded widget disposal cannot invalidate submitted row scenes.
  The viewport pixel buffer is reused; resize retains the surface/scene handles.
- The initial device run exposed a real regression: staging opacity **0.001**
  becomes alpha **0** in Flutter's `Color.getAlphaFromOpacity`; `RenderOpacity`
  then skips painting and the first-consumed fence waits forever. This was not
  missing lyric input. The shared warmup constant is now **1/255**, with a
  quantization regression test. Both engines now acknowledge first consumption.
- Host validation: 11 native surface tests (including 128 row/size changes,
  retained/disposed handles, rejected transactions, fractional clipping and
  affine/premultiplied composition); 34 focused Flutter regressions plus the new
  warmup quantization case. Viewport widget tests cover stable IDs, one image,
  role replacement, retained pixels during decode, idle deduplication, scroll
  clipping and half-pixel transforms under repaint boundaries.
- Device evidence: MuMu Android/Vulkan `127.0.0.1:5559`, 1440x2560. The corrected
  26.013s stress recording has 614 frames and switches lines every 500ms in both
  engines. Logs show exactly one texture created in each engine and first-frame
  consumption in both, with no texture replacement/disposal during the run.
  `artifacts/native-viewport-fixed.png` shows both windows displaying text;
  `native-viewport-fixed.mp4` and `.log` retain evidence. FFmpeg blackframe found
  no frames with >=1% near-black pixels in crop 1440:2000:0:200 at threshold 24.
  This detector does not prove absence of tiny artifacts or establish 60fps.
- The stress target is `tool/native_lyric_viewport_stress.dart`, not the application
  entrypoint. Final application builds must use `lib/main.dart`.

Remaining full-migration work: native ownership of viewport/group layout and
animation state, native frame scheduling and viewport fades, GPU composition,
OEM font configuration parity and physical-device frame/power profiling. This
change completes the retained-surface/pixel-composition boundary, not all AMLL
behavior or a wholly Rust-owned viewport engine.

## Follow-up rendering regressions (2026-09-10)

- Android now distinguishes producer submission from Flutter consumer readiness.
  Replacement textures enter a low-opacity staging layer until their first
  `onFrameConsumed` callback; only then does Dart publish them and retire the
  previous texture. Same-size line changes reuse the existing texture ID.
  This closes the publish-before-acquire race left by the previous priming fix.
- Overlay bootstrap uses zero window alpha until its measured bounds are
  acknowledged and a subsequent Flutter frame completes, rather than exposing
  the default 150dp window while content layout is arriving.
- Main translation active alpha is 0.618 of the primary highlight, following
  `BakaMusic/src/amll-core/lyric-player/dom/lyric-line.ts` gradient subOpacity.
  Existing native release timing is retained; desktop custom colors are unchanged.
- TextStyle family now crosses the native ABI and participates in scene identity.
  cosmic-text 0.14 has an empty Android platform fallback list: explicit Noto Sans
  CJK fallback now prevents directory-order selection of unrelated serif fonts.
  This uses zh-CN Han preference and Japanese kana preference; OEM fonts.xml and
  user-installed/custom asset fonts are not yet mirrored comprehensively.
- Host checks: eight native surface tests and 21 focused Flutter tests passed;
  analysis of the three changed Dart production files reported no issues.
  Both Android ABIs and the debug APK also built successfully. The desktop
  interaction test now locates NativePlainLyric rather than the retired Text widget.
  Consumer-fence behavior and opening geometry still require Android device
  stress recordings. Do not treat host pixel tests as proof of zero device flashes.
- Whole-viewport surfaces remain the long-term architecture: one retained surface
  per main/desktop viewport avoids per-row surface creation during layout changes.
  This patch does not claim that migration or physical-device visual parity.

## Glow and texture replacement regression (2026-09-10)

- Restored the missing native emphasis glow. Duration-dependent blurred glyph
  masks share the bounded font cache; Rust composites them behind the ink and
  releases them with activity. This retains the existing native emphasis
  envelope; exact desktop per-character choreography remains open.
- Android primes each external texture with native pixels before returning its
  ID. Flutter retains the previous presentation until its replacement is ready,
  rejects superseded generations and retires old resources after frame submission.
  The host RGBA path likewise retains its previous image during asynchronous decode.
- Eight native surface tests and thirteen focused Flutter tests passed, including
  visible glow/released alpha and rapid scene replacement. Both Android ABIs and
  the production debug APK were rebuilt; installed with data retained on
  `127.0.0.1:5559` (MuMu, Android 15, x86_64).
- `artifacts/lyrics-5559-switch-after.mp4` captures six next/previous commands with
  both main and overlay lyrics visible. All 639 frames (19.90 seconds) passed
  FFmpeg blackframe detection at 1% area / luma threshold 32. Native/Flutter error
  logs were empty; the overlay also remained visible on Home. This evidence does
  not exclude smaller artifacts or establish physical-device GPU/power performance.
- Remaining native migration: viewport/group layout, animation state ownership,
  frame scheduling, viewport fade, and optional GPU/Windows texture backends.
  Flutter still drives row transforms and release state; this is not a completed
  whole-viewport migration.

Reference behavior: ../BakaMusic/src/renderer/utils/lyric-parser.ts and
../BakaMusic/src/amll-core; cover/lyric paging: ../XianYu-Music-Mobile.

Checklist:
- [x] Horizontal paging and retained lyric scroll state
- [x] QQ end-to-end lyric acquisition verified against a live song
- [x] Native QQ custom DES / bounded zlib, desktop golden vectors and live QQ verification
- [x] Native LRC/QRC/YRC/A2 core with repeat timestamps, offsets and mixed physical lines
- [ ] Full native format parity (TTML/KRC/ESLyric/LYL/LYS/LQE and Baka repairs)
- [ ] Native Baka translation and romanization repair
- [ ] Native Baka duet and background-vocal rules
- [x] Native lyric timeline / overlapping vocals, allocation-free UI-isolate FFI
- [ ] Full emphasis, ruby and spring rendering parity

Do not silently remove desktop handling while replacing the implementation.

## Current routing

Rust decrypts and parses all lyric fields. The production host no longer loads
the desktop JS bundle. The vendored bundle remains a development-only oracle
for `scripts/gen-lyric-parity.cjs`. `parserBackend` / `decryptBackend` report
`rust`. Parser errors are surfaced instead of silently rendering raw syntax.

Implemented native formats: LRC, QRC, YRC, A2, KRC text, ESLyric, LYL, LYS,
LQE and TTML (including inline/sidecar secondary fields, ruby, background vocals).
Implemented rules: timestamp merging, anchored secondary alignment, repeated
romanization inheritance, recognized singer markers, bounded cross-line and
inline parenthetical duet splitting, and conservative unlabeled dialogue turns.
The original differential corpus contains 15 cases. The additional direct-PC
corpus captured on 2026-09-10 contains 48 cases; neither proves exhaustive parity.

Rendering now includes ruby timing, word-timed romanization, native ease-out
lift and emphasis envelope, and velocity-preserving native Rust springs using
AMLL's Y parameters. Rows now have independent springs with 50 ms stagger and
1.05 delay falloff after the anchor; manual gestures cancel visual offsets.
Romanization appears above the original and translation below it. Completed
lines retain their karaoke painter, freeze their word masks and immediately
release highlight using the desktop `applyAlphaToDom` exponential speed of 7
evaluated in Rust. Highlight shadows and emphasis also release to zero. This
replaces the incorrect 100 ms hold copied from the outer CSS opacity transition.
The painter now uses disjoint dim/bright regions and a single coverage mask for
partial glyph gradients. Previously, moving tail words painted bright over dim;
even equal inactive colors accumulated alpha, and frozen masks kept that brighter
tail indefinitely. Pixel regressions cover both partial and completed frozen
tails, requiring their released opacity to match settled glyphs within 1%.
Full per-glyph emphasis and desktop group-level background-vocal spring layout
remain different. Ruby wrapping/RTL and TTML
metadata variants need broader visual and differential verification.

Pending UI scope from the original request: retain the XianYu horizontal
cover/lyric pages; remove return-to-top animation on revisiting lyrics; port
AMLL word lift/emphasis, spring scrolling and active-line timing without
sacrificing frame pacing. Exact visual parity is not claimed by basic tests.

Presentation regression tests cover secondary-text order, retained karaoke
elements at line end, fade timing, reactivation, native spring initial velocity,
stagger timing and manual-scroll cancellation. Device frame pacing and complex
duet/ruby visual parity still need verification.

## Download lyric export repair (2026-09-09)

Root cause: `combineDownloadedLyrics` persisted the plugin `rawLrc` field and
appended a translation block. It never serialized the decoded/parsed word model.
The raw field is not an export format, even when QRC decryption succeeds.

Reference inspected: BakaMusic `src/common/download-postprocess.ts`, renderer
`core/downloader/postprocess.ts`, worker `downloader.ts`, and plugin-manager
`main/lyric-decrypt.ts`.

Implemented:
- Native serializer in `lyric_native/export.rs`, attached as `downloadLrc` by
  the existing native parse callback. JS only transports the returned object.
- Default order matches desktop: romanization, original, translation, interleaved
  per line. Original and romanization word clocks use `<mm:ss.mmm>` plus a final
  end marker. Line-only sources stay valid ordinary LRC; no invented word clocks.
- Both sidecar and embedded tags consume the same prepared string. Missing native
  export results raise a warning rather than persisting raw provider data.
- Native serializer also supports custom/deduplicated order, line-only output,
  plain text, blank timestamp delimiters and ti/ar/al/by metadata.
- Intentional correctness differences from desktop: rounding carries across
  seconds/minutes; source offset is not re-emitted after native timestamps have
  already absorbed it; untimed prefix/tail text is preserved.
- Acquisition timeout is 20 seconds. Disabled metadata plus disabled sidecar
  skips lyric fetching. Failed decoding leaves an existing sidecar untouched;
  failed file writes no longer report a successful sidecar path.

Verification: native format/export unit tests, desktop DES encrypted golden
vectors through the plugin boundary, TTML/translation-only integration cases,
existing native rich-format differential corpus, FFI acquisition tests, and a
Flutter real-DLL test that writes encrypted QRC as an enhanced UTF-8 sidecar.

Remaining scope (not claimed complete): desktop export order/word-level/plain-text
selectors are implemented in the Rust serializer but not exposed as new Flutter
settings; no full AMLL format/render parity claim beyond the existing corpus.
Standard enhanced LRC retains vocal text/timing but has no standardized encoding
for TTML ruby, singer identity or background-vocal layout flags. Old downloaded
files are not rewritten automatically; download again to regenerate them.
Embedded-tag bytes and Android on-device downloads still need device verification.

## Direct PC comparison and native rendering calculations (2026-09-10)

Reference: `D:/Github/Music/BakaMusic/src/renderer/utils/lyric-parser.ts`.
Reference file SHA-256:
`315DAAD7A255131DB3DBC7D77C663ACA4409660D84569AB23FDF3D517BB652F6`.
Reference repository HEAD: `1a3823bd4004d3e83dc0293b0f6153e1dd58ce85`.
The working file is the oracle, not an assumption that HEAD contains it.

`scripts/capture-desktop-lyrics.cjs` runs the actual PC parser under its own
installed dependencies, capturing inputs from its format/duet suites. It adds
the supplied QQ song's flattened local LRC and its independently fetched,
natively decrypted original/translation/romanization fields. Results live in
`rust/crates/baka-plugin-host/tests/desktop_lyric_parity.json`.

Native behavior added or corrected:

- PC script statistics, English/pinyin/romaji classification, complete credit
  label matching, parallel primary selection and secondary classification.
- Timestamp comment filtering (`//`), short blank-line handling versus >=4s
  interludes, embedded Netease JSON text and regular alternating bilingual rows.
- Credit-safe 300ms direct matching, duration-bounded initial anchor search and
  bidirectional sequential secondary repair; speaker labels stripped from fields.
- Artist aliases, standalone/parallel speaker markers, repeated audience roles,
  cross-line parentheses, word-preserving vocal splitting and secondary trimming.
- Repeated English chorus translation repair, TTML word-mode detection, sidecar
  romanization and blank-paragraph alignment, whitespace and split-word timing.
- Main-page translation follows the active color and native release envelope.
  Empty native results are authoritative; the old Dart parser is no longer a
  fallback in the production player.

QQ `579704844` / `0016bZbj0QvC1C` has the first romanization at 1.039s and
the corresponding original at 1.333s. The online PC pipeline receives separate
fields and correctly skips the composer credit. The new native merge does the
same. The provided flattened LRC requires an additional import repair: a sole
untimed romaji row colliding with a credit is attached to a word-timed Japanese
row within 300ms only when a following vocal establishes the embedded-romaji
pattern. `parse_desktop` retains the literal PC oracle behavior for comparison;
production `parse` applies this narrowly guarded repair afterwards. No files in
the PC repository or the user's original LRC are modified.

Rendering computation now uses Rust for Unicode grapheme segmentation, UTF-16
word matching, glyph timings, per-word animation state/lift/scale, RTL/wrapped
glyph coverage and feather-mask boundaries. Shaped box geometry is registered
once; two allocation-free native calls update reusable buffers per painted row.
Ruby selection boxes are cached rather than remeasured every frame. Flutter
still owns `TextPainter` font shaping, raster textures, Canvas submission,
viewport layout and gestures. This is **not** a complete Rust GPU renderer.

Validation compares line text, translation/romanization, vocal flags, line clocks
and real word/romanization-word text and clocks. It also checks the QQ online and
flattened-input first-line assignment. Existing plugin/decryption/export tests,
native glyph/mask tests and Flutter fade/texture/pixel/paging tests remain gates.

Still open: complete AMLL group-level visual behavior and emphasis curves,
full font shaping/GPU rendering in Rust, exhaustive TTML metadata/timing variants,
and Android device frame-time profiling. No universal 1:1 parser or full native
rendering completion claim is made from the regression corpus alone.

## Native text surfaces (2026-09-10)

`baka-ffi/src/lyric_surface.rs` now owns the production text renderer:

- cosmic-text/rustybuzz shaping, platform font fallback, bidirectional runs,
  word/glyph wrapping, line metrics and aligned placement.
- Swash glyph rasterization with a shared bounded glyph cache. Live scenes retain
  their glyph coverage; changing time, color or activity does not reshape text.
- Premultiplied RGBA composition, grapheme/ligature coverage, RTL feathered
  highlighting, word lift/scale, bilinear subpixel movement and timed ruby.
- Original, romanization and translation use the same renderer and metrics in
  the main player and the independent desktop-lyrics engine. Role sizes remain
  1.0 / 0.7 / 0.8; the active translation retains the same highlight release.
- The old production `TextPainter`/Canvas karaoke implementation is removed.
  Plain lyric roles also use native pixels. Layout-only measurement does not
  allocate pixel buffers or rasterize glyphs.

Android `NativeLyricsPlugin` registers in both engines. It only owns Flutter
texture/Surface lifetimes and schedules native drawing on an executor. Each
texture retains at most one pending frame, and Rust writes directly to an
`ANativeWindow`. No pixel buffer crosses the Dart channel.
Flutter frame-consumption callbacks prevent offscreen textures from filling
their producer queues. Texture release abandons the consumer before engine
detachment so outstanding native acquisitions can finish. Integer scene IDs and
retained references make stale frames/disposal safe across engines. Frame buffers
and word-motion arrays are reused. The main-isolate bridge submits scalar frame
parameters and lays out a Texture with semantics; static frames are deduplicated.

Host preview/tests use the same Rust renderer with caller-owned RGBA buffers;
Flutter uploads the finished pixels to an image. This host preview path is not a
Windows native texture plugin. Android uses cached **CPU** composition followed by
native texture presentation, not a Rust GPU text renderer. No claim of optimal
device performance or identical browser font pixels is made without profiling.
AMLL group-level choreography and exhaustive format/visual parity remain separate
from moving text drawing into Rust.

Verification includes native Unicode/paragraph/RTL/ruby/seek/zero-duration and
handle/buffer tests; Flutter real-DLL coverage checks wrapping, subpixel lift at
DPR 1 and 3, exact released alpha, translation highlighting and scroll/pager
regressions. `tool/native_lyric_preview.dart` is a device-only smoke entrypoint,
not the application entrypoint. Android API 29 emulator captures in
`artifacts/native-lyrics-{start,moving,end,resume,narrow}.png` demonstrate native
glyphs, progressive RTL/LTR fill, ruby and wrapping at 1080x2220 and 720x1280.
The completed and resumed captures are byte-identical. The SwiftShader emulator
logs an unrelated Flutter Impeller gradient shader warning; native surfaces
remain visible. Physical-device GPU/power/frame-time profiling remains open.

The regression run passed 29 Flutter tests, 14 Rust lyric-related tests
(including six native-surface cases), and the 48-case desktop parser corpus
plus the QQ first-romanization regression. ARM64 and x86_64 JNI/FFI exports build.
`native-lyrics-overlay.png` and `native-lyrics-overlay-home.png` also verify both
engines drawing together, the overlay surviving Home, and repeated overlay-engine
destruction/recreation without native surface errors. The smoke target's refresh
button toggles text surfaces; holding it toggles the desktop window (requires
Android overlay permission). This target is not included as the app's startup UI.

A final wide-viewport check adds a seventh native-surface regression: emphasis
must leave the texture edges transparent at 1200 logical pixels. Texture padding
now includes word-scale expansion as well as vertical lift; the affected Flutter
pixel/centering tests were rerun after this change.

## Romanization progressive ink restoration (2026-10-09)

Word-timed romanization now sweeps between 55% unsung and 85% sung alpha of the
primary palette color. The existing secondary-opacity wrapper applies only the
shared primary-line fade for timed romanization, without multiplying by the
untimed role's 60% again. Untimed/static romanization remains at 60%, translation
at 70%, and primary ink is unchanged. Palette hue and base alpha are preserved.

The independent Rust-supplied romanization word timeline still drives Flutter's
karaoke mask, lift and sustain halo, with the shared release-position freeze.
Reduced motion disables emphasis but preserves the timing-driven sweep.

Validation: Flutter host tests in lyric_secondary_ink_test.dart,
flutter_lyric_rendering_test.dart and lyric_texture_motion_test.dart pass
(11 tests). Coverage includes intermediate release frames, semi-transparent
palette alpha, static fallback, clock/freeze wiring and rendered progressive
alpha before/during/after the independent romanization timing, plus backward
seeking with reduced motion. These are host checks, not physical-device proof;
real wallpaper readability and device visual verification remain pending.
Targeted flutter analyze and git diff --check also pass.

## Waiting-row edge alignment and retained transitions (2026-10-09)

Reference source: BakaMusic 72864ab599c3af03751923c39648a185f10a22fa,
src/amll-core/lyric-player/dom/interlude-dots.ts,
src/amll-core/lyric-player/base/index.ts and
src/amll-core/styles/lyric-player.module.css. PC retains its dot element and
toggles the enabled class with a 250ms CSS opacity transition, independently of
the audio-driven entrance/breathing/exit calculations. Source inspection is not
evidence of running the reference application.

The Flutter row previously mounted/unmounted immediately and changed its lazy
item height in one frame. Extra 0.75em horizontal dot padding, a trailing spacer
and center-origin scaling also inset the painted dots from the lyric edges.
Dots now share the actual lyric content padding, have no trailing spacer and
scale around the selected left/right edge (center alignment stays centered).
This adapts the reference layout to Flutter's existing lyric content frame;
it does not copy desktop CSS padding values into the mobile viewport.

A retained presence controller supplies the 250ms ease fade and waiting-space
expansion/collapse. The real lazy-list extent cache uses that same animated
height, so the surrounding rows no longer jump by the full waiting-row height.
Exit holds the last dot pose until the fade finishes; re-entry reverses from the
current value. Existing Rust audio-time breathing, progressive dot opacity and
entrance/exit scale remain unchanged. Seeking/hidden catch-up and reduced motion
snap presence rather than retaining a stale waiting row. Settled/paused dots do
not acquire a continuous animation ticker.

Validation: 75 Flutter tests across 16 lyric/viewport/pager/immersion files pass;
four changed Dart files pass targeted flutter analyze. New checks cover actual
painted left/right edges during entrance and exit, narrow widths/large fonts,
the production waiting-space container in a lazy list, frame zero/intermediate
entry and exit, cached item extents, frozen exit ink, reversal and snap cleanup.
An expanded run including player_landscape_test.dart passed 84 tests and failed
two existing tests (local home expects an absent "浏览曲库" label; hidden manual
browsing expects offset 6220 but receives 6860). Both failures reproduce with
the production files temporarily restored to the unchanged 5b41e43 baseline;
neither is repaired by this scoped change. No PC runtime, APK install or
physical-device visual/frame-time verification is claimed.

## Resolve stale landscape regression contracts (2026-10-09)

The two failures recorded above are now resolved without reverting product
behavior. The empty local-home assertion predated the shared HomeIntroSection
single-primary-action design; commit 1107c78 splits empty import/search and
populated browse-without-autoplay coverage.

The hidden manual-browse assertion predated 2513278's explicitly requested
continuous natural follow. It incorrectly required the absolute scroll offset
to stay fixed after playback advanced. This commit instead checks the real
PlayerPage clock and published LyricScrollMotion target: while fully hidden,
lyric time, scroll and follow target remain unchanged; on restoration the
baseline catches up to line 55, while scroll minus follow-target offset retains
the same nonzero user browsing displacement. It does not force the active row
into a manually browsed lazy viewport. No production behavior or rendering code
is changed to accommodate the old assertion.

Validation: the expanded Flutter run across player_landscape_test.dart,
lyric_browse_scroll_test.dart and the 16 lyric/viewport/pager/immersion files
passes all 93 tests. Targeted flutter analyze of player_landscape_test.dart,
Dart formatting and git diff --check pass. Existing real-player resize,
portrait/split restoration and browsing-reflow checks pass alongside the new
hidden-resume displacement assertions. This extends host regression evidence;
APK installation, PC runtime and physical-device visual/performance proof are
still separate and pending.
