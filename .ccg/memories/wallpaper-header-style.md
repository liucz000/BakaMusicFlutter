# Project preference: seamless wallpaper top bars

Scope: BakaMusicFlutter. The user requires the top bar and content area to meet
without visible black seams or dark horizontal bands when custom wallpaper is
enabled. This is a continuing appearance rule for all shared small/collapsing
headers, including local music, rather than an isolated page exception.

- No thin black line, thick dark band, solid bottom strip or decorative divider
  at the header/content boundary. Do not conceal it with an opaque surface.
- Reuse HeaderBackdrop through WallpaperHeaderBlur, WallpaperSmallTopAppBar and
  WorkspaceTopAppBar. Use one bounded Gaussian backdrop blur and a continuous
  feather painted inside its existing private layer. Keep foreground text and
  buttons outside the filter. Segmented variable-radius filters are retired.
- Keep the transition soft without visible horizontal steps or a rasterized
  appearance. Screen density and header height must not multiply filter passes.
- Keep the feathered filter ungrouped even under BackdropGroup: shared filter
  optimizations can remove the private layer required by the inner dstIn mask.
  Mask the complete clip with drawPaint to avoid fractional-pixel edge fringes,
  then paint normal tint. Use an eased fade to suppress lower-content bleed on
  raster backends that ignore Gaussian bounds; cap feathered sigma to one third
  of header height. An ancestor ShaderMask/Opacity
  saveLayer can remove the real blur; eliminating the line by losing blur does
  not satisfy this preference.
- Preserve normal no-wallpaper tint, opaque high-contrast fallback, zero blur,
  existing scroll and navigation ownership, retained state and hit targets.
- Check actual edge pixels plus retained blur in light/dark themes, fractional
  DPR, expanded/intermediate/collapsed headers and route opacity. Keep host
  rendering evidence separate from repaired-build device verification.

Rules: project AGENTS.md, "Wallpaper top bar style", and
.ccg/spec/guides/index.md, "Wallpaper header boundaries". This complements
the transparent tab/filter preference in browsing-selector-style.md.
