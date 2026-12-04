# Softer header blur

The user finds the repaired header blur visibly rasterized and prefers the
previous smoother appearance. Reduce visible changes in blur between horizontal
regions while retaining real blur, sharp controls and the no-black-band edge.
Keep shared header behavior, wallpaper/high-contrast policy and navigation intact.
Measure patterned wallpaper pixels, not just a uniform background at the edge.
Keep rendering work bounded and do not introduce per-frame image capture.
Claude remains unavailable; local analysis/review and tests apply.
