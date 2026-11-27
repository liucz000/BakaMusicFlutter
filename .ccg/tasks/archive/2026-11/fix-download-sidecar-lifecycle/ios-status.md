## 2026-11-28: Shared download artifact retirement (implemented; Apple/device verification pending)

Shared Rust/Dart changes keep publication recovery receipts until the native
ledger commits a transfer checkpoint, then retire task-owned partials and proofs
through a persistent retry queue. Explicit discard/removal waits for writer exit;
ordinary cancellation retains resumable data. No Swift, standalone ABI or
URLSession protocol change was introduced. Host validation in this commit:
23 cleanup regressions passed (27 tests with the broader cleanup filter), native
build passed, and all 51 Flutter download regressions across 16 files passed.
Scoped Dart analysis had no errors/warnings and 17 existing informational lints.
The earlier full FFI run passed 480 tests with 17 ignored; the latest full run
passed 482 with 17 ignored and failed one concurrently edited LX initialization
test outside this change (`lexical_api_bindings_and_announcements_preserve_original_initialization`).
Local review resolved a historical filename-hash collision risk. Apple build,
XCTest and physical-device verification remain pending, together with the
existing parity and free-account signing/renewal gates. Scoped evidence is
archived with `fix-download-sidecar-lifecycle`; the living status remains private.
