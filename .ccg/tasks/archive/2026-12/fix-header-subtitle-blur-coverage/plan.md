# Plan

1. Reproduce the lower title-row coverage loss with patterned source pixels in the actual shared expanding/collapsing header.
2. Select the smallest constant-pass correction keeping full blur beneath text and edge fading in the blank padding. Verify the renderer's bounded sampling behavior and honest fallback limitations before choosing.
3. Implement the localized backdrop/shared-header change and regression tests; preserve all layout and state ownership.
4. Verify renderer budget, pixel edge and title coverage, shared wallpaper/header/navigation tests, analyzer and formatting. Inspect repaired two-row device captures and matched frame timing.
5. Review locally, update only the relevant existing wallpaper contract, archive and create an isolated atomic commit.

## Ownership

- Lead: production header/backdrop code, regression tests, contract updates and commit.
- Local read-only review agent: renderer constraints and coverage/edge correctness; no production edits.
- Profile agent if used: only ignored diagnostic harness and coordinated device, no production edits.

External Claude analysis/review is disabled by the explicit machine override.

## Selected implementation

A single bounded filter cannot isolate the vertical source on Skia. Use two private bounded Gaussian backdrop stages: horizontal capture at sigma/sqrt(2), then two-axis sampling at (sigma/sqrt(2), sigma). The second horizontal pass normalizes bounded vertical sampling on Impeller while preserving nominal combined horizontal variance. Mask only after both stages and paint tint afterward. Fade only through the explicit blank title padding (8dp with subtitle, 4dp without), shortened during the title rise animation. No segmented filters or height/DPR-dependent passes. Source isolation removes the old short-header sigma cap.

The real-header regression failed against the prior 3-sigma quartic feather and now passes; first edge/tint checks caught and corrected the tint sibling sizing. A seven-height Vulkan matrix rejected a pure vertical inner stage because of edge bleed or weaker blur, and selected the normalized two-axis inner stage. Final host regression passed (83 tests), matched device timing and final light/dark captures completed, and local independent review found no Critical or Warning issues. Full production-app device journeys remain outside this isolated shared-header verification.
