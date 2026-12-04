# Local review and validation

External Claude calls were not made, per the explicit machine override.

## Host review

The prior 3-sigma quartic fade intruded into the subtitle rectangle. A real
WorkspaceTopAppBar patterned-pixel regression failed before the repair.

The repair isolates the source with two private bounded filters. A tint sizing
regression found during development was fixed with StackFit.expand. Review then
found the rising subtitle could still overlap fixed padding during animation;
the feather now shrinks with the available gap and shares one AnimatedBuilder
with the foreground. A sibling-builder prototype was rejected after it exposed
a build-time notification exception. The final unified builder passes that
regression and retains existing geometry/state.

Final local independent review, including the selected normalized-filter delta,
found no Critical or Warning issues. The unused
bottomContent API does not guarantee trailing blank space and is outside this
requested title-coverage change.

The verify-change helper did not complete under the installed Node module
configuration; scope and contract checks were completed manually. No external
review was claimed. The ignored local AGENTS wallpaper wording was aligned
with the tracked H-to-XY contract and is excluded from the commit.

## Host validation

- Required shared wallpaper, seam, actual title coverage, spacing and navigation
  suite: 83 tests passed for the selected normalized candidate
  (host-suite-normalized-final.txt).
- Pixel coverage includes both title rows, title-only headers, light/dark,
  DPR 1/1.25/2.75, text scale 1/1.8, settled states and forward/reverse title
  handoffs at 16/40/80/120/200/300ms. Foreground colors are transparent in the
  coverage fixture to preserve real layout without contaminating source pixels.
- Both blur axes, normal tint, dark lower-content adjacency, zero blur,
  unfeathered single-layer fallback and fixed two-layer/three-axis-pass budget
  are covered.
- Targeted analyzer exit 0 with --no-fatal-infos; only three existing Material
  import deprecation infos (analyze-normalized-final.txt). Format and scoped
  diff checks pass.

## Device validation

The isolated ARM64 profile probe uses the exact shared top bar and backdrop.
A new connected Android 17 device (native DPR 3, 120Hz, Impeller Vulkan) is used;
absolute timings are not compared with the previous device. Production app data
and global density remain untouched.

A pure vertical inner stage was rejected: the unbounded version bled up to
9.21 levels at the 95dp edge, while bounding it alone weakened vertical blur.
The selected implementation keeps two private bounded layers. Horizontal sigma
is split by sqrt(2); the inner layer uses both axes so its horizontal pass
normalizes bounded vertical sampling. This adds one effective axis pass, not
segmented filters or height/density-dependent work. Variance composition is
nominal; renderer downsampling/quantization can differ from a single Gaussian.

The final Vulkan matrix includes 14 cases/168 PNGs at 130/102/96/95/94/88/73dp.
Pure Y-only stripes verify actual vertical blur: final title/subtitle contrast
remaining is 1.80-4.81% of source, with vertical-edge energy 1.68-2.21%.
For context, the earlier quartic candidate retained about 98% subtitle contrast
in expanded/collapsed states. Final adjacent-black-content edge brightness loss
is at most 1.08 8-bit levels at every tested height; pixels below the header
remain identical. Final normal light/dark captures cover 12 cases/96 PNGs
across expanded/intermediate/collapsed states. The lead visually inspected
the final contact sheet: both title rows retain blur and no dark lower-edge
strip is visible. The fixture deliberately removes tint to isolate blur; its
white-on-bright dark-theme diagnostic is not a product contrast assertion.
Production/probe source verification passed. These captures exclude the
full shell, status-safe-area strip and interactive scroll gestures.

Matched ABBA timing uses live scenic/checker scenes, 60 warm-up frames, 16 phases
and 2,880 unique actual FrameTiming reports per header state. Each pooled
comparison has 720 frames per mode. Raster results (milliseconds):

| Header | Reference | Reference median / p99 | Final median / p99 |
| --- | --- | --- | --- |
| Collapsed 73dp | Prior quartic | 1.160 / 1.368 | 1.437 / 1.694 |
| Collapsed 73dp | Full Gaussian | 1.205 / 1.371 | 1.449 / 1.692 |
| Expanded 130dp | Prior quartic | 1.185 / 1.374 | 1.413 / 1.872 |
| Expanded 130dp | Full Gaussian | 1.193 / 1.391 | 1.412 / 1.679 |

No measured build/raster stage exceeded the 120Hz budget. This is an isolated
shared-header probe, not a full production-app scrolling/jank measurement. The
first collapsed baseline phase was faster than later phases; retain raw phase
data and do not claim a universal percentage overhead or whole-app improvement.
Full-app device journeys and other GPU backends are not verified by this probe.

Final production HeaderBackdrop SHA256 is
546d9e14055942874ab73dc122d18616f4695aa883a87f12899f3eef79589409;
the probed candidate is
0be8d8a2763f923470697044472a591f487d6e20c0cd0b26d29ed44be139ec1c.
Their executable text matches after removing comments/whitespace. Shared
WorkspaceTopAppBar SHA256 is
8b5e1fd33206988e180753400cb8e99a4211d0e084088820e05da6963b18a835;
the harness changes only imports. ARM64-only APK hashes and source snapshots
are retained with each diagnostic run.

Ignored diagnostic evidence: artifacts/logs/fix-header-subtitle-blur-coverage/
and artifacts/logs/fix-wallpaper-header-raster-cost/device_probe/coverage-runs/.
