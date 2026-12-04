# Project preference: seamless wallpaper top bars

Scope: BakaMusicFlutter. The user requires the top bar and content area to meet
without visible black seams or dark horizontal bands when custom wallpaper is
enabled. This is a continuing appearance rule for all shared small/collapsing
headers, including local music, rather than an isolated page exception.

- No thin black line, thick dark band, solid bottom strip or decorative divider
  at the header/content boundary. Do not conceal it with an opaque surface.
- Reuse HeaderBackdrop through WallpaperHeaderBlur, WallpaperSmallTopAppBar and
  WorkspaceTopAppBar. Gradually reduce the backdrop blur radius near the lower
  edge, retaining actual blur above it and sharp foreground text and buttons.
- Keep the transition soft without visible horizontal steps or a rasterized
  appearance. Adapt edge sampling to physical pixel density and ease the final
  sharpening; a coarse fixed strip count is not an acceptable visual result.
- Disjoint blur strips share their original backdrop input. A hard full-radius
  blur clip can sample dark controls below the header and produce the band.
  An extra ShaderMask/Opacity saveLayer can accidentally remove the real blur;
  eliminating the line by losing blur does not satisfy this preference.
- Preserve normal no-wallpaper tint, opaque high-contrast fallback, zero blur,
  existing scroll and navigation ownership, retained state and hit targets.
- Check actual edge pixels plus retained blur in light/dark themes, fractional
  DPR, expanded/intermediate/collapsed headers and route opacity. Keep host
  rendering evidence separate from repaired-build device verification.

Rules: project AGENTS.md, "Wallpaper top bar style", and
.ccg/spec/guides/index.md, "Wallpaper header boundaries". This complements
the transparent tab/filter preference in browsing-selector-style.md.
