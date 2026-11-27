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
