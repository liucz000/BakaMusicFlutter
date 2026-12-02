# Local review

- Consolidates the existing lyric-search UI badge predicates in one pass. No parsing, lyric timing, vocal logic or provider behavior changes; original labels and prominence retained.
- Positive flags short-circuit later checks and traversal ends only when all flags are known true. Line and word romanization share one word inspection. No cross-build cache; mutable lyric/word lists are re-read.
- 256 feature combinations tested in both forward/reverse order against the original independent scans (512 parity comparisons), including negative/zero time, whitespace, absent/empty words and separate romanization timelines. In-place word updates covered.
- A 10000-line plain-lyrics fixture visits 10000 lines rather than the original five full scans (50000). This is operation-count evidence, not app FPS or CPU time.
- All 16 tests passed across lyric search results/generation, including UI wrapping, tap, fetch scheduling, timeout, retry, retirement and malformed pagination. Targeted analyzer passed with no errors/warnings (--no-fatal-infos), existing material deprecation info only. git diff --check passed.
- Manual local diff review completed; external Claude disabled. No public documentation or new spec rule required.
