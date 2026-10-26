# iOS Files original-directory access

Implemented on 2026-10-26; Apple build, native XCTest and device acceptance pending.
This closes the implementation gap for the P0 authorize-folder → browse → play
original-file → reopen-library journey. It does not close the device evidence gate.

## Current access boundary (2026-10-26)

The sections dated below record successive implementation stages. The current
adapter accepts authorized readable local and ubiquitous roots. Rust Foundation
coordination can materialize provider logical URLs, with a 30-second pending-wait
limit and HTTP abandonment cancellation. Residual dataless/legacy `.icloud`
entries or provider errors fail the rescan; no missing-file reconciliation runs
for a partial failed traversal. Legacy filenames are never guessed or renamed.
Making originals available in Files and retrying is required when a provider
cannot expose readable logical entries. Actual provider behavior needs Apple
verification. No universal cloud compatibility or device proof is claimed.

Root relocation and playback-aware scope eviction remain implementation limits:
moved roots stay unavailable rather than silently replacing indexed identity;
32 saved/active scopes are retained for the native owner's lifetime. The next
release gate is full Apple linking, native tests and the frozen device/product
acceptance journey. Earlier statements that all ubiquitous roots are rejected
or that provider waits have no cancellation are superseded by this boundary.

## Ownership and lifecycle

- The existing Library entry and local workspace use `LocalMusicRuntime`.
  Android delegates to its existing runtime. iOS opens the same Rust library,
  resolver, favorites and shared collection pages. Ordinary iOS startup remains
  online; explicit `BAKA_LOCAL_STARTUP` can exercise the local workspace.
- `DocumentsPlugin` opens a folder picker with `asCopy: false` and delegates to
  `MusicDirectoryGrants` on one utility queue. Picker cancellation/stale completion
  cannot publish a replacement selection. Backup/plugin imports retain their
  existing copy semantics.
- Native minimal bookmarks follow Apple's [directory access model](https://developer.apple.com/documentation/uikit/providing-access-to-directories).
  Bookmarks live in protected, backup-excluded Application Support storage.
  SharedPreferences, Dart and the Rust database receive only opaque UUID references.
  Paths are returned only after successful native authorization/verification.
- The grant owner retains scopes for the application/library lifetime, including
  Rust scans, metadata/lyrics/artwork and later AVPlayer/AC-4 Range requests.
  Duplicate selection balances its extra scope; deinitialization closes retained
  scopes. There is a limit of 32 saved/active grants and a bounded 4 MiB store.
  Removed database sources are not recreated from the bookmark store. Persistent
  bookmark pruning is implemented; finer playback-aware scope eviction remains pending.
- Restore verifies persisted sources and rebinds Rust roots, without prompting,
  rescanning, replacing queues or autoplay. Metadata/playback resolution rechecks
  access. Permission/offline changes preserve indexed membership and invalidate
  the native generation; recovery rebinds before access. A disappearing root is
  unavailable, never an empty successful rescan.

## Bookmark cleanup (2026-10-26)

After native source deletion commits, an optional platform hook forgets its
bookmark. iOS checks the remaining database references first. A full startup
source snapshot, including offline/permission-required sources and all pages,
also reconciles abandoned bookmarks (cancelled/failed imports, crash after DB
deletion, or failed OS cleanup). An incomplete snapshot cannot prune anything.
Picker/import lifetimes and a selection epoch prevent cleanup from using a stale
snapshot or forgetting a newly selected/re-registered reference. OS errors and
unsupported cleanup methods defer cleanup; committed database deletion remains
successful. Database errors during the removal follow-up also defer cleanup.

Native cleanup persists atomically and restores its in-memory registry on write
failure. It removes authorization records only: no media is deleted, no queue is
changed, and no active scope is stopped. Installed AVPlayer sources and native
decoder responses can outlive source removal. A forgotten grant cannot be
restored for a new read; its already-open scope closes with the native owner.
The active-scope cap still applies when an offline grant returns. Consequently,
this work does not claim full scope-slot reclamation during one running session.
An empty startup database can prune all orphan bookmarks without opening media.

## Boundaries and remaining work

### Materialized-file scan boundary (2026-10-26)

