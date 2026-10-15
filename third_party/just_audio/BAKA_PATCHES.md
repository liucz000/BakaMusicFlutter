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

The app reads diagnostics while the quality sheet is visible. No background
polling or playback policy is added to this dependency. Preserve these patches
when upgrading upstream; verify initialization/release callbacks and source reset.
