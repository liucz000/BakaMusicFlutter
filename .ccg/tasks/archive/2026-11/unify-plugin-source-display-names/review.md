# Review and validation

Status: accepted after local implementation review and independent agent review.
External Claude was not invoked, as required by the machine-wide user override.

## Result and scope

The common `MusicEntity.subtitle` fallback exposed a provider package ID when
creator metadata was absent. Artist, chart, playlist and album details, search
results and artist album rows now resolve the installed manifest name through
the same presentation helper. Home/discovery, plugin management, resolver source
summaries, song identity headings, system audio/video metadata and download
filename variables follow that policy. Saved/disabled metadata remains usable
without activating plugins. Missing names use localized generic text.

User clarification during review: logs and error messages should retain source
IDs for diagnosis. The original bridge error ID fields remain intact; batch
update failure prefixes explicitly identify the package ID. Tests assert this
boundary. Canonical request ownership, protocols, typed entity IDs, persistence
and identity clipboard JSON retain their technical identities.

## Independent findings resolved

- Retired/current records may share an ID: retired management UI uses the saved
  name from that specific record; nameless records get generic text.
- Migration recovery prompts now prefer current installed names over stale saved
  labels, including disabled successors.
- Active audio/MV source labels and retained music refresh after rename/removal,
  preserving real albums, lyrics, playback state and media identity. Listener
  cleanup follows media owner shutdown.
- Restore previously notified before the installed list was ready. A failing
  regression reproduced the generic active-media caption. Restoration now
  notifies after installed metadata is assigned; an already-applied runtime also
  notifies when the subsequent metadata checkpoint is rejected. Invalid registry
  parsing does not publish a catalog revision. Both checkpoint outcomes and
  subsequent removal have native-backed regression coverage.

The final independent static review reported no remaining actionable findings.

## Checks

Windows host; shared SDK `D:\flutter`; existing native host DLL from
`rust/target/debug`. No Rust implementation or platform build artifacts changed.
Commands use `flutter test --concurrency=1` or `--concurrency=2` with the native
DLL directory prepended to PATH.

| Check group | Test files / result |
| --- | --- |
| Content (34 passed) | `album_search_date_test`, `collection_source_names_test`, `artist_albums_test`, `home_discovery_redesign_test`; literal manifest-tag regression also passed after its addition. |
| Playback/download (20 passed before live-refresh additions) | `file_naming_test`, `track_identity_menu_test`, `mv_media_session_test`, `player_source_name_test`. |
| Plugin management (32 passed) | `plugins_page_test`, `plugin_lx_upgrade_test`, `plugin_upgrade_recovery_test`, `plugin_network_settings_test`, `plugin_sort_page_test`, `plugin_batch_page_test`. |
| Shared names/management (24 passed) | `plugins_page_test`, `plugin_display_name_test`, `plugin_catalog_v2_test`. |
| Integration/navigation (47 passed) | `search_page_test`, `home_platform_test`, `discovery_and_large_collection_test`, `workspace_discovery_pages_test`, `workspace_collection_pages_test`, `track_identity_navigation_test`, `canonical_app_identity_test`, `app_page_transitions_test`, `secondary_navigation_test`, `adaptive_detail_workspace_transition_test`. |
| Media lifecycle after live-refresh addition (48 passed) | `player_source_name_test`, `mv_media_session_test`, `media_artwork_publisher_test`, `media_notification_test`, `media_notification_rating_test`, `bluetooth_lyrics_test`, `playback_loading_test`. |
| Final restore/diagnostics (22 passed) | `player_source_name_test`, `plugin_display_name_test`, `plugin_batch_page_test`, `plugin_variables_persistence_test`, `plugin_catalog_v2_test`, `corrupt_plugin_registry_test`, `startup_bridge_test`. |

Groups overlap; these counts are not cumulative. Final complete-project
`flutter analyze --no-fatal-infos` exited 0 with 388 informational diagnostics
and no warnings/errors. Formatting checked all 25 changed Dart files with
`dart format --output=none --set-exit-if-changed`; `git diff --check` passed.

The verify-change/verify-quality scripts ran through unchanged temporary CommonJS
copies because their parent package uses ESM. Both scripts omit Dart from their
code extension inventories, and quality scanned zero files. Their success is not
Dart validation; Flutter analysis, regressions and manual review provide that.

No physical-device verification or APK build was performed. No push requested.
Application commit: `91b0df5` (`fix: unify plugin source display names`).
