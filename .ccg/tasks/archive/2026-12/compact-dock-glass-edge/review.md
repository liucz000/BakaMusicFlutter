# Local review

No Critical/Warning findings. External Claude was not invoked per the user's machine override.

The compact action had its live GlassDockSurface but its selected inset used a separate fill-only decoration. It omitted the expanded selected capsule's white .7px border at .24 alpha. Both now use the same glassDockSelectionDecoration, including .07 theme-aware fill, border and radius. Expanded press stretch/shadow is preserved. Tint and border alpha remain multiplied by transition opacity without placing backdrop capture inside an Opacity layer.

Regression additions compare actual expanded/compact decorations and sample rendered border/interior brightness in light/dark themes. Existing opacity endpoint pixel continuity, press overflow, interrupted geometry, reduced motion and real player progress tests are retained. No new animation controller or backdrop filter.

Targeted analyzer: no errors/warnings; three existing material.dart SDK deprecation infos. git diff --check passed. Device appearance/FPS not verified.

Validation completed: 106 regressions passed in the initial eight-file run; two native-fixture setups were blocked by a stale local DLL (new Dart installed-version call absent from that DLL), with one dependent teardown error. Rebuilt cargo build -p baka-ffi --release successfully and replaced the ignored local DLL; reran dock_player_morph_test.dart and secondary_navigation_test.dart: all 5 tests passed. Total 111 relevant tests passed across completed runs. No native source or binary is part of this fix. No device proof claimed.
