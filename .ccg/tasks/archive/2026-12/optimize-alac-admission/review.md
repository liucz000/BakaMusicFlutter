# Local review and verification

## Change
ALAC admission originally requested bytes=0-0, obtained total length and strong ETag, dropped the body, then issued a second initial Range for parsing. Admission now requests the reader's existing bounded 256 KiB window and transfers that unread validated response to a fresh offset-zero RemoteReader. No extra cache or PCM allocation is introduced. Exact range/length/encoding validation remains in upstream; response ETag pins later reads. Existing short reads, 15-second body deadline, discovery byte budget and receiver cancellation apply to the seeded body.

## Measurements
Ran the new request-count regression against unchanged HEAD production files in a try/finally restoration script: ALAC16=2 requests, ALAC24=4; regression failed as expected. Restored working file bytes automatically. With the optimization: ALAC16=1, ALAC24=3. These are declared-codec preparation requests, distinct from the previous task's opaque-container discovery counts. Container seeks still issue required later ranges. No device latency/actual network-byte claim is made.

## Validation
- Complete `cargo test --manifest-path rust/Cargo.toml -p baka-proxy` passed: 127 tests, 9 explicitly ignored. RUST_MIN_STACK=16777216 is the existing Windows DTS host-test workaround, not a production stack change.
- Final alac_startup integration suite: 5 passed, including one additional cancellation test after the full suite, for 128 distinct passed tests covered overall.
- Tests cover 16/24-bit request counts; completion while unused initial body bytes remain gated; strong ETag change rejected during decoding; ignored Range, mismatched Content-Range, invalid length and encoded initial responses rejected; cancellation while metadata remains gated closes the origin body.
- Existing shared original/remote/Darwin PCM and seek comparisons pass in the complete suite; no Dart, JNI, Swift or public ABI change.
- Scoped rustfmt and git diff --check pass. Local reviewer found no Critical/Warning blockers; noted helper requires a fresh reader, satisfied by its sole caller. Requested cancellation coverage was added and passed.
- verify-change passes (generic suggestion to update README for a new test file is inapplicable; public usage unchanged). verify-quality passes on ALAC implementation and new integration file. Existing skill CommonJS compatibility workaround from prior task reused in temp files; skill source unchanged.

## Limits
Host validation is not Apple compilation, physical-device startup time or listening proof. Initial response ownership changes but the existing 256 KiB read window and discovery budget remain. No new music/PCM copies. Existing parity and signing/renewal limitations remain open. No external Claude calls. Existing lyrics.rs changes remain untouched and excluded.