Rust selects a materialized-only directory policy for the iOS opaque-grant prefix.
Known `.icloud` placeholder entries are checked before hidden/non-audio filtering;
placeholder directories also stop descent. On Apple targets, `st_flags` is checked
for Darwin `SF_DATALESS` before opening a candidate or descending into a directory,
following [Apple TN3150](https://developer.apple.com/documentation/technotes/tn3150-getting-ready-for-data-less-files)
and the [Darwin stat flags](https://github.com/apple/darwin-xnu/blob/main/bsd/sys/stat.h).
These checks are conservative and do not identify every provider placeholder.

The admission callback can now report I/O failures separately from invalid audio.
iOS permission/read/seek failures or changed observations fail the native scan,
instead of silently skipping a candidate and committing a final missing-file
reconciliation. Already indexed tracks, favorites and playlists remain intact;
earlier partial batches may still have added new observations. A fresh rescan
after files become readable retains the existing source/path identities. Other
path adapters retain the existing candidate/exclusion behavior.

Original iOS asset resolution also checks the materialized path and ancestors.
Lyric sidecar path checks on iOS use the same guard. This reduces uncoordinated
opens of known placeholders. It does not acquire a coordinated read lease, force
downloads, prove provider availability, or remove filesystem races between stat
and open. Ubiquitous iCloud roots remain rejected; full cloud/provider support
is still pending.

Host tests use real native DB scans, preserved favorites/playlists and reappearance,
plus injected reader errors. The exact metadata-check helper type-checks for
`aarch64-apple-ios`; the complete Apple application and real provider flags have
not been built or exercised here.

Rust continues to own enumeration, file identity/containment checks, format/tag
parsing and playback resolution. This adapter uses the existing `directory` source
kind with an `ios-music-directory-v1:` opaque grant reference; it does not claim the
separate `securityScopedBookmark` source kind has a new native provider protocol.
There are no music copies, PCM exports or Dart file enumeration.

The first path adapter is intended for materialized local directories. Ubiquitous
iCloud roots are rejected until coordinated hydration/read support exists. Other
File Provider coordination, downloading placeholders, root relocation and
restoring grants after reinstall/device backup are not complete. A bookmark
resolving to a different path stays offline instead of silently retargeting
absolute native locators. Re-selection/rescan does not promise identity migration.
Canonical paths and Rust link checks are point-in-time checks, not open-handle
protection against a concurrent filesystem replacement.

Tests on Windows cover channel contracts, opaque references, cancellation,
revocation/recovery, missing roots and shared navigation/UI regressions. Apple
XCTest adds scope balancing/persistence, unknown grants and corrupt-store
preservation. It has not run here. Acceptance still requires Xcode and real Files
providers, reboot/relaunch, locked/background playback, source removal and scope
release. Free-account signing/renewal limits remain in `docs/IOS_STATUS.md`.

## Coordinated original reads (2026-10-26)

`baka-original-io` calls Foundation directly from Rust. Each synchronous read
accessor encloses the actual enumeration/metadata/tag/lyrics/artwork operation,
local AC-4 probe/decode, or encoded HTTP Range response. File handles do not
escape an accessor. Nested exact-path reads reuse it. Provider redirects fail
until explicit root migration; authorization remains with the bookmark owner.

On iOS, local system playback now uses a private loopback URL serving unchanged
encoded original bytes. Every later seek reopens under coordination and checks
registered length/mtime. Bounded producers release on body cancellation. This
transport introduces no stored audio/PCM cache and does not force decoding.
The system decoder remains first; the existing lazy AC-4 PCM candidate is kept.
The installed player source pins both candidates beyond the 30-minute proxy TTL.
A successful replacement releases old pins; abandoned preparation releases its
pins too. Stop/pause keep the source usable; engine teardown owns final cleanup.
There are at most 64 simultaneous prepared/installed original-source leases.

Host tests cover exact ranges, changed originals, cancelled readers, retained
system/fallback candidates across TTL and explicit replacement release. Dart
runs through the actual Rust C ABI to install an encoded original and replace
it; the fake player is not AVPlayer/device evidence. The coordinator crate checks
for iOS ARM64. Apple framework linking/provider execution remain unverified.
Coordination can still block before accessor invocation. Cloud hydration,
provider-wait cancellation, explicit root relocation and active scope eviction
remain open; ubiquitous roots and known residual placeholders stay rejected.

## Bounded coordination waits (2026-10-26)

The Rust coordinator now bounds pending waits to 30 seconds with at most 64
registered waiters. A single idle-sleeping watchdog calls only Foundation's
explicitly cross-thread-safe cancel API. Encoded/AC-4 HTTP receiver cancellation
also cancels pending coordination, checked within a 100 ms polling interval.
Entered accessors own their operation; arbitrary filesystem I/O may still block.
State/capacity tests and production ARM64 iOS type-check/strict Clippy pass;
Foundation execution and provider timing need Apple device verification. This
supersedes the previous provider-wait limitation, not the cloud/migration/scope gaps.
