# Track duration parsing parity

## Contract (2026-10-12)

Reference: sibling repository `D:/Github/Music/BakaMusic`,
`src/common/media-util.ts:getNormalizedDuration` and
`src/common/time-util.ts:parseDurationSeconds/secondsToDuration`.
This is source-level parity, not evidence of running the reference app.

- Seconds candidates, in order: `duration`, `interval`, `DURATION`,
  `_gitcodeData.duration`. Numeric strings and `mm:ss` / `hh:mm:ss` are supported.
- Milliseconds candidates, in order: `dt`, `durationMs`, `duration_ms`.
- Invalid candidates fall through; zero is valid. Never infer units from magnitude:
  `duration: 10800` means three hours, not 10.8 seconds.
- Keep millisecond precision in the Flutter/native domain instead of flooring
  metadata to whole seconds as the desktop millisecond fallback does. Reject
  non-finite, negative and values exceeding the shared safe integer millisecond range.
- Preserve original plugin fields when constructing subsequent plugin requests.
- Labels include hours rather than wrapping at 60 minutes. Audio-reported duration
  still takes authority after loading: preview files and different versions can
  legitimately differ from search metadata. Do not conceal that by freezing duration.

## Implementation and validation

Rust `baka-core::duration_ms_from_metadata` owns the native numerical contract;
native playback matching uses it. Dart `Track.fromJson` mirrors the contract at
the JSON/UI boundary, including saved metadata that does not pass through a new
plugin request. Both consume `test/fixtures/track_duration.json` in regression tests.

Run with the shared Flutter SDK and the workspace-required Rust toolchain:

```powershell
D:/flutter/bin/flutter.bat test test/models_test.dart test/player_time_labels_test.dart test/playback_loading_test.dart test/backup_v3_test.dart
D:/flutter/bin/flutter.bat analyze lib/data/model/models.dart lib/player/player_time_labels.dart test/models_test.dart test/player_time_labels_test.dart test/playback_loading_test.dart
cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-core
cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi policy_preserves_quality_order_and_duration_contract
```

The handler regression verifies correct metadata before audio loading, an unchanged
269-second measurement, and an authoritative different measurement. These are host
tests, not device proof. A real QQ-plugin/device playback comparison remains separate.

Results for this commit: 48 Flutter tests passed; targeted Flutter analysis found
no issues; 64 baka-core tests and the native playback policy regression passed.
The default Rust 1.93.1 toolchain cannot compile this workspace; validation used
the already installed 1.99.0 toolchain without changing workspace requirements.
The native test build reports two existing unused-function warnings in
`video_download.rs`, outside this change.
