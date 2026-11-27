# Local review

## Root cause and correction

Both Settings export actions iterate `RustBridge.installedPlugins`. After the V2 cutover these records have `id`, not `platform`; the old version lookup null-asserted `p['platform']` before either destination could receive a payload.

Export now reads `installedPluginInfo(id)`, which also retains metadata for disabled packages. Missing version metadata uses the valid `0.0.0` fallback rather than an empty version that backup validation would drop. URL-less installations remain excluded by the existing URL-only format, and URL access is null-safe. No backup schema, restore behavior or cloud admission changes were needed.

## Validation

- Before the fix, both new Settings widget tests reproduced the exact user-visible `Null check operator used on a null value` export failure.
- After the fix, actual local file output and native WebDAV MKCOL/PUT to a loopback server passed. The tests verify active and disabled plugin versions, omission of URL-less plugins, favorites, playlists and distinct integer/string song IDs, as well as restored button availability.
- `D:/flutter/bin/flutter.bat test test/settings_backup_test.dart test/backup_v3_test.dart test/backup_file_service_test.dart test/workspace_cloud_backup_test.dart test/workspace_webdav_test.dart test/playlist_order_test.dart test/playlist_sync_test.dart test/playlist_import_storage_test.dart test/playback_settings_test.dart --reporter expanded`: 43 tests passed.
- After making fixtures independent of test order, `D:/flutter/bin/flutter.bat test test/settings_backup_test.dart --reporter expanded --test-randomize-ordering-seed=123`: both tests passed with WebDAV running first.
- `D:/flutter/bin/flutter.bat analyze --no-pub --no-fatal-infos lib/features/settings/settings_page.dart test/settings_backup_test.dart`: no errors or warnings; one existing `flutter/material.dart` deprecation info in Settings.
- Dart format and staged `git diff --check` passed.
- `verify-change` staged analysis passed with no reported issues. The installed script requires CommonJS but inherits a machine-level ES module setting; ran unmodified copies of the script and shared helper in a temporary CommonJS package. Its classifier omits Dart and staged line counts, so the complete staged Dart diff and test coverage were also reviewed manually.

## Scope and limits

- No Critical or Warning findings in the scoped local review. External Claude analysis/review was skipped as explicitly required by the machine-wide user override.
- Host tests use the existing Rust DLL. No Android/iOS device verification or APK build was performed for this fix.
- Existing unrelated documentation and Rust changes are excluded from the repair commit.
- No new non-obvious project convention was identified; existing, concurrently edited shared specs were left untouched.
