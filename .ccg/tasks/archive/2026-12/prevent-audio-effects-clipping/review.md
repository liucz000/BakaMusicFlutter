# Local review

No blocking findings.

- The DSP previously hard-clamped the combined post-effect signal. Stacked EQ/reverb/hall output, compressor makeup gain, and loudness gain could reach that hard clamp.
- Added one linked output gain guard after effect processing. It reduces gain immediately when peaks exceed -1 dBFS and releases over 80 ms; bypass resets its state and remains sample-exact.
- The regression enables all five effect sections, checks finite output below the limiter ceiling, and compares single-buffer output with 514-sample chunks.
- The Android library target check includes the Android JNI path. It passed with the project's configured NDK compiler and archiver.

Validation:
- `cargo test -p baka-ffi audio_effects --lib` - 19 passed.
- `cargo test -p baka-ffi --lib` - 583 passed, 17 ignored.
- `cargo check -p baka-ffi --lib --target aarch64-linux-android` - passed.
- `rustfmt --check --edition 2024` on the changed Rust files - passed.
- `git diff --check` - passed.

No physical-device listening test was performed.
