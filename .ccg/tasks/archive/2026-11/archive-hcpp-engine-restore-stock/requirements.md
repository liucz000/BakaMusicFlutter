# Requirements

- Adopt the official shared Flutter SDK and explicit HCPP-off release scheme.
- Preserve a recoverable archive of the built experimental Flutter engine,
  exact patch/build integration and provenance before removing build material.
- Reclaim the custom engine's large source, build and diagnostic intermediates;
  measure actual storage before and after and distinguish WSL virtual disk space
  from reclaimed Windows host space.
- Keep D:/flutter, application sources, user music/data and unrelated shared
  SDK/toolchain caches intact. Verify absolute targets before any deletion.
- Validate restored release scripts and the HCPP-off policy; archive task records
  and make one coherent local commit without pushing.
- External Claude calls remain prohibited. Use local review and checks.
