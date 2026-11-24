# Local just_audio 0.10.6 integration

Vendored from the resolved pub.dev 0.10.6 package. Upstream LICENSE retained.
Upstream trailing whitespace normalized. Examples/tests omitted; Android, Dart and Darwin implementation unchanged except:

- Android: attach a read-only Media3 AnalyticsListener to each player, reset
  per-source progress observations on load, expose decoder and initialized
  AudioTrack configuration. Keep live decoder/AudioTrack observations until
  their release callbacks: Media3 may reuse them across source loads without
  sending another initialization event. Expose current input MIME, channels,
  sample rate and meaningful PCM/lossless bit depth for ordinary platform sources.
- Dart: `audioDiagnostics()` queries the current native player ID; other platforms
  return an empty map. No platform-interface fork required.
- AudioTrack channels/rate/encoding are sink input observations, not hardware
  speaker configuration. Spatializer availability/enabled are capabilities,
  never confirmation of this track's spatial rendering. Device enumeration is
  explicitly available devices, not a routed-device claim.
- No URIs, credentials or device addresses are returned or logged.
- Android AC-4: a bounded Media3 `SimpleDecoder`/audio renderer invokes the
  application's Rust core through direct JNI buffers. Platform codecs and
  passthrough keep precedence. No Rust decoder is created by capability queries.
  Unsupported formats use Rust; a confirmed platform AC-4 decoder error permits
  one per-source retry while retaining position and play intent. Network/source,
  permission, cancellation and AudioTrack failures do not trigger the retry.
  New loads and queue-item transitions restore platform selection. Native state
  is flushed with its output configuration preserved, and released after its decode thread joins.
  Media3 retains demuxing, timestamp/seek, original FD/HTTP input and AudioSink
  ownership. Supported dynamic A-JOC objects render to 7.1.4 float PCM through
  the shared Rust playback policy. The JNI bridge carries the decoded Android
  speaker mask; object signal counts (for example 21) are not used as output
  speaker counts. Bed/mixed assignments remain unsupported. Current HPX banks
  bypass twelve-channel input; AudioTrack route acceptance and actual hardware
  spatial output are separate checks.

The app reads diagnostics while the quality sheet is visible. No background
polling is added to this dependency. Preserve these patches
when upgrading upstream; verify initialization/release callbacks and source reset.


### Darwin AC-4 fallback support

- Surface a concrete AVFoundation codec/format error from its underlying NSError chain. Network, protected-content, authorization and interruption errors take priority and cannot select the Rust fallback.
- Recreate AVQueuePlayer on a subsequent load if its own status is failed; detach observers/time observation before releasing it and restore existing volume, speed, external-playback and stall policy through the normal load path.
- Rust supplies a lazy seekable float PCM WAV only after the app sees an AC-4 format failure. The original AVPlayer remains first choice; no C decoder, separate PCM engine or additional audio-session owner is added. Apple device validation remains incomplete; see the root README for platform status.
- The shared fallback renders supported dynamic A-JOC to an extensible 7.1.4
  float WAV with mask `0x2d63f`. Apple route acceptance, linking and audible
  playback for this twelve-channel output remain unverified.


### Apple playback observations

- Darwin exposes the shared `audioDiagnostics` channel. Native observations read only enabled current-item audio tracks, asynchronously load format descriptions and invalidate results on source/reset/disposal. Already loaded descriptions refresh for in-place streaming changes; ambiguous formats remain unknown.
- AVPlayer backend identity is separate from an actual decoder name. iOS reports AVAudioSession output channels/rate and port types with `outputScope=audio-session`; it does not synthesize Android AudioTrack fields, output bit depth, hardware decoder identity or spatial-output proof.
- Failure observations contain bounded NSError domain/code chains and file/loopback/remote classification. URLs, paths, headers, descriptions, port names and device IDs are excluded. Reset clears errors; failure source kind survives removal of the failed queue item for immediate diagnostics.
- CocoaPods links AVFoundation/CoreMedia/AudioToolbox for the format-description APIs. Apple XCTest cases live in RunnerTests; host Flutter tests cannot establish native execution or physical output.
# Service-owned engine lifetime (2026-11-02)

Android now depends on the vendored audio_service PlaybackEngineRegistry.
ExoPlayer creation uses a service-owned lease, preserving the existing builder
and all decoder customizations. Service teardown detaches pending operations,
effects and listeners before release; ordinary dispose closes the same lease.
The Dart bridge can create a new player on a later load. Keep this one-way
dependency when updating either plugin. Queue and source policy remain in the
application's Rust/Dart layers.

## DTS native WAV format regression (2026-11-13)

DTS decoding stays in the application Rust proxy. Media3 1.11.1 already honors
WAVE_FORMAT_EXTENSIBLE float subtype and channel masks; no renderer fork is
needed. The native 5.1/5.1.4 adapter explicitly maps DTS surrounds to WAVE side
speakers and DTS heights to top-front/top-back speakers, preserving channels
and topology while approximating the DTS speaker angles.

`BakaDtsxWavTest` uses Robolectric 4.17/API 35 and shared synthetic WAV fixtures
to exercise the actual extractor, float/sample preservation and explicit
AudioTrack channel-mask selection. Rust tests compare the emitted headers to
those same fixtures. Run `:just_audio:testDebugUnitTest`. This is host parser
validation, not device output or listening proof.

## Live PV PCM observation (2026-11-15)

`BakaPvAudioSink` decorates the default Media3 sink and the float AC4 sink.
It observes direct decoded `audio/raw` buffers before delegation via bounded
JNI, once per buffer/timestamp/limit, without changing samples, format, buffer
position or partial-write behavior. Compressed offload/passthrough bypasses
observation. Analysis is native and active only while a PV surface owns it;
flush/reset/configuration clear analysis. Observer failures cannot fail audio.
`BakaPvAudioSinkTest` checks float 96 kHz stereo, partial writes, original buffer
positions/timestamps and compressed bypass. These host tests and Android JNI
compilation do not establish device audio output or beat synchronization.
