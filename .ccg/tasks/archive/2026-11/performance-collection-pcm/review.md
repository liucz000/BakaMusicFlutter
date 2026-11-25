# Self-review

Self execution follows the user's standing override that Claude is unavailable. No external-model review or delegation claimed. Applicable guide and source module docs read; local search follows prior semantic-search 401 failures.

## Collection semantics
Borrowed strings point into the parsed request only during resolve. Hash sets, order slots and position maps use string contents as before; no references escape the owned JSON result. Loaded duplicate indices remain last-wins; saved/unloaded/hidden positions and filtered moves are unchanged. Invalid borrowed-deserialization cases use the original owned parser for exact diagnostics. Alphabetic labels/limits and FFI ABI unchanged. Frozen-original random/error comparisons and original-input pointer checks pass.

## PCM ownership and packing
The helper emits only requested output bytes into one owned response Vec. Same-sample slices, empty EOF, unaligned prefixes/tails, PCM8 unsigned conversion and 16/24/32 little-endian bytes match frozen original exhaustively. Sender ownership/backpressure, packet gap checks, RIFF padding, original file/provider bounds and revocation remain unchanged. Interleaved i32 scratch is reused per worker/local reader and never a full-track copy. Capacity can remain until reader close; no lower paused-RSS claim. No new unsafe code or dependencies.

## Validation
- Collection manual probe: five passed including timing; 50,000-row native resolve 62,861 -> 26,279 us in host test profile. Excludes outer FFI/Dart JSON conversion, not a device UI claim.
- FFI full lib: 400 passed / 15 ignored. Complete proxy suite: 90 passed / seven ignored. Process-local 16 MiB Rust test stack and incremental=0 are restored after commands.
- Two PCM byte comparisons plus ignored timing passed as optimized standalone tests on Windows and Android (22041216C / Android 17). Android full PCM16/24 pack times 31,329/32,714 -> 4,720/5,630 us per 200 packets. This is packing only; compressed reads and decoding still occur.
- Rebuilt host DLL, backed up old one, verified source/copy hashes, and ran complete Flutter suite with new DLL: 2399 passed / 12 skipped / zero failures.
- Dart lib/test analysis, rustfmt, diff whitespace and all-target native clippy pass. Clippy warnings are in unchanged code. Quality scan of five selected source/test snapshots reports only existing flac.rs size/line-length findings. New helper/references introduce none.

## Build maintenance
Disk exhaustion initially stopped compilation. Manual recursive cache cleanup was tool-policy blocked; Cargo's scoped package clean safely removed 11.7 GiB. No source or dependency files removed. Standalone generated PDB named NONE was verified by its MSF header and moved to ignored artifacts. Binaries/backups/logs excluded from commits.

## Disposition
No unresolved findings in changes. Implementation commits 4c30b05 (collection borrowing) and 4ceb4d8 (packet scratch/direct ranges). No APK install or push. No device app-FPS, full decode-speed, battery, or iOS device claims.
