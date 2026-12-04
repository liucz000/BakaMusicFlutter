# Review and validation

## Implementation

Retired the up-to-64 disjoint variable-radius Gaussian BackdropFilters. The shared
header now has one private Gaussian backdrop filter, one continuously interpolated
quartic alpha gradient painted with dstIn inside that existing layer, and ordinary
tint painted afterwards. The original scene stays beneath the filtered result;
foreground controls stay outside. No extra ShaderMask/Opacity layer or ticker is
introduced. The filter remains ungrouped even under BackdropGroup because engine
shared-filter optimizations can bypass the private destination needed by dstIn.

Bound kernel sampling on renderers supporting Gaussian bounds. Skia currently
ignores those bounds, so eased fading suppresses lower-content bleed and feathered
sigma is capped at headerHeight/3, retaining the previous short-header limit.
Complete-clip drawPaint avoids unmasked antialiasing fringes at fractional DPR.
Zero blur bypasses filtering; unfeathered/high-contrast behavior is retained.

## Local review

Independent read-only local review: no Critical or Warning after the short-header
radius cap. Native Skia/Impeller layer implementations were inspected to verify
mask ordering and the requirement for an ungrouped private backdrop layer.
External Claude analysis/review was not invoked, as explicitly prohibited.

The local ignored AGENTS.md wallpaper preference was updated in place; the tracked
spec/memory carry the current contract. README/user flows need no change.

## Host validation

- Original rendering-budget regression fails before implementation (multiple
  BackdropFilterLayers versus one); final implementation passes across DPR
  1/1.25/2.75/4, header heights 24/100/240 and sigma 10.8/67.5. Zero sigma has none.
- 79 Flutter tests passed in the final combined run: wallpaper_header_seam_test,
  theme_wallpaper_test, wallpaper_shell_test, workspace_header_spacing_test,
  app_page_transitions_test, secondary_navigation_test and
  adaptive_detail_workspace_transition_test.
- Pixel tests cover patterned adjacent-row smoothness across a broad horizontal
  sweep, real upper blur, sharp foreground, immediate black lower content with
  clear/tinted surfaces across short/normal headers, normal/large radii and
  fractional DPR. Shared small/collapsing headers cover light/dark, expansion,
  intermediate/collapsed geometry and route opacity. Flat-color opacity checks
  establish seamless edges, not retained patterned blur inside ancestor opacity.
- Targeted flutter analyze passes with --no-fatal-infos. One pre-existing
  flutter/material.dart deprecation info in the test remains. Formatting and
  scoped git diff --check pass.
- Generic CCG security/quality scripts were run with a diagnostic CommonJS
  compatibility loader; they scan zero Dart files, so they supply no Dart
  coverage. Dart validation uses Flutter analyzer, tests and local review above.
  The change analyzer also sees unrelated concurrent library edits; those are
  outside this task and must not enter this commit.

## Device validation

The isolated arm64 profile harness built and ran on the attached 22041216C,
Android 17, 1080x2460, DPR 2.75, reported display refresh 144 Hz. Logs confirm
profile mode and Impeller OpenGLES. The APK contains only arm64-v8a native
libraries. Only the separate probe application was installed and stopped; the
production application and its data were untouched.

Scenic and checker scenes each ran original/candidate/candidate/original, with
60 warmup frames per phase and exactly 180 actual measured FrameTimings per
phase. PlatformDispatcher.frameData.frameNumber matches FrameTiming.frameNumber:
all 1,440 measured IDs are distinct and belong to their recorded phase. Extra
generated or unreported IDs are recorded separately and never used as synthetic
samples. Executable candidate code matches the final header (only two comments
differ); the original matches the pre-change source after class renaming.

| Pooled metric (720 samples per implementation) | Original | Candidate |
| --- | ---: | ---: |
| Raster median | 71.173 ms | 5.340 ms |
| Raster p90 | 73.679 ms | 10.515 ms |
| Raster p99 | 76.712 ms | 13.387 ms |
| Build median | 1.388 ms | 1.187 ms |
| Build or raster over 16.67 ms (60 Hz) | 720/720 | 0/720 |
| Build or raster over 6.94 ms (144 Hz) | 720/720 | 140/720 |

Full-resolution candidate/source captures retain real upper blur and sharp
foreground. Below-header pixels match the unfiltered source exactly. The last
header row differs from the expected tint over the checker source by only
0.267/255 mean absolute channel value. Parent review independently checked all
frame IDs, code correspondence, aggregate numbers and candidate captures.
The harness analyzer and two statistics tests also pass.

Evidence is the successful impeller-header-measured180 run under
artifacts/logs/fix-wallpaper-header-raster-cost/device_probe/runs, including
results.json (raw timings and ID evidence), aggregate-summary.csv,
evidence-summary.json and full-resolution PNGs. Diagnostic sources/logs stay
ignored. Earlier incomplete timing runs are excluded from all results.

This verifies the header in an isolated live scene on this device. It does not
establish whole-application performance, constant GPU cost at every resolution,
or a fully smooth 144 Hz experience. Production-app device validation remains
separate; the final shared header passed the host integration/navigation tests.
