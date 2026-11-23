# Android default music scan (2026-11-18)

This fixes the existing P0 journey: find local originals, browse their metadata,
play them, and rescan without losing collections. It does not expand P0.

## Implementation

- Home and Music use **Scan device music** by default. Android 13+ requests
  `READ_MEDIA_AUDIO`; Android 12 and earlier request `READ_EXTERNAL_STORAGE`.
  Existing all-files access can also satisfy OS access. Opening the app restores
  availability without requesting permission. An already authorized device
  library synchronizes silently when the Music workspace enters the foreground.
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

### Stale provider snapshots (2026-11-24)

Opening an indexed MediaStore original now recovers a stale cursor size or
second-precision modification time using the OS-authorized descriptor. Rust
probes the audio and requires identical full `fstat` snapshots before and after
the probe, then reconciles that one observation in a transaction guarded by the
asset snapshot, source generation and availability. Asset/track IDs, favorites,
playlists and scan checkpoints are retained. Old parsed metadata is marked stale
and old original-correspondence evidence is removed before tags are read again.
No filename matching, URI-to-path inference, music copies or full-library retry
is involved. SAF/directory bindings retain their existing snapshot checks.

Missing/unreadable resources, invalid audio and files changing during a bound
read still fail. This repairs indexed originals; it does not make unindexed OS
rows appear or change the existing explicit filesystem-scan fallback. Host
regressions cover stale size/time, both reported filename shapes, stable user
collections and rejection after a subsequent file change. Device playback of the
two unchanged supplied samples succeeded before this fix; that is not device
proof of stale-index recovery. Updated-binary device recovery remains pending.

Validation for this commit: `cargo test -p baka-local-library --lib` passed
92 tests (one manual timing test ignored); `cargo test -p baka-ffi
local_library:: --lib` passed 67 tests. Pre-fix sample playback was observed on
Android 17 with app version 0.5.0, preserving the original names and observing
`PLAYING` with an advancing position for each file. Both provider snapshots
matched the originals on this device, so the reported stale-index state was
reproduced in host tests rather than on the connected device.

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
sync to establish the new correspondence; source-generation changes invalidate
the fast unchanged check.

## Foreground synchronization and Music workspace

On Android 11+, synchronization compares mounted volume names, provider versions
and `MediaStore.getGeneration` counters, plus local source generations and
availability. This detects replacements/edits with unchanged song counts. Only a
fully completed scan with equal before/after counters and unchanged original
sources establishes a checkpoint. It belongs to the current library session;
database replacement or app restart never inherits an unrelated checkpoint.
An unchanged pull performs no media enumeration or audio reads. Older providers
and uncertain snapshots fall back to bounded enumeration and native metadata
reuse. The first foreground sync in each process establishes a fresh baseline.

An OS ContentObserver listens only while Music is active and the app is in the
foreground. Notifications coalesce for 700 ms; changes received during a sync
schedule a follow-up check. No background polling, periodic job or wake lock is
used. Concurrent pulls share the current sync, preserve the selected source and
wait for completion. Pause/error controls retain ownership of an existing scan.
Automatic sync never opens a permission prompt or creates an unrequested source.
Startup, observer and pull syncs suppress the scan card; manual scan progress is
still available. The pull indicator has a minimum 1.1-second refresh phase so a
fast unchanged result does not cut off its entrance animation.

The Music workspace now has one search field, four animated tabs (songs, albums,
artists, folders), and a vertical overflow menu fixed to their right. It shows
the unified library without an additional all-music/scope selector. Categories
remain inside the workspace with retained scroll positions; details still use
the shared collection route. Folder management opens scoped folder browsing.
Search submits a query and returns to Songs. Search/category loading bars were
removed. Manual completion feedback expires after 1.2 seconds; returning to a
page does not revive expired feedback, and expanded details remain readable.

Preparing a collection route keeps card callbacks and artwork subtrees mounted;
MiuixCard must not switch to its disabled subtree merely to reject repeat taps.
A private operation guard rejects duplicates without restyling every card. Song
playback similarly leaves the root play-all button styled and mounted. Embedded
category lists share a 12 logical-pixel top inset, with no empty loading/title
spacer shifting one category.

