# Local implementation review

No external Claude calls were made. Prior local identity/recovery and scheduler design reviews informed the parent plan; this implementation was inspected locally and tested. No claim of independent external implementation review.

## Fixed findings

- Native path separator aliases could retain two SQLite connections; canonicalize the parent.
- Task ID/generation diagnostics were conflated; validate separately and allocate independent fixed-length IDs.
- Progress could win CAS against suspend/cancel; cancel producers and retry only revision conflicts.
- Dispatcher/dependency callbacks could outlive owner disposal; quiesce producers and retain command queue in owner zone.
- A redundant Dart save timer survived widget teardown; remove it now that Rust commits state.
- Capability errors incorrectly blocked both media kinds; preserve error scope and restrict capability blocks.
- Wrong/unverified resume content and source changes could reuse or reject the wrong publication; validator/receipt checks preserve verified prior files and restart safely.
- MV cancellation could delete a committed result; retain it and persist transfer checkpoints.
- New FFI export was absent from Apple retention inventory; regenerate header and RunnerTests.

## Validation

Flutter: 2428 passed, 12 skipped; final rebuilt-DLL adapter checks: 16 passed.
Rust core: 84 passed / 3 ignored; FFI: 418 passed / 16 ignored; V2 host contract: 7 passed.
Node contract: 5 passed and author fixtures passed. iOS build-tool host tests: 36 passed; 55-symbol ABI inventory passed. Dart analysis: no errors/warnings (existing deprecations remain).
Android arm64 native build and release APK passed. APK contains only arm64-v8a; packaged lib exports baka_download_coordinator. Bytes 25650013; SHA-256 7a3731f2e8c650616a24085bca2b4f306ccb1de556467f59cf6b95e6a033374e.

Module scans found required docs; their test-directory warning misses Rust tests.rs/adjacent coordinator tests. Generic quality/security scripts do not cover Dart/Rust adequately (0 Dart files; 2 ancillary FFI files); their empty findings are not language-aware proof. Manual review plus Dart analysis and native tests cover the changed source. CommonJS skill scripts were copied unchanged into an ignored task-local CommonJS package to avoid the machine home ESM configuration.

## Open parent gates / release limits

Full child-operation outbox/subleases; MV/conversion publication crash receipts; complete legacy identity/location and unknown-row recovery UI; HTTP/refresh/integrity shared budgets; 6000-song and real Android/Apple acceptance. Managed iOS remains foreground. No Apple compilation/XCTest/device or live-provider proof. These are explicitly tracked in DOWNLOAD_IMPLEMENTATION.md; do not label the complete P0 closed or deploy this as release evidence.

Source algorithms and ekey/lyric protocols remain plugin owned. No credentials, build outputs, caches or device diagnostics are included in this commit. Original old records/files are retained. Automatic approval rejected an attempted incremental-cache cleanup; no cache deletion occurred.
