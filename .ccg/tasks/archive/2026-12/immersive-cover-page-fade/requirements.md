# Requirements

In portrait immersive player mode, fade artwork out as the retained cover/lyric pager moves toward lyrics, and back in on return. Drive opacity from actual scroll progress so cancelled gestures and interrupted programmatic transitions reverse continuously. Preserve metadata/controls, lyric state and scroll position, classic mode and landscape behavior. No Rust or route implementation changes.

# Reference inspection

Read-only inspection of the supplied MPDL 1.0-26w49f APK located MiuixPlayerMotionFrame.coverAlpha (by3.B), produced by yv3.invoke and consumed by jx3 via rz1.i0. The frame tracks pageOffset separately from lyric visibility; immersive cover alpha interpolates with immersive page progress. This is static inspection, not device visual comparison. Implement the requested fade using the existing Flutter pager progress and retained artwork subtree. No reference assets/code are copied.

# Validation

New tests cover light/dark intermediate swipe opacity, cancelled gestures, programmatic forward/reverse motion, interrupted return, artwork identity, lyric scroll retention, and narrow landscape opacity. Run the existing immersive, pager, landscape and mandatory navigation regression suites. External Claude analysis/review is disabled by user instruction; perform local review only.
