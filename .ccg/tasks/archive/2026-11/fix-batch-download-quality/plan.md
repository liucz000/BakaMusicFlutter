# Plan

1. Trace persisted settings, batch initialization, queue admission/retry and native media failure handling.
2. In parallel, implement download preference/service regression coverage and settings/batch UI regression coverage with disjoint file ownership.
3. Integrate localization and any narrowly necessary native fixes; run targeted Flutter/native checks and review the complete diff.
4. Record results and remaining device-verification limits, archive the task, inspect staging and create an atomic commit.

## Ownership
- Service worker: lib/download/download_service.dart; test/quality_download_ffi_test.dart; test/download_quality_policy_test.dart; any new test/download_default_quality_test.dart.
- UI worker: lib/features/settings/settings_page.dart; lib/widgets/batch_download_sheet.dart; test/batch_download_sheet_test.dart; test/quality_preference_test.dart (only if needed).
- Lead: Rust changes if required, localization catalogs, task records, integration and final review.

## Shared interface
DownloadSettings.preferredQuality (validated String, legacy default master); DownloadService.setPreferredQuality(String) persists before publishing. Batch reads DownloadService.instance.settingsNotifier.value.preferredQuality. Explicit batch selection is temporary.

## Implementation decisions
- Added native retry request allowlist (audio requestedQuality/qualityPolicy), revision/drain guards and a transferred-audio quality-change guard. This native durable API change raises risk to high; independent local review replaces prohibited external Claude review.
- Per-song quality metadata filters native download candidates only. Full native regressions caught that search metadata is intentionally partial during playback. Keep ordinary playback and generic plugin_media routing unchanged.
- Task-owned download source admission checks the frozen selected resolver/provider catalog. Unknown/empty metadata stays unknown; only explicit quality absence or typed provider quality failures advance fallback.
- Preserve actualQuality across retry/restart so newly resolved qualities cannot resume bytes from a different quality.

## Integration follow-up

The first full Flutter run exposed the existing landscape sheet fixture needing real DownloadService initialization after the default-quality dependency was introduced. The UI worker owns test/landscape_overlay_test.dart for this follow-up: preserve lazy selection and rotation checks, initialize/clean up the service, and verify a short-landscape temporary quality override leaves the saved default intact. Production behavior does not need a fallback to an uninitialized service.
