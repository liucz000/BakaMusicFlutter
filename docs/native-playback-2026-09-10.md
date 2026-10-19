# Rust playback core

## iOS source compatibility update (2026-10-19)

iOS now requests Rust playback preparation for initial loading, stale-cache retry
and next-track prefetch. Large-frame FLAC uses the existing PCM path. Ordinary
1–8 channel Vorbis also uses streaming 24-bit PCM on iOS; other platforms retain
their existing ordinary Vorbis decoder. Sampling rate and channel count remain
unchanged; WAVE channel order follows
[Vorbis I section 4.3.9](https://www.xiph.org/vorbis/doc/Vorbis_I_spec.html).
The existing treatment of unknown larger layouts remains explicit.

Native resolution propagates the provider's nonempty `quality` field rather than
always reporting the requested tier, with `requestedQuality` and `providerKind`
retained for diagnostics and cache hits. Missing quality still falls back to the
attempted tier; provider declarations are not independent bitstream measurements.

Host tests cover Apple-policy stereo decoding, HTTP HEAD/Range, quality propagation
and LX routing. This is not iOS device proof. A broader FLAC run stalled in the
existing truncated-frame test; that case remains open. Import failures, missing
provider API keys and invalid upstream URLs are separate from codec compatibility.
See [iOS status](IOS_STATUS.md) for current validation and device follow-up.

## Implemented

- Rust owns queue replacement/insertion/removal/reordering, shuffle, repeat,
  next/previous/end-of-track decisions and listening-time calculations.
- Source resolution crosses FFI once: provider/LX routing, quality filtering,
  descending quality attempts, duration matching and cross-provider fallback
  execute in `baka-ffi/src/playback.rs`.
- Plugin network calls no longer hold the engine-wide registry mutex. Each
  invocation has a Rust result slot and shared runtime wake dispatch. No JS
  value is retained in the cancellable Rust invocation future.
- Metadata has a five-minute bounded cache; resolved sources have a 45-second
  bounded cache. Both hold at most 32 entries and are isolated by registry
  revision. Explicit refresh evicts the old source. Player load failure on a
  cached source triggers one fresh resolution.
- Metadata enrichment has a three-second budget; individual source/search
  attempts have eight seconds; a complete resolution has thirty seconds.
  Plugin-private IDs and original JSON ID types are preserved.
- A native request generation cancels obsolete resolution pipelines. It stops
  further quality/provider attempts and prevents old results reaching playback.
- During the last twenty seconds, Rust selects the next queue item and
  requests one background resolution. Prefetch does not search other providers
  and never changes the selected song or displayed quality.
- The platform receives HTTP headers directly, without just_audio's Dart HTTP
  proxy. QMC/CENC sources still pass through the Rust streaming/decryption proxy.
- Initial seek is part of source loading. New selections interrupt an old
  pending platform load; obsolete loads cannot issue play. MV suspension and
  paused quality switching continue to suppress autoplay.
- Debug builds report native resolution stages and time until the platform
  source load/play command completes. This is not a hardware first-sample metric.

## Current path

Flutter gesture -> native queue command -> native source resolver -> imported
plugin contract -> native HTTP -> optional native decrypting stream -> platform
player -> output device. Platform progress/completion events return to Rust for
queue and listening decisions; Flutter renders snapshots and forwards commands.

## Remaining native migration and verification

- Audio decoding/output still uses just_audio's platform implementation;
  audio_service/audio_session retain notification, audio focus and headset
  integration. A Rust decoder/output engine has NOT been implemented.
- Imported MusicFree/LX scripts still execute in QuickJS. These are third-party
  plugin contracts, not newly embedded application logic. Eliminating JS would
  require replacing providers and would remove current user-plugin compatibility.
- Flutter still adapts platform events, persists snapshots through the existing
  preferences/database services, and publishes UI state. This is not an entirely
  Rust application or an entirely Rust audio stack.
- Cancellation releases the resolution caller; an HTTP operation already
  spawned by a JS plugin can remain alive until its own timeout/completion.
  Per-plugin-request transport abort is not implemented.
- Cache refresh covers platform source-load failure. Midstream signed-URL
  expiration is reported by the platform; transparent midstream re-resolution
  and decoder-level gapless playback remain future work.
- Metadata is still enriched before first source resolution when a plugin
  exports getMusicInfo. Skipping it unconditionally would lose private IDs used
  by imported tracks. Cache hits avoid repeating this work.
- No Android device was connected during implementation. Hardware output
  latency, background battery use and real-provider p50/p95 require device runs.

## Regression coverage

Native tests cover queue modes/moves, listening seek/pause accounting, quality
order, provider/LX metadata, prefetch cache reuse, FFI cross-thread isolation and
fast calls alongside slow calls. Flutter tests exercise the real FFI resolver,
fallback identity, fresh-source retry input, cancellation, initial position and
stale/MV-suspended load suppression. Existing native crypto streaming and plugin
HTTP compatibility tests are also run.

Validation results at implementation time:

- `cargo test --workspace --lib --locked`: passed (81 tests).
- Plugin concurrency, axios, buffer and native lyric integration: 12 passed.
- Rust streaming integration: 3 passed.
- Final focused Flutter playback/loading/queue FFI regression: 7 passed.
- Android arm64-v8a and x86_64 release native libraries: built and copied into
  `android/app/src/main/jniLibs`.
- Full Flutter suite: 258 passed, 7 failed while concurrent lyric rendering
  changes were in progress (removed layout APIs and widget expectations).
  These results do not constitute a passing whole-application regression.
- Full analyzer later reported three style diagnostics in
  `lib/lyric/native_lyric_text.dart`; no playback diagnostics.
- Playback files and their tests pass the final targeted Dart analyzer.
- First APK build failed due to host memory exhaustion. Retrying Gradle with
  one worker and a 1536 MB heap succeeded (`assembleDebug`, 1m38s).
  No device playback measurements are available.
