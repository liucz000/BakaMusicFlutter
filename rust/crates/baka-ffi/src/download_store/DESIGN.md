# Ledger durability and trust boundary

The app supplies an absolute private support path. The coordinator canonicalizes
its parent to avoid separate connections for Windows separator aliases. SQLite
uses WAL, FULL synchronization, bound SQL parameters and transactional command
results. Admission commits before the adapter starts work. A process-local
restore barrier prevents dispatch until old workers are confirmed stopped.

Job counters are validated decimal TEXT; only Rust performs checked increments.
Command ID + epoch + canonical payload digest provide replay conflict checking.
Closing/reopening rotates the epoch, and bounded command-history rotation retires
old commands. Allocated IDs remain tombstones after jobs are removed. Stale
generations/operations and terminal progress cannot recreate or revive a job.

Cancel/suspend fence immediately, retaining a draining-generation barrier until
the real runner exits. Dependency blocks cover queued and newly enqueued jobs;
changed plugin/account/binding descriptors allow explicit rechecks. Temporary
typed failures use persisted bounded backoff. Unknown failures require a user
retry. Originals from legacy preferences remain a separate recovery source;
unresolved provider identities are quarantined rather than guessed.

The ledger rejects credential-bearing fields and retains sanitized metadata,
structured errors and digests. Source URLs, headers, cookies, leases and provider
key envelopes are not durable task payloads. Plugin source algorithms remain in
independently updated V2 packages. Local code/files are trusted app storage;
this ledger is not a sandbox against an actor who can rewrite private files.

Track snapshots use version 2 with flat `providerId`, `kind: music` and typed
`id`, matching the existing authoritative entity reference. Opening an older
ledger upgrades all track roots in one transaction before publishing the store.
Conflicting owners or IDs roll back the entire upgrade, including its version
marker. Task IDs, request keys, canonical identity digests, file associations and
sequence counters stay unchanged. Explicit provider moves change only the entity
and track roots; nested metadata remains opaque. The recursive credential filter
still applies to newly admitted payloads.

Known limits: operationSeq currently fences an entire runner, rather than every
parallel child operation. A persistent operation outbox and a complete rooted
artifact inventory are subsequent gates. Audio has validator manifests and
durable publication receipts; MV/conversion still need equivalent crash recovery.

2026-11-27: replaced preference-backed scheduling with the private native ledger
to address task admission failures, stale events and repeated shared failures.

## Durable audio artifact cleanup (2026-11-28)

An accepted transfer checkpoint queues `dl2_artifact_cleanup` in the same
transaction as the job/event/command result. The intent records task identity,
original/current destination paths, discard policy and generation. Failed COMMIT
therefore cannot remove publication recovery evidence. After COMMIT, best-effort
cleanup retires the intent only on success. Restores and accepted worker events,
explicit discard/removal and close retry pending work without failing the job
for an unavailable directory or failed file deletion.

The first restore seeds previously completed/checkpointed audio jobs and commits
an `artifact_cleanup_version` marker, preserving existing pending discard intents.
Later restores retry the pending queue without repeatedly sweeping all history.
Normal cancellation keeps resumable data. Explicit discard requires matching
revision and drained writers; removal commits the discard intent before deleting
the job, allowing cleanup to survive a missing job row. An old discard intent
is retired without deleting files when a newer job generation exists.

Filesystem ownership rules live in `audio_download/cleanup.rs` and its DESIGN.md.
The ledger is the authority for the handoff, not a Dart save request, a successful
poll, the audio's original digest, or the presence of an arbitrary JSON file.
No new standalone FFI export is introduced. MV and iOS URLSession staging retain
their existing adapter-specific cleanup; full artifact inventories remain open.

Host validation: 23 new cleanup regressions passed (27 with the broader cleanup
filter); all 51 Flutter download tests across 16 files passed with a rebuilt
matching host DLL. Scoped analysis reported no errors/warnings and 17 existing
informational lints. The initial full FFI suite passed 480 tests with 17 ignored;
a later run passed 482, ignored 17 and failed a concurrent LX initialization test
outside this change. Local review found and resolved a legacy hash collision:
unproven historical parts must survive explicit discard. No Apple build, XCTest,
Android shared-storage or physical-device verification was performed. The shared
iOS status was updated locally; existing parity and free-account signing/renewal
limits remain open. See the archived task for commands and review details.
