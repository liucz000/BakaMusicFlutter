# Original-file coordination design

## Responsibility

Keep OS access coordination in native Rust while callers retain enumeration,
metadata, decoder and transport policy. On iOS, `objc2-foundation` and `block2`
call Foundation directly. Two native-only C ABI functions pass a borrowed NSURL
and forget its opaque grant ID. There is no Dart callback, bookmark serialization
through Dart, embedded script, music copy or eager PCM export.

## Read lifetime

A synchronous `NSFileCoordinator` accessor owns the entire operation. Original
media metadata, lyrics and artwork reads finish inside it; encoded/PCM HTTP Range
workers retain it until their requested response finishes or is cancelled.
Directory enumeration is coordinated separately from candidate admission.
The `WithoutChanges` option avoids requesting save changes for nested reads;
it does not request metadata-only access or uploading snapshots.

An exact-path thread-local stack reuses nested same-file reads. A path must be
absolute UTF-8 without NUL. A provider-returned different path fails instead of
silently moving an indexed asset. Debug Rust panics are caught inside the block
and resumed after Foundation returns; production still uses panic=abort.

## Authorization and failures

The Swift directory owner persists protected bookmarks and resolves them on its
utility queue. Its temporary probe scope is always balanced before returning.
Rust retains the original NSURL capability (including its scope metadata) through
a native C handoff; the canonical path is checked against that URL while native
probe access is still held. Retaining an NSURL does not open a security scope.
Coordination cannot grant access to an unselected directory. The accessor's NSURL is borrowed
only during the callback. Errors do not expose NSError descriptions or URLs.
The caller must consume file handles inside the accessor; a returned file handle
is not a coordinated-read lease. No directory links/containment policy is
invented here; the local library still validates roots and original identities.

A single watchdog bounds pending coordination to 30 seconds and 64 concurrent
waits. It sleeps when idle; active waits are checked every 100 ms. HTTP encoded
and AC-4 readers also cancel while waiting when the response receiver closes.
Accessor entry serializes with cancellation and refuses timed-out/abandoned
operations. Once a read starts, the caller owns cancellation; Foundation cannot
interrupt arbitrary blocking filesystem reads. Nested same-file calls reuse the
already-started accessor. This is not a hard deadline for kernel/provider I/O.

The coordinator itself remains on the reader thread. A private `CancelOnly`
wrapper shares only `cancel()`, which Apple explicitly permits from any thread:
[Foundation cancel documentation](https://developer.apple.com/documentation/foundation/nsfilecoordinator/cancel()).
Its retained object stays alive until both reader and watchdog release it. The
watchdog repeats cancellation until completion, covering suspension before the
Foundation call starts. The general coordinator is never declared Send/Sync.
Root relocation transactions belong to the local-library owner; this module
provides scoped read capability, not file migration or universal provider support.

## Consumer ownership and revocation

Registrations are bounded to 256; active OS scopes to 32. A `Ticket` retains
resolved root capabilities without opening them. Scanners, encoded/AC-4 HTTP
workers and prepared/installed playback acquire `ScopeLease` objects. Concurrent
readers of the same root share one successful OS start. The last strong lease
calls stop on the exact NSURL/backend that performed that start, including error,
cancellation and early-return paths. Metadata reads hold a lease around path
checks as well as actual tags. Directory iterators keep a scope between bounded
steps; each actual enumeration step still executes under coordination.

Duplicate restores refresh the backend for future opens without replacing an
active scope. A moved root publishes a new registration; old tickets cannot
reopen once their existing owners close. Failed OS starts release their reserved
slot. Inactive saved grants therefore consume no activity slots, and no live
reader is evicted to make room. Ordinary path reads may reuse an authorized
ancestor if a nested grant fails. Source binding on iOS requires the exact native
grant ID/path pair, so ancestor fallback cannot authorize a different root bind.

Persistent removal commits before forgetting the registration. Forgetting marks
old tickets revoked: existing playback/read owners may finish and share their
already-open scope, but after the last lease closes a revoked ticket cannot open
it again. A prepared/installed player's lease pins both system and lazy AC-4
candidates. Replacing/abandoning the source removes both HTTP tokens immediately
and drops its pin. Active workers independently retain their scope and session
until their receiver finishes/closes. Pause/stop retain the installed source;
final engine destruction owns its last pin. Proxy TTL caches retain tickets, not
active scopes. One platform bookmark owner owns the process's registrations.

The native C API trusts live NSURL pointers and valid C strings from the Swift
bridge; pointers never enter the Dart entry protocol. Root paths and canonical
URL paths must agree. Library path-component containment/symlink checks remain
separate and do not constitute a handle-relative adversarial TOCTOU proof.

## Validation and history

2026-10-26: initial native coordinator implementation. Host result/error tests and
iOS ARM64 cargo check pass. Full Apple linking and provider/device execution are
pending and cannot be inferred from host tests.

2026-10-26: bounded provider waits and pre-accessor HTTP cancellation. Deterministic
state-machine tests cover timeout, cancellation, accessor entry, slot exhaustion
and reuse; host and ARM64 iOS strict Clippy pass. Real Foundation cancellation
execution remains pending on Apple hardware.

2026-10-26: consumer-owned security scopes, refreshed capabilities and revocation.
Host tests cover concurrent sharing, slot reuse, failure cleanup, parent grants,
relocation and retained-reader removal. The production native NSURL code checks
with strict Clippy for iOS ARM64; real sandbox/provider behavior remains pending.

Player disposal additionally releases the installed playback lease after
just_audio closes its player-state stream (following native player teardown).
Outstanding preparations cannot install another lease after that boundary.
The native C ABI/fake-player disposal regression verifies the released URL is
immediately unavailable without waiting for proxy TTL; this is host evidence.
