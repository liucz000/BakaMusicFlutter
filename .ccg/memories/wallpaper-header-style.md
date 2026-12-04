# Project preference: seamless wallpaper top bars

Scope: BakaMusicFlutter. The user requires the top bar and content area to meet
without visible black seams or dark horizontal bands when custom wallpaper is
enabled. This is a continuing appearance rule for all shared small/collapsing
headers, including local music, rather than an isolated page exception.

- No thin black line, thick dark band, solid bottom strip or decorative divider
  at the header/content boundary. Do not conceal it with an opaque surface.
- Reuse HeaderBackdrop through WallpaperHeaderBlur, WallpaperSmallTopAppBar and
  WorkspaceTopAppBar. Use two constant private bounded stages: horizontal
  capture, then two-axis blur. Split horizontal sigma by sqrt(2) across both;
  keep the full vertical sigma in the second stage. Its horizontal pass also
  normalizes bounded vertical sampling on Impeller. Both remain ungrouped,
  including within BackdropGroup. Segmented filters are retired.
- Keep full blur behind all title rows. Fade only through their explicit bottom
  padding (8dp with subtitle, 4dp without), shortened to the remaining blank
  space during title rise. Foreground and backdrop share one animation consumer.
  Do not move titles, change header heights or weaken the configured sigma.
- Mask with drawPaint after BOTH stages inside the outer private layer,
  covering fractional edge pixels, and paint full-header tint afterward. An
  inner-only mask reveals horizontal blur; an ancestor saveLayer can lose blur.
  Source isolation, rather than a broad early fade, prevents lower-content bleed.
- Keep the transition continuous without density/height-dependent filter growth.
  Verify both axes and real title/subtitle background pixels with transparent
  foreground colors so scaled/moving glyphs cannot contaminate the samples.
- Preserve normal no-wallpaper tint, opaque high-contrast fallback, zero blur,
  existing scroll and navigation ownership, retained state and hit targets.
- Check actual edge pixels plus retained blur in light/dark themes, fractional
  DPR, expanded/intermediate/collapsed headers and route opacity. Keep host
  rendering evidence separate from repaired-build device verification.

Rules: project AGENTS.md, "Wallpaper top bar style", and
.ccg/spec/guides/index.md, "Wallpaper header boundaries". This complements
the transparent tab/filter preference in browsing-selector-style.md.
