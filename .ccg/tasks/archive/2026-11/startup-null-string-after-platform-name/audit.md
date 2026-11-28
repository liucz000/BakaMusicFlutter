# Initial diagnostic findings (before startup stack was supplied)

- The report followed an upgrade to the latest app commit, 91b0df5, which unified plugin source display labels.
- Reviewed that commit's startup-adjacent changes. It changes label resolution and notification/download presentation; it adds no new non-null as String casts and does not migrate persisted provider IDs.
- Existing regression tests passed: startup_failure_test.dart, startup_bridge_test.dart, workspace_queue_startup_local_test.dart, plugin_display_name_test.dart, and player_source_name_test.dart (10 tests total).
- An attached Android device already had version 0.5.5+5005. Launching its existing install with its current app data succeeded; its process remained alive in the main activity and neither Android crash logs nor the accessible UI hierarchy showed the reported null-to-string error. No APK was installed and app data was not cleared.
- This does not reproduce the affected user's data/state. No production code change is justified without the failing startup stack or a matching persisted-state fixture.

Next: obtain the affected installation's startup error log/stack (or its OS and the exact last successful phase) and reproduce it before changing code.

## Follow-up after exported startup report

The supplied release report identifies LibraryDb._migrateTypedKeys line 179 (SQL platform cast). This supersedes the earlier wait-for-stack next step. A schema5 fixture reproduced the same TypeError at the same line before the fix. The report alone does not establish whether the affected database has a NULL value or a different owner column. Both are now covered defensively; historical schema5/6 source uses NOT NULL platform, so lower-version canonical-column fixtures are compatibility tests, not claims about a published historical schema. No user database or original report is committed.
