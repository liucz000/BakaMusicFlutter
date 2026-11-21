# HPX model package design

## Purpose

Replace example-only loose component loading with a versioned production byte
interface for native Default and complete PCM preset configurations. Models remain
caller-owned. A package is one complete selectable configuration, identified by
stable ID and title; there is no implicit model lookup, download or fallback.

## Architecture

V2 adds a bounded bank codec in spatial.rs, preserving caller-specified room
indices and the declared IR capacity. Native layouts have one preset; stereo has
all four and MF upmix. 96 kHz selects the existing independent or automatically
compensated multirate chain according to layout. There is no new DSP algorithm.
`processor_for` uses the existing initialization path to prepare a fresh initial
mode, without processing a fade or changing another chain.


`package.rs` owns bounded framing, metadata and authoring. `prepare.rs` delegates
component validation to existing parsers, validates routing/rates and constructs
a V1 Default-only processor; spatial.rs constructs V2 banks. The private prepared chain is never processed;
callers clone it to obtain independent histories. Existing session automation,
checkpoint and source-generation semantics are reused.

## Decisions

No production DSP implementation is introduced. Content binding uses pinned
RustCrypto sha2 0.10.9 with default features disabled; optional assembly is not
enabled. The lockfile records its dependency graph. Strict ordered
section IDs make duplicate, unknown and omitted components explicit. V1 requires
MBHL and LC; older single-limiter research directories retain their old entry.
V1 retains the frozen 48 kHz native 6/10 topology. V2 explicitly carries
44.1/48/96 kHz, stereo four-mode or native 6/8/10 Default banks. Unknown versions
and components fail rather than falling back. V2 LC is an internal low-band
profile, avoiding a second headroom offset during automatic compensation.

## Security and trust

Package bytes are untrusted data: total/field lengths are capped, exact extent is
checked, component parsers reject invalid coefficients and topology, and no path,
URL or executable reference is interpreted. Reads are capped before allocating
the declared payload (1 MiB V1, 16 MiB V2). Rooms are bounded at 16 and presets
at four; all length additions are checked. Every declared model, including an
unreferenced one, is checked for rate, route coverage and capacity. IDs are safe
ASCII; metadata has UTF-8/control checks.
The format has no cryptographic signature/authenticity guarantee. The application
must establish trusted provenance/integrity before offering third-party models.
Declared attribution is not verified licensing or redistribution authorization.
Raw SDK/model/license data remains local and is not embedded in source/tests.

## Tradeoffs and remaining work

Selection records persist an already-resolved revision, never the moving Latest
policy. New path-free BHPXSL02 records carry ID/revision/rate/layout/mode and a
SHA-256 computed once from the same validated package buffer, including metadata.
No raw package copy is retained for hashing and no second filesystem read occurs.
Private fields and validated construction keep encoded records valid. Reads
are capped at 129 bytes and exact framing is checked before lookup. Restore uses
the existing pinned catalog resolution, verifies the registered package hash,
then delegates initial-mode preparation to the package;
failures cannot mutate a running processor. The example saves via create_new and
sync_all, removes partial writes and does not implement overwrite/migration.
decode_hpx restores before PCM output creation. This supplies native persistence
plumbing without inventing an application settings system in this repository.
Legacy BHPXSL01 remains readable and re-encodes unchanged but cannot prepare until
explicit bind_legacy creates a new bound choice. That operation refuses a bound
record, preventing a corrupted digest from being silently replaced. CLI users
reselect the intended package and save a new record; no implicit upgrade occurs.
There is no signature: callers remain responsible for trusted original package/
record provenance, authenticated updates and crash-safe settings changes. Matching
hashes do not authenticate a replacement of both the record and package.

The caller-owned catalog owns up to 32 immutable validated packages. Revision is a
positive caller-declared u32, independent of package wire versions. Keys include
ID/revision/rate/layout, so a release may provide multiple explicit topologies.
Duplicate keys and full-catalog registration reject before mutation. Latest
resolves the maximum revision by exact ID before checking topology; this avoids
silently downgrading when a new release omits a variant. Pinned revisions provide
explicit rollback. There is no runtime DSP selection mutation, filesystem lookup,
manifest parser, persistence or trust escalation. A borrowed entry delegates fresh
processor preparation to the existing package API. The CLI only opens explicit
caller paths and limits input count before package allocation.

Preparation and cloning allocate memory; loading is not an audio callback API.
Neither version delivers vendor model rights, a bundled catalog, configuration migration,
product settings or listening evidence. These must stay visible in the root plan.

## Change history

2026-11-15: initial native Default package, bounded parser, authoring helper and
MP4 example integration. Production DSP and object-renderer work stay separate.

2026-11-15: V2 complete preset banks, existing PCM rates/layouts, explicit sampler
selection, fresh initial-mode preparation and frozen SDK replay through the loader.

2026-11-15: bounded native revision catalog, exact topology selection and explicit
rollback, with a read-only local selection example. Model provenance and product
settings/persistence remain application delivery requirements.

2026-11-15: bounded pinned selection codec, save/restore CLI and restoration into
the compressed native decode/seek path. No DSP, model rights or AudioSink change.

2026-11-15: bind new selections to exact package SHA-256, reject content replacement
before preparation, and require explicit legacy binding. Package wire bytes stay
unchanged. Hashing API follows https://docs.rs/sha2/0.10.9/sha2/.
