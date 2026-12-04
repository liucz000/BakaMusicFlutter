# Local library FFI

Rust owns original-file recognition, metadata, identity and scan commits. Android
adapters supply authorized descriptors and bounded directory batches; Flutter owns
UI orchestration. Music is read from its original source without copying it.

## Explicit song removal

`removeAsset` removes an exact asset/track pair from the index while preserving
the original. Source-scoped exclusions prevent refreshes from restoring removed
entries; removing and adding the source again clears those exclusions.
`deleteAsset` deletes a directory original only through its live authorized root
and security scope, with identity and observation checks before file I/O.
For content providers, the OS adapter must verify deletion before calling
`completeExternalDeletion`. Cancellation and refused deletion preserve the index.
Successful removal updates favorites and playlist memberships; independently
indexed representations of the same file are reconciled by their own scans.

## Android MediaStore default scan

`mediaStoreStart` / `mediaStoreBatch` accept bounded system audio cursor rows
without opening originals during enumeration. Rust validates URI/volume/folder scope,
publishes system metadata, deduplicates OS-confirmed originals in global browsing,
and retains current richer native tags. Missing quality properties are parsed
from original descriptors in a bounded enrichment phase. Stable source/track IDs,
favorites, playlists and existing queue references are preserved. Successful
rescans mark omitted rows unavailable without pruning collections. Media content
URI resolution uses OS-authorized original descriptors and second-precision
index timestamps followed by full-stat read guards. SAF and direct Rust directory
scans remain explicit alternatives. See
[`ANDROID_MEDIASTORE_SCAN.md`](ANDROID_MEDIASTORE_SCAN.md)
for product behavior, authorization boundaries, limitations and validation.

## Android SAF observation recovery

A tree batch holds at most eight original descriptors. A size or modification-time
change during recognition or metadata reads invalidates the entire batch. Before
any index publication, Rust retries the same batch up to three total attempts,
refreshing observations and metadata and checking earlier files again after all
reads. Persistent changes return `local_library_document_changed` without advancing
the sequence or completing/pruning the scan. Unavailable/permission failures are
not retried by this recovery path. Grant scope and generation checks are preserved.

Diagnostics include attempt, batch entry index, check stage, size and modification
time before/after, but omit names, paths and provider URIs.

This addresses the manual-retry amplification seen in Android 0.4.6+2009 logs
(committed counts near 343/351). Those logs establish repeated observation-change
errors, but do not establish whether the originals actually changed or provider
metadata was unstable. Device verification with the reporting user's FLAC files
and provider remains pending. Three attempts are bounded recovery, not a guarantee
for files being continuously modified or a confirmed fix for all import stalls.

Validation (2026-11-16):

- `cargo test -p baka-ffi local_library:: --lib` from `rust/`: 62 passed.
- `D:\flutter\bin\flutter.bat test --no-pub test/android_document_tree_test.dart test/local_import_controller_test.dart`: 10 passed.
- `cargo fmt --manifest-path rust/Cargo.toml -p baka-ffi -- --check`: passed.
- Added regressions exercise transient FLAC changes, changes to an earlier batch
  member, bounded persistent failure preserving prior tracks, and unavailable
  documents failing immediately. These are host tests, not Android device proof.
- Manual review confirms no file writes, URI/path inference or authorization
  expansion in production changes. Generic skill scanners reported zero files
  for this Rust input; their empty reports are not security/quality evidence.
