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

Provider callbacks may block while coordination or download is pending. HTTP
body cancellation is observed by its bounded sender after the accessor starts;
provider-wait timeout/cancellation still requires a separate integration. This
module does not itself promise cloud hydration, root migration or scope eviction.

## Validation and history

2026-10-26: initial native coordinator implementation. Host result/error tests and
iOS ARM64 cargo check pass. Full Apple linking and provider/device execution are
pending and cannot be inferred from host tests.
