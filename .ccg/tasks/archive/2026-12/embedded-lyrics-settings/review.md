# Implementation and review

- Implemented shared-card settings, selection, drag/accessibility ordering, independent original/romanization timing, illustrative preview and transactional save feedback in Simplified/Traditional Chinese and English.
- Rust owns content selection, interleaving, absent-content fallback and serialization from retained repaired native lines. Existing export defaults and sidecar remain unchanged.
- Download preferences persist before publication, failed writes restore prior values, and queued jobs retain admitted snapshots. Pre-existing ledger/default users and old task imports preserve legacy output.
- Two local read-only cross-module reviews completed. Rust/UI review found one missing warning translation, now fixed. A second review caught local-first playback preferences being mistaken for past download use; migration now relies on prior download state only, with online/local playback-before-first-download regressions. Lead review added main-setting busy guards and a held-persistence widget regression to prevent stale-snapshot overwrites.
- External Claude calls skipped as explicitly required by the machine override; no external review claimed.

# Validation

- cargo test -p baka-plugin-host lyric_native --lib: 32 passed, 2 timing benchmarks intentionally ignored.
- cargo test -p baka-ffi embedded_lyrics --lib: 3 passed, including local/online ABI admission.
- cargo build -p baka-ffi: passed; host DLL refreshed for FFI tests, generated binary excluded from Git.
- Flutter combined suite (embedded_lyric_export, download_postprocess, workspace_download_postprocess, workspace_download_lyrics, embedded_lyric_preferences, download_default_quality, embedded_lyric_settings_page, app_page_transitions, secondary_navigation, adaptive_detail_workspace_transition): 64 passed.
- flutter test test/playback_settings_test.dart: 10 passed, including save-pending disable/commit/re-enable under the production settings widget.
- Scoped flutter analyze --no-fatal-infos over changed application/test files: exit 0, no errors/warnings. Remaining informational diagnostics are existing style hints and SDK material import deprecations; new test brace hint corrected.
- Real FLAC tag contents checked independently from generated LRC; task-owned cancel/retry also verified translation-only tags while sidecar retains original.
- UI tests cover actual drag, semantic reorder, missing selection, timing independence/latent values, save failure/retry, save completion during pop, and narrow large-text layouts in all three locales.
- git diff --check clean. verify-change scanner passed using CommonJS loader workaround for the installed skill's module packaging; scanner does not classify Dart and reports zero line counts, so scope and Dart changes were reviewed manually.
- README current configuration descriptions updated in place. No device/third-party player proof or APK build claimed.

# Limits

Cross-player word highlighting depends on the target playback application. Actual mobile-device visual/playback verification remains outside these host checks.
