# Local investigation review

No application source changes. External Claude analysis/review was skipped as explicitly required by the machine override.

- Darwin is selected in shared native preparation on iOS/macOS.
- AC-4 retains encoded primary and attaches a lazy Rust PCM compatibility source; preparation errors can retain the original without fallback.
- Initial and late fallback both require -11828, -11833 or -11821 and an owned native fallback. A successful silent source cannot trigger either path.
- Discovery skips HLS/DASH URLs; this is not universal AC-4 input coverage.
- AVPlayer is the output backend even for Rust-produced WAV. The UI infers system decoding when native metadata is absent. Its AC-4 MIME identifies input format, while session channel/rate data do not measure audible output.
- The screenshot is consistent with the encoded system path. It does not establish the failing device/build, original sample integrity or exact silence cause.
- Suggested next implementation is explicit iOS AC-4 Rust-first selection for supported inputs, with original-sample/device comparison before declaring a fix. No such implementation was requested or made.

Validation: Flutter audio_compatibility_test.dart passed all 10 tests. Native focused raw/MP4 PCM/seek regression passed (1 test). These Windows host checks do not verify iOS audible output.
