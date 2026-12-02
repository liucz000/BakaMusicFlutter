# Decision

Adopt the goal of reliable first playback and reusable complete audio. Stage the
implementation; do not treat the whole proposed SDK as a prerequisite or promise
instant playback, universal seeking, or unconditional zero network traffic.

## Value clarity — strong outcome, overly broad feature bundle

Listeners want a song to start, finish, replay and remain usable offline.
Plugin authors want explicit transport constraints without rebuilding a downloader.
Single-use handling and complete durable media have direct value. A general chunk
cache API needs a demonstrated producer use case; native transport can write chunks
without sending whole media through JavaScript.
Decision question: would fixing first playback and replay alone solve the reported
failure, or does a real source require plugin-produced byte chunks?

## Value timeline — conditional

Single-GET streaming may start before completion only when the container, decoder
and incoming data permit it. Download-first necessarily waits for completion.
Pending conversion introduces additional waiting that pre-resolution can sometimes
hide, but speculative resolution can create jobs or expire short-lived URLs.
Decision question: is early first sound or guaranteed local seeking the priority
for each affected source, and how long will users actually wait?

## Value perception — needs truthful player state

Expose preparing, downloading, playable and complete/offline-ready states in the
existing player. Gate seeking by actual available data and decoder capability.
Do not advertise incomplete data as offline-ready. Automatic cache is evictable;
explicit saved downloads require separate retention semantics.
Decision question: after a cache cleanup or interruption, can a listener correctly
predict whether the song still plays offline?

## Value discovery — prove it through the listening journey

First successful playback, replay without audio transfer, and offline playback
after restart are the discovery moments. Keep transport modes and cache controls
out of the normal song-selection flow. Do not pre-resolve a whole chart merely
because a list was opened. Queue-near prefetch should yield to active playback.
Decision question: does prefetch measurably shorten next-track waiting without
wasting conversions, mobile data or one-use links?

## Existing source evidence

- `rust/crates/baka-core/src/media_source.rs`: headers and expiry already exist.
- `rust/crates/baka-proxy/src/relay.rs`: ordinary playback relays methods/ranges
  and streams bytes; it does not persist heard audio or enforce a single GET.
- `rust/crates/baka-ffi/src/playback.rs`: resolution already has prefetch plumbing;
  inspect its lifetime/deduplication before introducing another scheduler.
- `rust/crates/baka-ffi/src/audio_download.rs`: native download writes chunks with
  u64 accounting and runs completion checks. No 16 MiB cap in that write loop.
- `rust/crates/baka-plugin-host/src/limits.rs`: HTTP and byte helpers currently
  cap payloads at 32 MiB; raising this is not a durable media-cache implementation.
- `rust/crates/baka-plugin-host/src/v2.js`: string storage exists, no sdk.cache.
- Online plugin HTTP admission and original-local-file admission are separate.
  Cache handles should be scoped capabilities, not unrestricted file paths.

These are source findings, not measured device playback or capacity guarantees.

## Contract decisions needed

1. Separate timing (`mode`), request consumption (`singleUse`) and retention
   (`cachePolicy`). If stream-once stays, define it as a compatibility shorthand
   for stream + singleUse, reject conflicts, and avoid independent semantics.
2. Single-use is per issued source/attempt: no HEAD, Range, retries, speculative
   decoder opens or parallel consumers upstream. Local reads may repeat against
   one shared transfer. Specify redirects and cancellation explicitly. Failure
   requires a newly resolved source; do not retry a consumed URL.
3. Write-through persists the same upstream bytes. Reader detach/switch-track must
   have a policy for whether the writer continues to EOF. Cache eviction cannot
   remove an active file. Disk-full behavior must be explicit.
4. Keep partial ranges and complete objects distinct. offset/bytes storage must
   track holes and representation identity; a read ahead of available bytes waits
   or fails explicitly, never reports false EOF. Unordered chunks are optional
   until an actual plugin needs them.
5. Cache keys include ownership/account scope, typed media identity, quality and
   representation revision, not merely the expiring URL. Look up complete media
   before resolve to enable offline replay. Specify clear/remove scope, global
   and per-plugin quotas, TTL behavior and active-file protection.
6. Metadata is optional and unit-defined (duration ms, size bytes). Known-length
   mismatch is an error. HTTP completion and, when available, trusted length/hash
   checks matter; bare connection EOF is not always proof of a complete song.
7. Pending is a tagged result distinct from ready/error; define the polling entry,
   retryAfterMs, total deadline, terminal errors, deduplication, cancellation and
   stale-result suppression after queue/account/workspace changes.
8. Separate resolve-ahead from byte prefetch. Limit both by host policy, prioritize
   current playback, honor expiry and bound generated jobs as well as concurrency.
   bytes caps do not bound conversion cost. bufferForPlaybackMs cannot remove
   resolve/network/decoder latency and trades start delay against underruns.

## Suggested stages

- First: one upstream owner, single-use enforcement, native complete-file cache,
  stable scoped cache handles, cache-before-resolve, integrity and lifecycle gates.
  Cover sequential stream + write-through and download-first as distinct journeys.
- Next: bounded pending resolution where actual sources require conversion;
  queue-near resolve/byte prefetch and measured buffer tuning.
- Later: public arbitrary chunk put/get and sparse assembly if a real source
  cannot be served by the native transfer/cache path.

Quota/TTL/cleanup are required when persistent caching ships, even if the public
SDK is deferred. Pending can move into the first stage if it blocks a real source.

## Acceptance evidence to collect during implementation

- Count upstream requests: exactly one media GET on successful single-use transfer,
  no HEAD/Range, including decoder reopen and concurrent local reads.
- Test 64/128 MiB fixtures above helper limits; compare complete size/hash, then
  restart offline, seek where supported and replay without media/resolve requests.
- Test truncated responses, unknown lengths, disconnect, disk full, concurrent
  cleanup, account scope changes, canceled conversion and expired prefetch.
- Measure tap-to-first-audio P50/P95, completion rate, next-track gap, replay media
  bytes and wasted prefetch bytes on real target devices. Do not invent a seconds
  SLA before measuring the supported source/format/network combinations.

## Primary references

- https://developer.android.com/media/media3/exoplayer/supported-formats
  (container/decoder/seek capability differs by media).
- https://www.rfc-editor.org/rfc/rfc9112.html#section-8
  (incomplete message handling; EOF alone has framing-dependent meaning).
- https://www.rfc-editor.org/rfc/rfc9111.html#section-3.1
  (partial cached data must not masquerade as a complete response).