These are implementation constraints, not measured battery-life or vendor-wide
performance claims.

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


### Music workspace follow-up validation (this commit)

- Seventeen related Flutter suites: **191 passed**, including MediaStore sync,
  import/session state, Music/browse/track/collection UI, and the three mandatory
  navigation transition suites. Tests hold playback/route preparation pending to
  assert stable buttons, cards and artwork elements and blocked duplicate actions.
  All three embedded category kinds assert the same first-card inset. Refresh
  tests advance the actual minimum animation interval before awaiting completion.
- Targeted Flutter analysis: no issues. `git diff --check` passed.
- Earlier in this session, adding a synthetic WAV changed the first test device's
  library from 275 to 276 through foreground observer synchronization without a
  scan card. The synthetic file was removed. This is change-notification evidence,
  not a battery measurement or a scan-speed benchmark.
- Final ARM64 APK installed successfully on the currently connected replacement
  phone, model 22041216C, Android API 37, without clearing application data. Its
  settled count matches its current MediaStore index. Startup has no scan card.
  Album, artist and folder first-card accessibility bounds all begin at y=606
  physical pixels; Songs' count row has the same content origin. Album push video
  frames retain the category card until the shared collection route covers it.
  This device currently has one indexed song; multi-card subtree stability is
  established by host tests, not a multi-card device recording.
- Final APK contains only `arm64-v8a` native libraries. SHA256:
  `479b6bbaced99b815281ae23af2973ca7f2692b90666793e5be2384df4eba840`.

### Local playback queue follow-up (2026-11-19, this commit)

P0 listening acceptance: tapping a song must start that song in the complete
current collection and allow continuous playback, with the same original-file
artwork visible in the queue.

Previously local row callbacks replaced the queue with a one-element list.
Rows now pass the complete playable scope and selected start index through the
existing player. Rust captures songs/search/favorites/artist/album/folder scopes
in native browse-index order, including rows beyond the first lazy page. The
existing 10,000-track / 8 MiB snapshot bounds remain. Playlist rows reconcile
the native playable snapshot with the complete displayed order and filter;
Home recent rows use their recent-list order. Duplicate taps and stale async
results cannot replace the queue, and a missing selected original leaves the
previous queue intact. Play-all confirmation remains a separate action.

Queue rows now use shared saved-local artwork resolution from asset/track
identity, with identity validation and the same revision-aware artwork cache as
browsing. Only mounted rows resolve artwork; queue creation does not extract
every song's artwork. Rebuilds retain row artwork state, and reopening reuses
the cache. Unavailable originals or mismatched identities retain placeholders.
The current-song indicator overlays the cover. Local artwork resolution does
not fall back to remote artwork or copy original audio.

Host validation:

- Native library: **91 passed, one ignored**; FFI local-library suites:
  **66 passed**. Includes scoped snapshot membership and ordering.
- Seventeen playback/local UI/navigation suites: **178 passed**, including the
  three mandatory navigation transition suites. Two real native-service facade
  suites: **6 passed** against the rebuilt host library.
- Five queue/artwork/recovery/action suites: **61 passed**. The artwork test
  covers a 120-song lazy queue, current-row cover, identity mismatch, unavailable
  original, rebuild retention and cache reuse on reopening. Its final expanded
  reopening assertion also passed independently. Counts overlap with the above
  groups and are not a unique-test total.
- Targeted Flutter analysis: no issues. Native ARM64 library rebuilt before
  packaging; final APK/device validation recorded below.

Final release APK contains only `arm64-v8a` native libraries. SHA256:
`f0287d27499c17e9076c27a96f8882be4be5318a00d05e31a25984637e409ca0`.
Installed successfully on model 2512BPNDAC / Android API 37 without clearing
application data. The user subsequently confirmed the reported scrolling/row
playback issue was a mistaken observation and requested submission. This is
user confirmation; the agent's independent full-count/next-song device journey
was not completed before that instruction. Host scope and artwork regression
evidence remains separate from device confirmation.
