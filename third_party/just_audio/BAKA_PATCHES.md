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
  is recreated after a decoder flush and released after its decode thread joins.
  Media3 retains demuxing, timestamp/seek, original FD/HTTP input and AudioSink
  ownership. The Rust decoder does not support object-coded AC-4 profiles.

The app reads diagnostics while the quality sheet is visible. No background
polling is added to this dependency. Preserve these patches
when upgrading upstream; verify initialization/release callbacks and source reset.


### Darwin AC-4 fallback support

- Surface a concrete AVFoundation codec/format error from its underlying NSError chain. Network, protected-content, authorization and interruption errors take priority and cannot select the Rust fallback.
- Recreate AVQueuePlayer on a subsequent load if its own status is failed; detach observers/time observation before releasing it and restore existing volume, speed, external-playback and stall policy through the normal load path.
- Rust supplies a lazy seekable float PCM WAV only after the app sees an AC-4 format failure. The original AVPlayer remains first choice; no C decoder, separate PCM engine or additional audio-session owner is added. See `docs/AC4_INTEGRATION_REVIEW.md` for transport limits and Apple verification status.
