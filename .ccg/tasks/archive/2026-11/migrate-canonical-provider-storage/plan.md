# Canonical identity storage migration

## Contract

Use flat `{providerId, kind, id, ...metadata}` snapshots, matching V2 entities. Identity fields are authoritative, typed and reserved. Application-local owner namespaces remain explicitly internal and must never be treated as installed plugin IDs. Playlist ownership is named separately from remote provider routing. Existing public plugin validation remains strict.

Canonical normalization and legacy conversion operate at known entity boundaries, preserving arbitrary nested provider data byte/JSON structure. No recursive owner-key search/replace. SQL indexing can retain owner/key columns, but current column names and stored entity payloads must reflect the new contract.

## Ownership / parallel implementation

1. Storage worker: `lib/data/db/library_db.dart`, `lib/services/library_service.dart`, `lib/plugins/plugin_identity_migration.dart`; Rust core canonical entity codec, playlist sync and FFI library/cloud/sync publication. Own related storage/history/stat/migration/playlist tests as explicitly listed in assignment.
2. Native worker: remaining Rust queue, workspace, playback/listening, download, identity/input/bridge request adapters. Own embedded Rust tests. Exclude storage worker's files and root-owned FFI dispatch file.
3. Application worker: remaining Dart models/UI/bridges/player/download/preferences and their tests. Exclude storage worker's files and root-owned backup codec/tests. Apply the public API rename consistently, preserve local ownership distinctions and OS platform APIs.
4. Lead: `lib/data/backup/backup_v3.dart`, `test/backup_v3_test.dart`, `test/settings_backup_test.dart`, Rust FFI dispatch registration, task/spec/docs integration, host native build and final cross-module verification/review.

Each worker reads full files before changes, runs focused checks, does not spawn, does not revert other work, and communicates interface changes immediately. No overlapping file ownership.

## Validation gates

- Upgrade a genuine schema6 fixture with favorites, recent history, stats, playlists, mixed typed IDs and provenance. Assert no data loss, stable ordering and retry/transactional rollback behavior.
- V1-V4 backup reads and V5 canonical round trips, conflict rejection, real Settings local/WebDAV export.
- Native queue legacy restore rewrites both drafts to current format without losing progress/overrides; current requests reject old aliases.
- Download restart retains identity, metadata and job IDs; provider migrations preserve opaque data.
- Preference migration preserves typed current keys and archives ambiguous legacy values.
- Build the host Rust library, then run changed Rust suites and Flutter analyzer/tests against that build. Navigation guard suites run if shared page interface changes affect navigation.
- Local review plus verify-change/verify-quality/verify-security skills; external Claude calls are forbidden. Resolve critical findings before atomic commit, archive task, report pending device evidence accurately.
