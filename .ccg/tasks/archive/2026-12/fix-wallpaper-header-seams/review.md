# Review and evidence

## Finding

ADB screenshots of the currently installed local music page show a dark band
between the subtitle and category row; the user confirmed that exact location.
The installed page still shows old filled category tabs. Shared small and
collapsing top bars and MiuixScaffold do not deliberately draw a bottom border
or elevation shadow. A full-radius background blur samples dark controls just
below its output clip, then abruptly returns to sharp wallpaper.

The host regression reproduces the band with dark content 4dp below a bright
header. Merely specifying blur clamp sampling does not fix it. A masked
backdrop was rejected because an extra blur-retention pixel check showed its
intermediate layer silently removed the blur.

## Final implementation

HeaderBackdrop retains full blur above a short lower region, progressively
reduces its Gaussian radius there, and reads a shared original backdrop through
disjoint grouped strips. It uses no mask or opacity saveLayer. Foreground text
and controls remain separate. Small and collapsing headers share this policy;
ordinary surfaces and high contrast retain the previous tint. Zero blur bypasses
the strip path. No local music data, navigation or settings behavior changes.

## Validation

- Combined Flutter run: 121 passed across wallpaper_header_seam_test,
  theme_wallpaper_test, workspace_header_spacing_test, local_music_header_test,
  local_music_view_test, home_discovery_redesign_test,
  app_page_transitions_test, secondary_navigation_test,
  adaptive_detail_workspace_transition_test,
  local_page_wallpaper_transition_test and plugin_management_wallpaper_test.
- Pixel regressions check the last 20 physical header pixels and the following
  gap in light/dark themes, fractional DPR, full/half route opacity and
  expanded/intermediate/collapsed states. They also verify real upper blur,
  unchanged foreground pixels and zero-radius behavior.
- Targeted analyzer passed with --no-fatal-infos; only Material import SDK
  deprecation infos. Formatting and git diff whitespace checks passed.
- Independent local source investigation and static review; external Claude
  was not invoked under the machine-wide user override.

Device evidence is diagnosis of the installed older build only. Repaired source
has not been installed or profiled on the device. Grouped narrow blur strips
add bounded filter work; no ticker or animation controller is introduced.
ADB captures remain ignored local artifacts and contain no committed identifiers.
