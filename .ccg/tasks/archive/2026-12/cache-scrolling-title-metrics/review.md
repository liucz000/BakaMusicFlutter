# Local review

- Scope: one-entry scrolling title Size cache; no native TextPainter/paragraph retained. Key includes title, merged style, direction, scaler and locale. Width remains outside measurement because this paragraph is measured unconstrained; width still participates in animation configuration.
- System font changes invalidate the key and rebuild; disposal removes the listener. Updated measured geometry participates in scroll reconfiguration.
- Baseline test observed 80 scaler calls over 20 unchanged parent builds; candidate observes 40 (the remaining calls calculate speed/gap). Eliminates one extra paragraph layout per unchanged build. No claim about device FPS, total CPU or battery.
- 79 tests passed across title and real player landscape suites, including loop seam pixels, bidi, reduced motion, large text, local/online, classic/immersive, rotation and playback retention. System-font invalidation and post-disposal font events covered.
- Targeted analyzer passed with no errors/warnings using --no-fatal-infos; existing material import deprecations remain. git diff --check passed.
- Existing text-metric cache spec already requires bounded keys, system-font invalidation and prompt paragraph disposal; no new spec or public documentation needed. External Claude disabled; local code review performed.
