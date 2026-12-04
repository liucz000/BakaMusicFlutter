# Scope

Measure and remove repeated HeaderBackdrop widget-tree construction while its
inputs stay unchanged during header scrolling. Cache only the latest widget
subtree, not pixels or engine layers. Preserve live scene sampling, bounded
two-stage blur, sigma, tint, feather animation and parent-driven invalidation.

Validate source changes behind a retained header, settings updates without
remounting, animation build counts, current header pixels/layout and navigation.
Host build counts do not establish device raster performance.
