# Original-file coordination design

## Responsibility

Keep OS access coordination in native Rust while callers retain enumeration,
metadata, decoder and transport policy. On iOS, `objc2-foundation` and `block2`
call Foundation directly; there is no Dart callback, embedded script, new public
C ABI, music copy or eager PCM export.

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

The platform directory owner retains the user's security scope. Coordination
cannot grant access to an unselected directory. The accessor's NSURL is borrowed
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
This module does not itself promise cloud hydration, root migration or scope eviction.

## Validation and history

2026-10-26: initial native coordinator implementation. Host result/error tests and
iOS ARM64 cargo check pass. Full Apple linking and provider/device execution are
pending and cannot be inferred from host tests.

2026-10-26: bounded provider waits and pre-accessor HTTP cancellation. Deterministic
state-machine tests cover timeout, cancellation, accessor entry, slot exhaustion
and reuse; host and ARM64 iOS strict Clippy pass. Real Foundation cancellation
execution remains pending on Apple hardware.
