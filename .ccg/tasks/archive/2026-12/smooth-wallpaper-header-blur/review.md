# Review and validation

The fixed eight blur strips produced visible horizontal changes in sharpness.
A high-contrast vertical-pattern regression reproduced adjacent-row channel
jumps of 33 before the change. Sampling now follows physical pixel density with
a 64-strip cap, and a gentle power falloff eases final sharpening. Upper blur
strength stays unchanged. The eased radius never exceeds the previous linear
reach, preserving exclusion of dark controls immediately below the header.

Local review: no global theme, navigation, control or state ownership changes.
Grouped source sampling, zero radius, ordinary wallpaper-disabled tint and high
contrast policy remain intact. Work is bounded and introduces no image capture
or ticker, but on-device GPU/frame performance was not measured. More fine blur
regions are a deliberate rendering cost; do not claim unchanged frame timings.

Validation:
- Patterned regression fails before repair (33 versus maximum 18), passes after
  repair at DPR 1, 1.25 and 3.
- 67 Flutter tests passed across wallpaper_header_seam_test,
  theme_wallpaper_test, workspace_header_spacing_test,
  app_page_transitions_test, secondary_navigation_test and
  adaptive_detail_workspace_transition_test.
- Edge regressions retain actual upper blur, sharp foreground and no dark band
  in light/dark, expanded/intermediate/collapsed and opacity cases.
- Targeted analyzer passes with --no-fatal-infos; one existing Material import
  deprecation info. Formatting and scoped diff whitespace checks pass.
- Updated current project appearance rules/memory with the soft-transition
  preference. No external Claude calls. Runtime source repair has not been
  installed on the device; ADB screenshot is diagnosis context only.

Existing staged task archives and concurrent local catalog work are unrelated;
commit through an isolated Git index and preserve their staging state.
