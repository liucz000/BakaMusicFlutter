# Comparison method and validation

## Baseline

The requested baseline is the implementation before the black-edge fix
d7161a7e, whose parent is 1e332af387c1f973b29cdce9e24ce14c16060e8d.
It used ClipRect, one BackdropFilter with
ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma), and the ordinary tint child.
There was no segmented taper, explicit tile mode or bounded filter configuration.
The shared small header used the same single filter with sigma 10.8.

The previous task's 71.173 to 5.340 ms result instead compared the later
64-strip implementation against the current continuous feather. It must not be
presented as a speedup over this earlier original.

## Matched measurement

The historical filter subtree is adapted into the existing standalone profile
harness, with the current candidate copied exactly after class renaming.
Both implementations use identical scene, foreground, sigma 10.8 and tint on
the same current Flutter engine, attached phone and renderer. This isolates the
header algorithm rather than rebuilding the entire historical app.

Each run uses scenic/checker scenes, each original/candidate/candidate/original,
60 warmup frames per phase and 180 distinct actual FrameTimings per phase.
Frame attribution matches the current engine frame ID; extra unreported or
unselected IDs remain explicitly separate. Raw timings, source snapshots and
profile/renderer evidence remain ignored under the existing device_probe/runs.

## Results

Three complete device runs: pre-seam-h100-r1, pre-seam-h100-r2 and
pre-seam-h240-r1. All use Android 17 on the attached 22041216C, 1080x2460,
DPR 2.75, Impeller OpenGLES, profile mode, arm64-only native libraries.
All 24 phases have 180 actual distinct timings, 4,320 measured timings total.
Parent review independently verified raw frame IDs, phase counts and exact
candidate correspondence; the historical filter arguments and subtree were
checked against git source. The harness analyzer and two stats tests passed.

Raster times pooled by header height and implementation:

| Height | Samples per implementation | Metric | Pre-seam original | Current |
| --- | ---: | --- | ---: | ---: |
| 100 | 1440 | Median | 5.406 ms | 5.199 ms |
| 100 | 1440 | p90 | 6.776 ms | 7.120 ms |
| 100 | 1440 | p99 | 8.177 ms | 8.744 ms |
| 100 | 1440 | Build/raster over 144 Hz budget | 109/1440 | 176/1440 |
| 100 | 1440 | Build/raster over 60 Hz budget | 1/1440 | 0/1440 |
| 240 | 720 | Median | 5.723 ms | 5.664 ms |
| 240 | 720 | p90 | 7.209 ms | 7.237 ms |
| 240 | 720 | p99 | 8.546 ms | 8.818 ms |
| 240 | 720 | Build/raster over 144 Hz budget | 126/720 | 138/720 |
| 240 | 720 | Build/raster over 60 Hz budget | 0/720 | 0/720 |

The current implementation is in the same performance range as the pre-seam
original, with slightly lower pooled medians and somewhat heavier tails in this
measurement. The first normal-height run had 17/720 versus 88/720 over the
144 Hz budget; its repeat had 92/720 versus 88/720, showing variation. Neither
a clear speedup nor fully smooth 144 Hz behavior is established. The 92.5%
median reduction reported earlier applies only to the later segmented version.

The new filter retains real upper blur and a continuous edge transition. This
comparison measures the old filter subtree on the current engine in identical
live scenes, not the complete old app or a comprehensive battery/thermal study.
No production source was changed for this question. Raw results and captures
remain ignored under artifacts/logs/fix-wallpaper-header-raster-cost/device_probe.
Only the probe was stopped; the production app was untouched.
