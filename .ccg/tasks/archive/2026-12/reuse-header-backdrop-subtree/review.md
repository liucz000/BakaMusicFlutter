# Local review

External Claude calls were skipped under the machine-wide user override.

## Findings and implementation

HeaderBackdrop was rebuilt on every scroll/title animation tick even when its
inputs were unchanged. The new regression failed before implementation with
12 rebuilds across 12 scrolling frames; afterward that count is zero.

Keep only the most recent HeaderBackdrop widget in the parent build closure.
Replace it when feather extent changes; every parent build starts a fresh
closure, updating sigma, tint, wallpaper/high-contrast policy and other settings.
Inherited dependencies are registered against the parent State build context,
so policy updates still invalidate that closure. No global cache, image snapshot,
extra repaint boundary, filter topology change or sigma reduction is introduced.

The live-source regression shifts a stripe behind the same backdrop widget,
checks that blur pixels update and return, then changes tint without replacing
the header State. It passes. Existing animated title coverage checks the feather
still changes when required. Local correctness/scope review found no outstanding
Critical or Warning issues. Public APIs and user documentation are unchanged;
the existing shared authoring contract was updated in place.

## Validation

- Windows host using D:/flutter; focused animation/live-pixel suite passes.
- Targeted analyze --no-pub --no-fatal-infos exits 0, with only two existing-style
  Material import deprecation infos. Formatting and git diff --check pass.
- All 96 relevant tests pass in the final combined run: header animation/live
  pixels, title coverage, seam, spacing, theme wallpaper, wallpaper redesign,
  local headers and all three required navigation suites (host-suite.txt).
- verify-change scope/docs/test checks were performed locally. Its helper has a
  previously confirmed CommonJS/host type=module mismatch and was not retried.

Evidence remains ignored under artifacts/logs/reuse-header-backdrop-subtree/.
Build counts measure UI construction work, not GPU latency. No new device or
whole-app frame-time claim is made.
