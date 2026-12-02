# Local review

- Single condition change: !listEquals(_visible, next) replaces joined-string inequality. Lists contain only sorted integer indices, so order/length/value semantics remain exact. No cached comparison or changes to position updates, interludes or rendering.
- 26 existing tests passed across desktop lyrics, interlude, layout, motion, drag and custom colors. Covers concurrent voices and paused/seek states.
- Local temporary benchmark under artifacts/logs verified equal/unequal/empty list parity and measured 200000 comparisons: string join 37885 us -> listEquals 1644 us (median of seven after warmup). This is a tiny per-frame operation, not overall FPS/power evidence.
- Targeted analyzer passed with no errors/warnings (--no-fatal-infos), existing material import deprecation info only. git diff --check passed. Local review complete; no Claude calls.
- No public docs or spec changes warranted for standard integer-list equality.
