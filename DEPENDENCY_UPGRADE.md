# Pub dependency refresh

## 2026-11-16

Updated all 28 packages resolvable with the shared Flutter 3.47.7 / Dart 3.13.5
SDK. Raised the four changed direct dependency constraints in `pubspec.yaml`;
`pubspec.lock` records the resolved versions and package checksums.

| Package | Previous | Updated |
| --- | --- | --- |
| archive | 4.5.2 | 4.7.1 |
| cached_network_image | 4.0.6 | 4.0.7 |
| cached_network_image_platform_interface | 5.0.3 | 5.0.4 |
| cached_network_image_web | 2.0.4 | 2.0.5 |
| code_assets | 2.1.0 | 2.2.0 |
| cupertino_ui | 1.1.5 | 1.1.6 |
| flutter_cache_manager | 3.4.6 | 3.5.0 |
| image | 4.12.0 | 4.13.1 |
| image_picker_ios | 0.8.13+14 | 0.8.13+15 |
| jni | 1.1.1 | 1.1.2 |
| material_ui | 1.9.0 | 1.11.0 |
| native_toolchain_c | 0.19.5 | 0.19.6 |
| objective_c | 9.6.2 | 9.6.4 |
| octo_image | 2.1.3 | 2.1.5 |
| permission_handler_apple | 9.6.4 | 9.6.5 |
| permission_handler_windows | 0.2.2 | 0.2.4 |
| shared_preferences_android | 2.5.4 | 2.5.5 |
| shared_preferences_foundation | 2.6.1 | 2.6.2 |
| sqflite | 2.4.5 | 2.4.6 |
| sqflite_android | 2.4.5 | 2.4.6 |
| sqflite_common | 2.5.14 | 2.5.17 |
| sqflite_common_ffi | 2.4.5 | 2.4.7 |
| sqflite_darwin | 2.4.4+1 | 2.4.6 |
| sqflite_platform_interface | 2.4.3 | 2.4.4 |
| sqlite3 | 3.8.0 | 3.9.1 |
| synchronized | 3.5.0 | 3.6.1+1 |
| video_player_android | 2.12.2 | 2.12.4 |
| video_player_avfoundation | 2.12.3 | 2.12.4 |

Reviewed the updated packages' published changelogs. Notable changes include
[cache resizing and animated-image preservation](https://pub.dev/packages/flutter_cache_manager/changelog),
[image decoder bounds/checksum checks](https://pub.dev/packages/image/changelog),
[SQLite transaction and error handling](https://pub.dev/packages/sqflite_common/changelog),
and [multi-engine preferences registration](https://pub.dev/packages/shared_preferences_android/changelog).
Apple picker and video event-channel implementations also move generated/native
code to Swift. These release notes describe upstream changes, not device proof.

### Remaining constraints

`flutter pub outdated --json` reports exactly the five packages below. Each
current version equals its upgradable and resolvable version. The constraints
were checked against the installed packages' actual pubspecs.

| Package | Retained | Latest | Constraint |
| --- | --- | --- | --- |
| cupertino_icons | 1.0.9 | 2.0.0 | Pinned Miuix requires `^1.0.8`. |
| dynamic_color | 1.9.0 | 2.1.0 | Pinned Miuix requires `^1.9.0`. |
| cross_file | 0.3.5+5 | 0.4.0 | file_selector_platform_interface requires `^0.3.0`; image_picker_platform_interface requires `^0.3.1+1`. |
| material_color_utilities | 0.13.0 | 0.13.1 | Flutter SDK pins `0.13.0`. |
| test_api | 0.7.12 | 0.7.15 | flutter_test SDK pins `0.7.12`. |

The tested Miuix Git revision, vendored audio patches and SDK versions are
preserved. No dependency overrides or upstream-constraint edits were introduced.

### Validation

- `flutter pub get --enforce-lockfile`: passed.
- `flutter analyze --no-pub --no-fatal-infos`: passed with the same eight
  pre-existing informational lints in vendored just_audio as before the update.
- `flutter build apk --debug --no-pub --target-platform android-arm64 --split-per-abi`:
  passed (Gradle 60.5 seconds).
- `flutter build apk --release --no-pub --target-platform android-arm64 --split-per-abi`:
  passed (Gradle 97.3 seconds), including the updated JNI/preferences release path.
- ZIP inspection of both APKs: native libraries occur only under `lib/arm64-v8a/`.
- `flutter test --no-pub --concurrency=1 --reporter expanded` with the 43 files
  below: final run passed all 263 tests (81 seconds, exit 0).
  The first run passed 262 tests and
  failed one iOS download test during service teardown; the isolated recheck
  passed. No application or test source was changed to address that timing result.

The selected 43 test files cover the three required navigation transition
regressions, artwork decoding/caching, appearance/settings, SQLite migrations
and isolate access, backups, queue persistence/restoration, local collections,
iOS download/audio/directory contracts, MV playback and Android/SDK contracts.
Local logs and the exact selected command are under the ignored
`artifacts/dependency-upgrade-2026-11-16/` directory.

Reproduce the focused suite with these arguments (shell line continuation shown):

```sh
flutter test --no-pub --concurrency=1 --reporter expanded \
  test/app_page_transitions_test.dart test/secondary_navigation_test.dart \
  test/adaptive_detail_workspace_transition_test.dart \
  test/artwork_palette_test.dart test/artwork_cache_test.dart \
  test/local_artwork_resolver_test.dart test/track_artwork_file_test.dart \
  test/media_artwork_publisher_test.dart test/library_artwork_pagination_test.dart \
  test/floating_player_artwork_test.dart test/system_theme_colors_test.dart \
  test/appearance_test.dart test/appearance_customization_test.dart \
  test/appearance_photo_picker_test.dart test/theme_wallpaper_test.dart \
  test/wallpaper_settings_test.dart test/settings_keyboard_layout_test.dart \
  test/backup_v3_test.dart test/backup_file_service_test.dart \
  test/playlist_import_storage_test.dart test/playlist_isolate_test.dart \
  test/playlist_order_migration_test.dart test/playlist_sync_migration_test.dart \
  test/queue_progress_persistence_test.dart test/workspace_upgrade_store_test.dart \
  test/playback_settings_test.dart test/playback_restore_test.dart \
  test/workspace_queue_drafts_test.dart test/workspace_player_lifecycle_test.dart \
  test/local_collection_stability_test.dart test/local_collection_detail_test.dart \
  test/ios_player_audio_events_test.dart test/ios_audio_route_test.dart \
  test/ios_ac4_playback_test.dart test/ios_download_submission_test.dart \
  test/ios_background_download_test.dart test/ios_music_directory_test.dart \
  test/mv_playback_controller_test.dart test/mv_player_surface_test.dart \
  test/mv_options_test.dart test/mv_media_session_test.dart \
  test/android_audio_dependencies_test.dart test/flutter_build_sdk_test.dart
```

### iOS status in this commit

The dependency implementation is updated; Apple build/linking, native XCTest,
system picker/permission behavior and device playback remain awaiting verification.
Windows host tests and Android packaging do not establish Apple behavior.
Next: run the pinned Apple CI build and the existing signed-device acceptance
journeys with these plugin versions. Existing parity work and free-account
signing/renewal limitations remain open. The private living `docs/IOS_STATUS.md`
is updated locally; this section records the related status in the tracked commit.
