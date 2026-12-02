# Local review

- Replaced per-_lyric-call shapes.map(...).toSet() with one set created alongside _SceneText's existing immutable geometry. Membership values and iteration/drawing order are unchanged. Scene disposal/eviction releases the owning object; no global retention.
- Native cut mapping is fixed for the model and already underlies shapeBoxes/highlights. Palette/font changes rebuild the shaped scene. Set preserves duplicate collapse and unmatched -1 entries exactly.
- Nine actual morph frames captured from the original implementation and candidate were compared as RGBA pixels: all identical. Includes boundary times and backward seeks, with repeated timestamps exercised by the original regression.
- All 14 realtime PV tests plus the timed-glyph performance regression passed. Covers native recipes, shaping, complex scripts, frame fitting, controls, idle/pause and reduced motion. No change to native computation or render layers.
- Removed one mapping traversal and Set allocation per morph draw (including repeated trail draws); no device FPS/battery or measured CPU-time claim.
- Targeted analyzer passed with no errors/warnings (--no-fatal-infos); pre-existing material import deprecation info remains. git diff --check passed. Manual local review completed; Claude review disabled.
- Existing immutable shaped-geometry/cache spec applies; no new public documentation or rule required.
