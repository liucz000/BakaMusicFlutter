# Local review and validation

## Scope and implementation

Optimized demonstrated remaining post-0.6.0 startup costs after the already-delivered MP4 prefix retention, restored-queue hydration deferral and declared ALAC admission-response reuse. Those earlier fixes are baseline behavior, not changes from this task. No external Claude invocation was made.

- b75bf92: reserve local audio resolution after required binding/original-write barriers but before selected-track publication and optional lyric consumers. Publish selection while preparation is pending; retain online concurrency and stale-selection cleanup.
- 07127d8: consume generic MP4 discovery's parsed ALAC format to produce a compact validated layout, then share existing registration. Reuse the unread bounded initial response and retain length/strong-ETag fences. Do not retain decoder bodies or introduce a persistent cache.

The user's pre-existing local_library/lyrics.rs modification was excluded from staging and preserved byte-for-byte, SHA256 395A5E7F56D74F1C64CDEFB998B6537412EAB406E52EA888110D1F2EDAF4DDD8. Ignored native binaries and private design/iOS status documents are not published.

## Controlled baseline failures and measurements

The local-startup regression was run against the original ordering and failed: first serialized access was lyric instead of audio. The candidate resolves the authorized original, reads actual source bytes and invokes play while the selected track's lyric access remains gated. It also holds preparation for a different second track, verifies immediate identity/title publication, supersedes it, and verifies that its source never installs and its retired lease returns 404. The sink is fake. Previously running lyric work may still delay a later selection; this fixes the selection's own optional consumers entering first.

The new complete opaque-source ALAC regression was run against unchanged production and failed its optimized expectations with measured 4/7 requests. Candidate measurements are:

| Preparation fixture | Baseline requests | Candidate requests |
| --- | ---: | ---: |
| Opaque ALAC16 | 4 | 3 |
| Opaque ALAC24 | 7 | 4 |
| Declared ALAC16 | 1 | 1 |
| Declared ALAC24 | 3 | 3 |

Actual opaque16 ranges: baseline 0-41, 0-60656, 59784-60656, 0-262143; candidate 0-41, 0-262143, 59784-60656. Actual opaque24 ranges: baseline 0-41, 0-262143, 297123-297983, 231587-297983, 0-262143, 231587-297983, 0-262143; candidate retains the first four only. The initial 42-byte magic sniff is unchanged.

## Native validation

- Unchanged production baseline: `cargo test --manifest-path rust/Cargo.toml -p baka-proxy --test shared_alac --test alac_startup -- --nocapture`: 7 passed.
- Final release focus: `cargo test --manifest-path rust/Cargo.toml -p baka-proxy --release --test alac_startup --test shared_alac -- --nocapture`: 14 passed.
- Final release discovery unit tests: `cargo test --manifest-path rust/Cargo.toml -p baka-proxy --release --lib probe::tests -- --nocapture`: 2 passed.
- Complete candidate proxy suite: `cargo test --manifest-path rust/Cargo.toml -p baka-proxy`: 135 passed, 9 explicitly ignored for external samples/manual conditions, no failures.
- FFI: `cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib local_playback_tests -- --test-threads=1`: 3 passed. Broader `--lib playback_tests -- --test-threads=1`: 22 passed, including those same 3 local cases; these are not 25 distinct tests. The existing unused baka_reload_plugins test-build warning remains.
- `cargo build --manifest-path rust/Cargo.toml -p baka-ffi --lib`: passed. Built and runtime host DLL SHA256 match: 02B081EBC30BA8C5CE681A6CC8B39EE3A3E14E0870AE3D477E123DAB4D15DC73. The ignored binary is not committed.
- Scoped rustfmt and staged whitespace checks: passed. RUST_MIN_STACK=16777216 is the existing Windows DTS test-thread workaround, not a production stack change.

Coverage includes unchanged local/online/Darwin PCM and arbitrary ranges, parent retention, malformed Range/length/encoding, unavailable discovery origin, non-ALAC admission behavior, ETag changes during discovery/decoding, readiness without unused body-tail completion and caller cancellation closing a required-metadata body. Budgets and deadlines remain bounded.

Discovery pins an observed strong ETag. Failure before codec identification retains the prior best-effort unchanged-source behavior, including a pre-identification entity mismatch; this is not universal hard rejection. Once ALAC is identified, Range support is still required. Final registered sessions retain the original If-Match fence. Darwin encoded-primary/native-fallback policy is preserved; no Apple execution is implied.

## Flutter and integration validation

- Initial focused suite: 17 passed across local_playback_startup, local_playback, playback_loading, workspace_player_lifecycle and local_track_media_editor using the existing DLL.
- Review strengthened the different-track early-publication assertion. The final new regression passed, and scoped Flutter analysis of the changed Dart files reported no issues.
- Adjacent existing-DLL suite: 28 passed across audio_compatibility, playback_quality_scope, local_player_artwork_restore, android_original_music, playback_metadata_lifetime and playback_lyric_lifetime.
- Rebuilt-DLL integration: `D:/flutter/bin/flutter.bat test --no-pub test/local_multichannel_playback_test.dart test/local_playback_startup_test.dart test/local_playback_test.dart test/playback_loading_test.dart test/workspace_player_lifecycle_test.dart test/local_track_media_editor_test.dart test/audio_compatibility_test.dart test/playback_lyric_lifetime_test.dart --reporter expanded`: 38 passed. These overlap earlier suites and are not additive distinct coverage. Real native preparation and lease behavior are exercised with a fake platform audio sink.

## Review and quality findings

Independent local production/test review found no remaining Critical or Warning issues. The earlier different-track publication test weakness was corrected, as was an unused test import. The native comparator comment now describes an unoptimized-reader comparison rather than claiming an unchanged full original algorithm.

The quality checker passed on scoped baseline and candidate snapshots: 0 errors and the same one pre-existing file-length warning; no new warning category. The staged change checker passed. Its numstat and Dart classification are limited, so actual staged diffs and file lists were reviewed directly. No unrelated settings, navigation, ABI, dependencies or provider behavior was changed. Shared coding conventions were updated for both demonstrated ordering/ownership rules.

## Evidence limits and follow-up

Request counts and gated host tests demonstrate reduced preparation work. They do not establish transferred-byte savings, memory/RSS changes, device startup milliseconds, audible behavior or whole-app performance percentages. No APK, Apple build, simulator/device execution or listening result was produced. Existing iOS parity and free-account signing/renewal limitations remain open. Device first-sound timing under controlled network conditions is separate follow-up validation.
