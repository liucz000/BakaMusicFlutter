# Local review

External Claude calls were skipped under the machine-wide user override.

## Change and evidence

- Static title constraints and Text subtrees now live outside the unified
  AnimatedBuilder. Position, alpha, title blur and edge feather still share
  the same animation consumer. Parent rebuilds recreate cached children with
  current title, theme, scaler, direction and measured accessory widths.
- Before the change, the new fixture observed 48 Text builds over 12 handoff
  frames and 48 over 12 scroll frames. Afterward both counts are zero.
  These are widget build counts, not paragraph shaping or GPU timings.
- Arbitrary bottom content disables the feather because it promises no trailing
  blank region. Its final background row previously measured 214 against the
  full-blur reference of 145; the repaired pixel test matches within 3 levels.
- The bounded two-layer/three-axis filter topology, sigma, clip, source isolation,
  tint and title geometry remain unchanged. No backdrop cache freezes live input.
- Eight existing card cases expected exactly one BackdropFilter even when the
  current wallpaper policy creates two or none. Updated those assertions to
  cover active/inactive, light/dark and high-contrast topology and clip policy.

## Validation

Windows host, shared D:/flutter SDK:

- Initial relevant suite: 87 passed, 8 failed only at the obsolete card blur
  lookup. After updating those assertions, all 11 wallpaper_redesign tests pass.
  All 95 unique relevant cases pass across these runs.
- Coverage: wallpaper_header_animation, wallpaper_header_title_coverage,
  wallpaper_header_seam, workspace_header_spacing, theme_wallpaper,
  wallpaper_redesign, local_music_header, app_page_transitions,
  secondary_navigation, adaptive_detail_workspace_transition.
- Targeted analyze --no-pub --no-fatal-infos: exit 0; only three Material import
  deprecation infos consistent with existing project imports.
- Format and git diff --check pass. Local scope/correctness review found no
  outstanding Critical or Warning issues. Public interfaces did not change;
  no README update is needed. Shared authoring contract updated in place.
- verify-change helper cannot execute because its CommonJS .js file inherits
  the host package type=module. Scope/docs/test checks completed manually.

Ignored local evidence: artifacts/logs/optimize-wallpaper-header-animation/.
No new device screenshots, APK or GPU frame-time evidence was produced. Earlier
blur-device results are not presented as measurements of this optimization.
