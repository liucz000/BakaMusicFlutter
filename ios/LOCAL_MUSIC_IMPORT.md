# Copied local music: duplication repair

Status (2026-11-16): implemented in this commit; Apple build, XCTest and device
verification are pending. This closes the host regression for the existing P0
import/delete/reimport journey, not overall iOS or local-music acceptance.

Each picker formerly published a fresh UUID batch. Removing the source removed
only its index, so copying the same 26 files again indexed all 52 retained files.

- The Swift Files adapter compares staged sandbox files with retained copies and
  earlier files in the same selection. Identical bytes are not published again.
  Originals are never changed. Publication remains atomic for the entire batch.
- Rust uses streaming SHA-256 only for `ios-music-copies-v1` scans, retaining one
  indexed file per byte identity. Original directory sources retain path identity.
  Indexed members with favorites/playlists are visited first, within scan budgets.
- A completed scan merges duplicate favorites and playlist memberships before
  pruning duplicate index rows, in one replayable transaction. Failed/cancelled
  scans do not prune. Old physical copies are retained; this is not disk cleanup.
- Matching is byte-for-byte: same names with different bytes remain separate;
  renamed identical copies coalesce. Retagged/re-encoded audio remains distinct.
  Hashing runs on the native worker with bounded buffers; cancellation remains
  between files, so a large audio file can delay the next cancellation boundary.

Windows host validation:

- `cargo test --manifest-path rust/Cargo.toml -p baka-local-library --locked`:
  89 passed, one existing manual benchmark ignored. Includes four batches of 26,
  source removal/re-registration, stable identity, distinct bytes, external-source
  isolation, favorite/playlist transfer and failed-final-transaction retry.
- `cargo clippy --manifest-path rust/Cargo.toml -p baka-local-library --all-targets
  --locked -- -D warnings`: passed (existing workspace manifest warning remains).
- `cargo build --manifest-path rust/Cargo.toml -p baka-ffi --locked`: passed.
  Refreshed the ignored root DLL before running the actual C ABI/worker tests;
  the added copied-audio test rejects the older DLL.
- `D:/flutter/bin/flutter.bat test --no-pub test/ios_music_directory_test.dart
  test/local_directory_import_test.dart test/local_import_controller_test.dart
  test/local_music_session_test.dart test/local_library_service_test.dart`:
  39 passed. Targeted Dart analysis passed.
- `python -m unittest scripts.test_ios_shell`: 16 passed.

Added `testMusicCopiesReuseBytesAcrossBatchesAndNamesWithoutMergingDifferentAudio`
to Runner XCTest; it has not run on this Windows host. Next Apple gate: build and
run XCTest, then repeat 26-file import, source removal, repeated selection, rescan,
relaunch, partial selection and copy failure on a signed iPhone build. Verify
counts, playback and favorites/playlists. Existing iOS parity work and free-account
signing/renewal limits remain open; no IPA or device proof is claimed here.
