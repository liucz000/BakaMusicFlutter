# Local review

## Root cause and fix

Both reported startup failures reproduced before edits. The shared fake resolver returned file:///original-local.wav. Unified native source preparation now opens and validates local files, and that URI is invalid on Windows. The real playback error was RustBridgeException: playback_source_invalid_url. Autoplay therefore never reached play(), and manual playback never installed an initial position. Saved position assertions before playback already passed.

Four workspace test fixtures used the same invalid source. They now resolve the existing real FLAC fixture through File.absolute.uri. Native preparation and validation remain enabled. Startup failure reporting retains the three-second deadline and now includes the actual playback error; explicit playback also asserts no error.

The drafts test also assumed the installed URL equals the original file URI. The prepared source is an owned local stream, so this test now reads the installed stream and compares all original audio bytes. Its HTTP client uses a direct connection and bypasses only Flutter's blanket test HTTP override, following the existing local playback test pattern. The client is closed in finally. Queue ownership, position, autoplay, cancellation and retry assertions remain intact.

## Review result

No blocking findings. No production code changed. All edits belong to fixture compatibility with native original-file preparation. Existing unrelated Rust lyrics edits remain excluded. External Claude review was skipped per the machine-wide instruction.

## Validation

- Flutter analysis of all four edited test files: passed, with one existing informational material import deprecation in workspace_queue_panel_test.dart.
- Flutter regression run: 31 tests passed across 15 files. Includes all six startup variants, workspace drafts/lifecycle/panel, both online local-presentation restore variants, artwork restore, playback position restore, local media editing and local song actions.
- Installed local stream returned HTTP 200 and bytes identical to the FLAC fixture.
- git diff --check passed.
- Host tests only; no device validation required or claimed for these test-fixture edits.
