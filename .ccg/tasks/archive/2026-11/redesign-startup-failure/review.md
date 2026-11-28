# Local review and validation

Implemented a standalone Miuix startup failure root, with no preference restore, player/workspace access or dynamic-color lookup. Passive system-bar styling avoids retrying failed platform startup calls. Copy includes error, stack, timestamp and environment. Export flushes native diagnostics, combines them with the current failure, and falls back to a current-error report after failure/malformed output/5-second timeout. Saving reuses BackupFileService. Cancellation and save/copy failure have distinct feedback; duplicate taps and disposal are guarded. Error details remain selectable.

Local read-only review: no Critical findings. Fixed pre-restore locale mismatch, removed ignored theme seed, and replaced active system-bar initialization with passive styling. Final review: no remaining material findings. External Claude was skipped under the machine-wide user override.

Validation (Windows, D:/flutter SDK):
- flutter test --no-pub test/startup_failure_page_test.dart test/startup_failure_test.dart test/app_log_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart: all 37 passed.
- New UI tests cover copy, flushed export, unavailable/malformed/stalled diagnostics, cancelled/failed save, duplicate taps, late disposal, clipboard fallback and a 12-combination Hans/Hant/en x light/dark x portrait/landscape matrix at 200% text scale.
- Real main() pre-frame preference failure verifies error page and delivered stack frames.
- Scoped Dart analysis: zero errors/warnings; four Material import deprecation infos consistent with the existing project SDK.
- Dart formatting and git diff --check passed.
- Host-rendered light/dark PNG previews visually inspected; preview fixture and PNGs remain under ignored artifacts/startup-failure.
- verify-change/verify-quality skill scripts cannot run directly under the host package type=module (CommonJS require error); copied .cjs runners also lose the relative shared.js dependency. These scripts did not provide a passing gate; local review, analyzer and tests are the validation evidence.

## iOS status for this commit
Shared Flutter UI and existing document-save bridge only; no new Swift/ABI. Implemented and host-tested, not Apple-built or device-verified. Android/iOS system save UI and actual device clipboard/export remain pending. Private docs/IOS_STATUS.md updated in place; existing parity and free-account signing/renewal limitations remain open. No device logs or credentials are committed. Underlying Null-to-String startup error is not diagnosed/fixed by this task.
