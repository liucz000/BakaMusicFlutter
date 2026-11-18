# Android default music scan (2026-11-18)

This fixes the existing P0 journey: find local originals, browse their metadata,
play them, and rescan without losing collections. It does not expand P0.

## Implementation

- Home and Music use **Scan device music** by default. Android 13+ requests
  `READ_MEDIA_AUDIO`; Android 12 and earlier request `READ_EXTERNAL_STORAGE`.
  Existing all-files access can also satisfy OS access. Opening the app restores
  availability without requesting permission or scanning automatically.
- Kotlin queries `MediaStore.Audio.Media` on every mounted external volume,
  including removable volumes on Android 10+. It keeps one cursor open at a
  time and returns at most 128 rows per batch. It does not filter `IS_MUSIC`,
  minimum duration or folder, or open each original to identify/parse its tags.
- Rust validates media URI scope, counters and folder evidence, commits stable
  source/URI identities, and indexes system titles/artists/albums/durations.
  Rich native metadata parsed later survives unchanged rescans. After index publication, missing native properties are read from original
  descriptors in batches of at most eight. Already parsed properties are reused
  for unchanged originals; metadata reads skip artwork extraction. No music
  copies are made. Binding compares second-precision `DATE_MODIFIED`, then uses a full
  file-stat snapshot to detect changes during a read.
- Failed cursors, revoked permission, or mounted-volume changes never complete
  the scan. Final successful scans mark omitted media unavailable rather than
  deleting records, favorites or playlist entries. A single deleted original
  does not mark every song in the device library offline.
- **Add music folder** remains an explicit SAF alternative. The shared picker
  supplies a Music document initial URI on API 26+, read/persistable/prefix
  flags, optional write access for download folders, and advanced locations.
  It has no file-only MIME/category restriction or local-provider-only filter.
  Android restrictions on storage roots, Download root and Android/data still
  apply; an initial URI cannot override system/provider policy.
- **Scan files missing from the library** is an explicit fallback in directory
  management. It requests all-files access and invokes existing Rust File API
  enumeration of the verified primary shared-storage root, without a SAF
  picker. Permission is not requested silently by the default scan. Existing
  hidden-directory/.nomedia and supported-format rules still apply. Removable
  directories can be added separately through SAF.

## Boundaries and limitations

The system audio index is not a complete filesystem enumeration: unindexed
formats, `.nomedia` directories and files the OS does not expose as audio may be
absent. The explicit original-file fallback exists for that reason. System
metadata is not proof of decoding or exhaustive native tag parsing. Embedded
lyrics remain available through original descriptors; neighbor lyric files
require the existing directory authorization/file scan.

Saved SAF and directory sources remain intact. Each device scan pages existing
originals through the OS: Android 10+ uses `MediaStore.getMediaUri` for SAF and
an exact provider `_data` query for direct files. Provider rows normalize volume
names/IDs and supply size/mtime. Rust requires matching size and second-precision
mtime before recording correspondence. Titles, filenames and guessed SAF paths
never establish identity. Older Android/providers that cannot map a document
retain separate entries; unsupported correspondence is not guessed.

Schema v13 retains all asset/track IDs, source memberships, playlist entries and
saved queue references. Global browsing/search/play-all, favorites counts/pages
and category summaries select one representative per confirmed original. A usable
old folder entry is preferred; an available MediaStore entry takes over when the
folder loses access. Source-specific browsing still shows its own originals.
Favorites are shared across confirmed entries without rewriting old IDs. Existing
MediaStore duplicates are repaired by the next device scan, with no deletion of
user records. Snapshot changes invalidate correspondence. Removing one source
cascades only its identity evidence and retains other sources.

Native format/codec/sample-rate/bit-depth/bitrate/quality metadata is inherited
only from a current matching original, otherwise Rust parses the original after
the fast index phase. Completion of index ingestion refreshes the browser before
enrichment completes. Enrichment supports pause/resume, skips unavailable items,
and retries missing properties on a later scan; unreadable properties stay unknown.
Adding another folder/file-scan source after a device scan requires a device
rescan to establish the new correspondence.

The platform cursor is trusted to associate its row metadata with its URI;
Rust validates scope/shape and OS descriptor access remains authoritative.
Directory labels are never treated as filesystem authorization. Source removal
and explicit missing-record cleanup retain their existing confirmation rules.

## Validation

Host validation (2026-11-18):

- `cargo test --manifest-path rust/Cargo.toml -p baka-local-library --lib`:
  91 passed, one manual timing test ignored. Includes v12 migration rollback,
  cross-source IDs, favorites/playlists/queue compatibility, fallback availability,
  snapshot invalidation and native metadata reuse.
- `cargo test --manifest-path rust/Cargo.toml -p baka-ffi local_library:: --lib`:
  66 passed. Includes a real original WAV read yielding 96 kHz / 24 bit / HR,
  repair of already indexed duplicates, stable rescans and permission invalidation.
- Fourteen related Flutter suites: 123 passed before the final empty-state and
  early-publication adjustment. Final targeted checks and APK/device evidence
  will be recorded below.
- Manual review covers URI/grant validation, cursor/descriptor release, source
  generation guards, bounded batches and non-destructive schema migration.
  Generic skill scripts ran through a temporary CommonJS wrapper; the security
  scanner reported zero Kotlin/Rust input files. That empty result provides no
  security evidence.

Final targeted Flutter checks: 30 passed (MediaStore, Music view and import
controller); targeted analysis, Rust formatting and diff checks passed.

Device evidence (2026-11-18): Android 17 / API 37, model 2512BPNDAC,
installed 0.5.0 (5000), upgrading without clearing data. After the device scan,
the settled global library shows 275 songs (previously 549 duplicated rows),
matching the system audio count. HR/SQ/HQ badges are visible. DocumentsUI opens
Music, lists subdirectories and enables USE THIS FOLDER; final folder selection,
all-files fallback and playback were not independently verified in this run.
Existing all-files access satisfied audio access; the fresh permission dialog
is covered by host tests only.

The release APK contains only arm64-v8a native libraries. SHA256:
`de56a29f1a69ea87b7281b09e9f3f162f93e22e337149ddafa18b504f4320490`.
No speed or completeness claim applies to other vendors/providers.
