# Player perspective wave mask

`player_wave_mask.png` preserves the reference animation's point layout, perspective,
wave deformation and fade mask. It replaces the incorrect random-dot approximation
introduced in commit `4a6ecfa`.

## Reference and complete rendering path

Read-only sample supplied by the user: Kuwo Music **12.2.2.5 (12225)**,
`酷我音乐_12.2.2.5_Mod_东明.apk`.

- APK SHA-256: `818a3057c8a8cdfbafb43e804e10bea25a2449e8ed3a8bf6924c352ef8dc8c19`.
- Asset: `assets/pag/zp/zp_playpage_bottom_anim.pag` (231,059 bytes).
- PAG SHA-256: `bed94a6c4306bd00322bf3a4aebf20364926ec8eaef103ed57bf9bb101c85b11`.

Observed from targeted ddc/ASC decompilation and DEX instruction checks:

1. `PlayPageFragment.onCreateView` creates `BottomZpAnimDispatch` for
   `play_page_bottom_zp` (`0x7f09485f`).
2. `BottomZpAnimDispatch.d` attaches `BottomZpAnimDelegate` for page type 1,
   excluding background IDs `pdbj21`, `pdbj22`, `pdbj23`.
3. The delegate inflates `play_page_bottom_zp_anim` (`0x7f0c1256`, obfuscated
   entry `res/P8G.xml`). Both its RelativeLayout and KwPAGView are bottom-aligned.
   Java sets width to screen width and height to `width * 400 / 750`.
4. `l0` loads the PAG, finds its solid layer (name lookup followed by a type
   fallback), installs the composition and sets repeat count to 0 (indefinite).
5. `i0` observes the artwork Swatch and computes HSV `s*.63+.14`, `v*.22+.55`.
   `p0` selects this fallback or the current FlowerColor/background `live_color`,
   avoids redundant updates, and invokes `setSolidColor` followed by `flush`.
   `j0` adds `.20` saturation. Explicit opcode verification with Androguard:
   `const/16 20`, `int-to-float`, `add-float/2addr`. Ddc's generic `unop` label
   denotes the conversion here, not negation.
6. `n0` controls visibility for the ZP/ZPGA201/ZPLY quality states when supported.
   `EventViewDelegate` maps playback pause/stop/failure to `V`, continue/real-play
   to `W`; the delegate stops/plays the PAG accordingly and stops on teardown.

Decoded and rendered using libpag Web **4.5.85**, not guessed from class names:

- 750 × 400, 3,000,000 μs, 30 FPS, 90 frames, zero replaceable images, one video.
- A `SolidColorLayer` and a `PointMask` composition/video mask; the original solid
  is RGB `(255,38,38)`. Mask bounds are `(0,46)-(750,400)`.
- The visible pattern is a regular perspective point surface with continuous
  waves and spatial fades. The internal point motion is pre-rendered into the
  video mask; there is no per-point Java generator or audio-driven amplitude
  calculation in this delegate. The underlying authoring/AE source is absent
  from the APK, so it cannot be recovered as an original Java algorithm.

The alpha mask is **derived from the user-supplied reference**, not an original
project-owned drawing. Ownership of this visual material remains with its source;
no separate upstream asset license was included in the supplied sample. The
project's root license does not relicense this material. No Kuwo Java or PAG
runtime library is included in the application.

## Conversion and runtime

Libpag exposes the embedded H.264 stream: 750 × 712, 30 FPS, 90 distinct frames.
Its top 356 lines hold RGB, the bottom 356 hold alpha. The padded alpha plane maps
to canvas y=44 (its first visible pixels produce the reported y=46 bounds).
OpenCV decodes all 90 frames sequentially, avoiding the duplicate/skipped frames
caused by the Web SDK's deliberate real-time video-seek tolerance. Alpha placement
was cross-checked against libpag composition output, with maximum error 1/255.
Only alpha
is retained, spatially resized to 375 × 200. Three consecutive alpha frames occupy
R/G/B of a single tile. Thirty padded tiles form a 5 × 6 atlas:

- Frame content: 375 × 200; tile stride: 377 × 202, one transparent-value border.
- Atlas: 1885 × 1212, RGB PNG, 699,250 bytes; ~8.72 MiB decoded RGBA.
- One shared, lazily decoded image; frame selection is `floor(phase*90) % 90`.
- Flutter ColorFilter selects the relevant RGB channel as alpha and supplies
  the current tint. One image draw per paint; no per-frame asset decoding,
  platform view, WebView, video player, JavaScript runtime or 90-image cache.
- 3-second cycle shared by both background styles. Core opacity is `.96` for
  flowing and `.88` for soft backgrounds; the original mask supplies spatial fades.
- Baka-specific highlights use artwork hue with only `sourceSaturation * .035`
  saturation and `.99` HSV value, with 600 ms artwork temperature changes.
  Reduced motion skips that transition and freezes the current wave frame.
- Pause, background and disabled TickerMode freeze the phase. Style switches do
  not reset it. Playback is independent from animation completion.
- Repaint notifications follow distinct atlas frames (30 FPS), not display
  vsync. At 120 Hz, 120 ticks over one second produce 29–30 wave notifications
  instead of 120; the original three-second cycle and all 90 masks are retained.

The field remains anchored to the existing transport, behind all controls. Its
height follows `width*400/750`, bounded to 80–168 dp. The original aspect ratio is
preserved by contain-fit, rather than squeezing a plane into a button-height row.
No layout space is added. The small overhang occupies the existing gap above the
controls; it follows control visibility and remains in the playback pane instead
of crossing into cover, lyrics or queue pages.

