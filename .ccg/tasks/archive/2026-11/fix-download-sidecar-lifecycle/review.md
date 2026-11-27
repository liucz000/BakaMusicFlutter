# Download artifact lifecycle review

## Outcome

Local review completed; no remaining Critical or Warning findings. External Claude was never invoked, per the machine-wide user override.

- The ledger writes the cleanup intent with the accepted transfer checkpoint/event/command, then commits before filesystem deletion. A real deferred foreign-key COMMIT failure proves the receipt and original job state survive rollback.
- Best-effort filesystem failures retain retry intents without changing successful downloads. Restore, committed checkpoints/drain events, explicit discard/removal and close retry the queue. Removed jobs leave durable discard intent. Migration seeds historical completed/checkpointed jobs once without overwriting pending explicit discard.
- Normal cancellation retains resumable data. Explicit discard requires current revision and drained writers, and old discard generations cannot erase later progress. Flutter does not bypass native ambiguous-proof preservation.
- Ownership checks bound proof size, validate version/task owner/absolute sibling paths and preserve malformed, foreign, oversized and symlink groups. Final proof remains until dependent deletions succeed. Audio/lyrics are never targets of native cleanup.
- Tags, conversion, corrected extensions and collision suffixes do not require old audio fingerprints. Directory listings are shared per flush; ownership and file types are revalidated.

## Finding resolved

The first local review found that legacy 31-bit filename hashes can collide even between valid opaque IDs. Proofless discard now targets only the exact full-ID filename; historical hash names always require an owned proof. Added regression uses two independently colliding valid IDs and verifies foreign/unknown parts survive. Focused re-review found no remaining issues. Rust formatting feedback was also fixed.

## Validation

From `rust/`:

- `cargo test -p baka-ffi audio_download::cleanup::tests --lib`: 12 passed after the collision fix (initial implementation had 11).
- `cargo test -p baka-ffi download_coordinator::cleanup_tests --lib`: 11 passed.
- Final `cargo test -p baka-ffi cleanup --lib --quiet`: 27 passed (23 new lifecycle cases and 4 existing cleanup tests).
- Initial `cargo test -p baka-ffi --lib`: 480 passed, 17 ignored.
- Latest full run after the final collision fix: 482 passed, 17 ignored, 1 failed: `lx_v2_migration::tests::lexical_api_bindings_and_announcements_preserve_original_initialization`. The failure is in concurrent uncommitted LX initialization work outside this task; its error is `invalid redefinition of parameter name`. No unrelated source was edited for this task.
- `cargo build -p baka-ffi`: passed. Matching ignored host DLL installed; SHA256 compared with build output. No standalone ABI was added.
- Scoped `rustfmt --edition 2024 --check --config skip_children=true` for every changed Rust source: passed. Existing `baka_reload_plugins` dead-code warning remains.

Using `D:/flutter`:

`flutter test --no-pub --concurrency=1 --reporter expanded` with these 16 files: **51 passed**.

- test/native_download_coordinator_test.dart
- test/workspace_audio_download_test.dart
- test/workspace_audio_task_chain_test.dart
- test/workspace_download_postprocess_test.dart
- test/workspace_download_lyrics_test.dart
- test/workspace_download_startup_test.dart
- test/download_service_test.dart
- test/download_transcode_ffi_test.dart
- test/download_tags_ffi_test.dart
- test/download_lyric_ffi_test.dart
- test/download_postprocess_test.dart
- test/download_workspace_boundaries_test.dart
- test/ios_download_submission_test.dart
- test/ios_background_download_test.dart
- test/workspace_mv_download_test.dart
- test/mv_download_test.dart

`dart analyze lib/download/download_service.dart test/native_download_coordinator_test.dart test/workspace_audio_download_test.dart`: no errors/warnings; 17 existing informational lints. Scoped Dart formatting and whitespace checks passed.

## Gates and boundaries

`verify-change` and `verify-security` scripts ran from temporary CommonJS copies because the installed skill scripts inherit an incompatible machine-wide ES-module package setting. No installed skill was modified. Working-tree and final staged change analysis passed. The staged gate covered exactly 21 task paths, with informational README/config prompts satisfied by the module docs/task archive. The tool reports zero line totals and does not classify Dart source, so Git numstat and explicit scoped diff review supplemented it. The security scanner recognizes no Rust files (0 scanned); it is not evidence of Rust security coverage. Manual/local review checked parameterized SQL, post-COMMIT ordering, complete owner proof, deletion order, symlinks, hash collisions and generation fencing.

Audio transport README/DESIGN, private ledger README/DESIGN and shared receipt-retirement spec were synchronized. The private/ignored IOS_STATUS.md was updated; this archive and tracked ledger design carry the related status slice without adding its unrelated 318 KB history. No Swift, URLSession protocol, UI, local-source music-copy or export-inventory changes.

Host tests do not establish Android shared-storage, Apple linking/XCTest or physical-device behavior. Windows symlink setup can skip when the host lacks privileges. Unknown or ownerless historical artifacts are preserved; this is not a global JSON sweep. Existing MV/conversion publication-recovery and iOS parity/signing limits remain open.

## Git

The user restored Git during implementation. Initial baseline tree and recovered commit are retained in task.json. Commit scope is limited to this feature, its tests, related documentation/spec and this task archive; unrelated concurrent edits/staging are excluded. No push.
