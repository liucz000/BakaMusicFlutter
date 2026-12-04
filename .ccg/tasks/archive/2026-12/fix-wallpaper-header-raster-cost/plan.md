# Plan

1. Replace HeaderBackdrop's per-strip Gaussian filters with a single bounded Gaussian and continuously interpolate its output alpha using dstIn inside its existing private backdrop layer, before tint and outside foreground controls.
2. Keep the filter ungrouped even under BackdropGroup. Paint the full clip with drawPaint to cover fractional physical pixels. Cap feathered sigma to headerHeight/3 and ease the fade to suppress lower-content bleed on renderers that ignore Gaussian bounds.
3. Prepare an isolated Android profile harness comparing the original 64-filter implementation with the actual replacement under identical animated scenes, using A/B/B/A phases and a separate app identity.
4. Extend pixel and workload regressions for continuous falloff, real upper blur, immediate dark adjacency, tint, short headers/large radii and shared small/collapsing headers. Run required navigation regressions and targeted analyzer.
5. Locally review changes, update the existing wallpaper implementation contract/memory in place, archive and commit only this task through an isolated index. External Claude is disabled.

## Ownership

- Lead: HeaderBackdrop, visual tests and current shared wallpaper contract.
- Implementation agent: ignored diagnostic profile harness only under artifacts/logs/fix-wallpaper-header-raster-cost/device_probe; coordinated device testing uses only its separate app package.
- Review agent: read-only local engine analysis and correctness/performance review.
