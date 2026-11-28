# Local review and validation

## Scope and review

Fixed the two native V2 media.license callers in playback and task-bound downloads to send {payload: request}. Reviewed all media.license occurrences under baka-ffi; explicit V2 entry dispatch already preserves caller-supplied envelopes. No plugin distribution, authentication, decryption, native ABI, Flutter UI, provider identity, timeout or refresh policy change.

No critical findings in the patch. Tests exercise actual QuickJS argument destructuring rather than a simulated Node handler: playback/download preserve the entire request including a nested payload field, refresh still receives entity/quality directly, wrong-owner and revoked-generation guards remain, and the HLS integration validates adamId, URI and key endpoint before returning its envelope. The prior fixtures ignored input and missed the contract mismatch.

## Commands and results

- Before production changes: `cargo test -p baka-ffi apple_ --lib`: 2 passed, 3 failed as expected (playback payload preservation, download payload preservation, HLS callback admission).
- After production changes: `cargo test -p baka-ffi --lib`: 503 passed, 0 failed, 17 ignored; 66.14 seconds. Existing unused baka_reload_plugins warning remains.
- `cargo build -p baka-ffi --lib`: passed; refreshed Windows debug DLL.
- `rustfmt --edition 2024 --check` on both changed Rust files: passed.
- `git diff --check`: passed.
- Original downloaded AM plugin 1.0.1, unchanged (SHA-256 f452489284d0462945ab9883ea761af233279fa3e0624d77fd4ce4153e7ca61b), executed through rebuilt baka_ffi.dll __playbackResolve: success in 3941 ms. FFmpeg decoded two seconds through the returned native local proxy, exit 0, 352800 PCM bytes, nonzero audio. User credentials, requests, resolved URLs and decoded data are excluded from Git. Raw probes remain in the local temporary directory.

## Limits and follow-up

The successful native probe still emits the previously reproduced Tokio worker panic during engine teardown: Cannot drop a runtime in a context where blocking is not allowed. This does not invalidate the successful source/PCM evidence but prevents claiming a clean full playback lifecycle. Runtime ownership cleanup is a separate issue and was not changed here.

No APK/device replacement, Android speaker playback, Apple build, XCTest or iOS device validation. The installed Android app still requires a rebuilt release before this code takes effect. Private ignored docs/IOS_STATUS.md was updated; the related status entry is included in this task archive without adding the pre-existing private document history. Existing iOS parity and free-account signing/renewal limits remain open.

External Claude analysis/review was not invoked, per the machine-wide user override. Local analysis/review used the V2 documentation, type declarations, actual plugin runtime and diff.
