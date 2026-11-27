# Validation and compatibility boundary

- No Claude calls. Local independent review is requested from the Electron main-runtime reviewer.
- Rust `cargo test -p baka-ffi --lib lx_v2_migration::tests -- --test-threads=1`: 14 passed, 1 ignored private-source probe.
- Rebuilt host DLL with `cargo rustc -p baka-ffi --lib --crate-type cdylib -- -C link-arg=/DEBUG:NONE`.
- Flutter local/URL/subscription import, upgrade and import-panel regressions: 12 passed, 1 skipped private-source probe.
- Synthetic unchanged sources cover direct eval, indirect eval, Function global lookup, constructor global lookup, shared global identity, saved settings after ambient env retirement and separate ordinary V2 context isolation.
- Actual private samples 3 and 4 initialized 5 sources in both Flutter and Electron. Samples 1 and 2 failed initialization in both native adaptation and exact old Electron baseline (missing navigator / update-gated initialization timeout). Placeholder old-version diagnostics were discarded. No sample source, endpoint secret or full errors were committed.
- Initialization/host tests do not establish live playback or device proof.

Only plugin compatibility changes and related contract/spec clarifications belong in this commit. Concurrent settings backup work is excluded.

Final adapter review by the independent consumer reviewer: no P1+ findings. Exact Flutter and Electron adapter bytes match; captured native timers prevent recursion, indirect eval/Function see only their isolated package context, current SDK settings survive lazy initialization. Supplemental VM checks do not replace native results.
