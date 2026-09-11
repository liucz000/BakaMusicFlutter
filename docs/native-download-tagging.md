# Native Download Tagging

Downloaded metadata is written by `baka_write_download_tags` in the Rust FFI
library. Flutter only downloads the cover and sends a JSON request from a
worker isolate.

FLAC uses a streaming writer: metadata blocks are rebuilt, audio frames are
copied with a fixed 1 MiB buffer, and the result is flushed, synced, parsed
again, and atomically committed from a same-directory temporary file. The
source is never truncated during the operation. The audio payload hash is
checked before commit. A writer mutex serializes metadata commits and bounds
peak memory when multiple downloads complete together.

Other supported formats are copied to the same kind of temporary file and
tagged by Lofty 0.25.1 there. They also receive a tag readback check before
replacement. Failures remove only the temporary file and leave the downloaded
source untouched.

Run the focused checks with:

```text
cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib
flutter test test/download_postprocess_test.dart test/download_tags_ffi_test.dart
python scripts/test-download-tags.py --library baka_ffi.dll --large
```

The optional `--sample PATH` argument to the smoke script tests a copy of a
provided FLAC and never modifies the original.