`tool/render_player_wave_reference.cjs` renders an extracted PAG for inspection;
`tool/pack_player_wave_mask.py` packs those transparent frames. They are development
tools only. Rendering requires `libpag@4.5.85` and Playwright in the analysis folder,
plus an installed Edge browser. Run:

```powershell
npm install --prefix build/kw-pag-analysis libpag@4.5.85 playwright --no-audit --no-fund
# Extract only assets/pag/zp/zp_playpage_bottom_anim.pag from the supplied APK here.
node tool/render_player_wave_reference.cjs build/kw-pag-analysis
python tool/pack_player_wave_mask.py build/kw-pag-analysis assets/player/player_wave_mask.png --decode-video
```

The offline packer requires Pillow and opencv-python. Browser screenshots are for
visual inspection only, not a reliable frame-extraction pipeline.

Five separately retained decoded reference alpha frames under `test/fixtures/player_wave/`
check RGB channel selection, tile addressing, ordering and Flutter's rendered alpha.
The per-pixel tolerance is at most 2/255; mean absolute error must be below .05/255.
These fixtures have the same visual provenance as the atlas.

Host rendering validates the decoded resource, conversion and Flutter composition.
It is distinct from running the reference APK or profiling the new effect on a
physical device. Those device checks have not been performed for this change.

## Baka contrast design (2026-11-14)

The reference motion and the project's color design are separate decisions. The
initial integration reused Kuwo's high-chroma, medium-value tint on Baka's
same-hue flowing backdrop and then multiplied its authored alpha by `.50–.75`.
This reduced both color separation and brightness, making the surface disappear.

The player paints a 40% black scrim above the artwork backdrop, while the controls
are white. The revised hierarchy is: white transport controls → near-white wave
cores → authored translucent distant points → artwork. Particle brightness is
independent of artwork brightness. Source hue provides only a subtle warm/cool
undertone, bounded to 3.5% saturation; highly saturated covers cannot turn the
wave into dark blue/green/red points. Flowing backgrounds use the stronger `.96`
core multiplier because moving bright areas compete with the wave; soft mode
uses `.88`. These are maxima before multiplying the original mask, not uniform
opacity for every point. No alpha floor is added, preserving the transparent
edges, horizon and original wave structure.

This deliberately replaces Kuwo's runtime tint formula, which remains documented
above as reference evidence. It does not sample screen pixels, follow transient
background light patches, introduce a new dark panel, or change timing, placement,
atlas frames or the 30 FPS repaint gate. Artwork temperature changes keep their
existing 600 ms transition. Thus color does not pump or flicker as flow moves.

Validation adds six controlled surfaces (dark neutral, cyan, purple, red, yellow
and the brightest gray allowed by the scrim), each with both background modes.
Actual rasterized high-alpha core pixels (source mask >= 200/255) must average
above 2.2:1 luminance contrast on every surface. Full-strength flowing cores also
exceed 2.5:1 against the brightest backdrop. These are decorative visibility
checks, not WCAG text or interactive-component compliance claims. Transparent
and distant points intentionally have lower contrast.

The generated matrix has soft mode in the first row and flowing mode in the
second: `build/player-wave-contrast/particle-contrast-matrix.png`. Eight real
PlayerPage compositions with the existing ocean artwork are in
`build/player-wave-contrast/artwork/`, covering both cover/background modes and
portrait/landscape. Host visuals are separate from physical-device evidence.

Validation for this revision (shared Windows SDK `D:\flutter`):

- `flutter analyze --no-pub lib/player/player_particles.dart test/player_particles_test.dart`:
  no issues.
- The same six-suite player/navigation command listed below: **83 tests passed**,
  including the new rendered contrast matrix and existing 120 Hz repaint guard.
- Real-artwork composition test: one additional pass across eight configurations;
  generated portrait/landscape and classic/immersive outputs visually checked.
- `verify-change` and `git diff --check`: passed. No device readability or
  performance claim is inferred from these host tests.

## Validation (2026-11-13)

- Shared Windows SDK `D:\flutter`; targeted `flutter analyze --no-pub`: no issues.
- `flutter test --no-pub test/player_particles_test.dart test/player_landscape_test.dart test/immersive_player_cover_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`:
  **81 tests passed**, including independent alpha-frame comparisons.
- The real-player composition test was additionally run with the existing ocean
  artwork file, Windows Chinese fonts and Material Icons: one test passed across
  both background styles, both cover styles and portrait/landscape. Eight screenshots
  were rendered and visually inspected in `build/player-wave-final-artwork/`.
- Repacking the 90 source frames reproduced the asset byte-for-byte, SHA-256
  `6e5257037a7946d9e0441463a60fa2cdecb994ab9043176cd05da3f6cb3e0d4a`.
  After replacing browser capture with sequential video decoding, the four wave
  tests and the real-artwork composition test were rerun and passed. All 90 source
  alpha frames have distinct hashes. The original mask's tinted motion preview is
  `build/player-wave-final-artwork/kw-mask-motion.gif`.
- Development renderer syntax check and Python packer compilation passed.
  `verify-change` passed after running its unchanged script/shared helper in a
  temporary CommonJS package (the host's inherited module mode breaks it otherwise).
  Its tool-documentation/configuration reminders are covered by this README and
  the public feature descriptions. `git diff --check` passed.
