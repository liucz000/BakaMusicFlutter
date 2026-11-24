# AC-4 device probes

`scripts/probe-ac4-device.py` runs SDK-only dex programs with `adb shell
app_process`. It does not install/replace the music app, change queues, grant
permissions or request audio focus. The native sink check writes silence, not
the recording. Uploaded files use `/data/local/tmp/baka-ac4-check` and are removed
after the run. Host evidence and hashes remain in a printed temporary directory.

Requires one authorized Android device (API 29+), JDK 17+, Android SDK platform
37.0 and build-tools 36.1.0. Local full MP4 acceptance files are `dolby.mp4`,
`dolbyajoc448.mp4` and `dolbyajoc1500.mp4`; recordings are not committed.

```powershell
python scripts/probe-ac4-device.py --sdk D:/Android/SDK --samples <sample-directory> --library rust/target/aarch64-linux-android/release/libbaka_ffi.so
```

Omit `--library` for system-only inspection. Build the current default-feature
arm64 Release library before the JNI probe. `BakaAc4SystemProbe.java` (under
`android/app/src/androidTest`) enumerates runtime codecs and reads actual output
formats at start and after seeking. If enumeration is empty it attempts the
vendor XML component name explicitly; an XML declaration is not runtime support.

The standalone `BakaAc4Decoder.java` here deliberately declares the production
JNI signatures without Media3 dependencies. It is excluded from the app/test APK
source sets. It checks 48 packets per sample, finite PCM, explicit speaker masks,
height energy, reset equality and silent AudioTrack acceptance. Host tests
separately exercise the actual Media3 Java decoder/renderer and Rust adapter.

These checks do not establish full-track listening quality, app queue/transport
behavior, speaker positioning, headphone HRTF rendering or hardware spatial
output. An initialized twelve-channel AudioTrack may feed a stereo hardware route.

## Device evidence

2026-11-24, model 22041216C / Android 17 (API 37): the vendor XML names
`OMX.dolby.ac4.decoder` with maximum two channels. The standalone ADB shell
probe's `MediaCodecList` contains no AC-4 decoder; explicit creation returns
`NAME_NOT_FOUND`. This was
repeated for ordinary AC-4 and both A-JOC tiers, at start and at a 120-second
seek. The extractor advertises 2 input channels for ordinary AC-4 and 21 signals
for each A-JOC tier. This shell-context result does not identify the decoder in
an already running application. The existing BakaMusic session was independently
observed playing into a two-channel 48 kHz float AudioTrack; its source MIME and
UI method label alone do not establish its decoder identity.

The details panel now classifies the measured application decoder before source
hints. A MIME by itself leaves the decoding method unknown; a measured platform
decoder or AVPlayer backend can establish the platform path. Application codec
identifiers are not displayed as system decoder names. Widget regressions cover
these distinctions; they do not retrospectively identify the old installed app.

Later app-context inspection on the same device exposed `baka-ac4-rust` in the
old details panel alongside the incorrect system-decoding label, confirming the
application decoder for that observed AC-4 session. After an in-place install of
the release APK containing `dbe611f`, the panel showed application decoding for
`audio/ac4`, two channels, 48 kHz and float32 PCM, without the misleading system
decoder row. The APK was 25,736,029 bytes, passed `apksigner verify`, contained
only arm64 native libraries, and exported the new AC-4 channel-mask JNI method.
This is app UI evidence for ordinary AC-4, separate from the A-JOC sink probe.
An attempted Plus-quality selection returned FLAC, so AV3A app-level validation
remains pending; its decoder-identity widget regression passed. The original
Dolby quality was restored and playback left paused after the check.

The current default-feature arm64 Release JNI library decoded 48 packets per
sample (98,304 frames at 48 kHz). Ordinary AC-4 retained stereo; both A-JOC tiers
produced twelve finite speaker feeds with mask `0xb58fc`, nonzero energy in all
four heights and byte-identical reset output for identical compressed input.
Both twelve-channel silent AudioTracks initialized, accepted at least 57,600 float
samples and advanced their playback heads. The route was the built-in speaker; this does not establish twelve
physical outputs or spatial rendering. Playback-head advance is checked with
a bounded wait and actual buffer prefill to account for AudioTrack startup latency.

For both A-JOC MP4s, the Android extractor's seek to time zero selected different
compressed bytes from its initial packet. The JNI history-reset comparison
therefore deliberately replays the saved original packet; it does not claim
that extractor seeking reproduces the initial PCM. Full app-level seek/listening
acceptance remains separate.

Host: 10 default Rust AC-4 tests, two external A-JOC tests (both tiers), and eight
Java decoder/renderer/policy tests passed. The arm64 Release build passed.

Apple linking/device evidence and free-account signing/renewal limits remain
separate pending gates; see the local iOS status and work plan.
