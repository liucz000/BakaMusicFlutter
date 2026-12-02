# E-AC-3 device fallback validation

1. Reproduce the forced Dolby fallback on the connected Android device and retain the exact source preparation failure.
2. Inspect the flattened MP4 edit list and identify how its zero-duration entry maps to the remaining coded media.
3. Materialize the remaining edit duration while preserving the leading priming offset; make the Rust reader validate that timeline and omit the priming frames from PCM.
4. Add host regressions for the nonzero media offset, duration rounding, replay ranges and rejection of other timeline edits.
5. Run the proxy tests and clippy, force the selected track through Rust on device, and inspect the actual AudioTrack input.
6. Restore the temporary test-only Dart changes, rebuild/install the system-first ARM64 release, then commit and archive the task.
