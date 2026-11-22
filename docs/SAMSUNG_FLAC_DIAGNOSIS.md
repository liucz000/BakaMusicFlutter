# Samsung FLAC float output diagnosis (2026-11-22)

## Observations

Remote ADB on Samsung SM-S948U, Android 17, BakaMusic 0.5.0+5000
identified `c2.sec.flac.decoder`, 48000 Hz, stereo, and Android PCM encoding
4 (float). System media metrics independently reported `AUDIO_FORMAT_PCM_FLOAT`.
The HPX sink reported `enabled=false`; DSP was bypassed for this reproduction.
The captured playback repeatedly reported unexpected audio timestamp
discontinuities of approximately +213333 microseconds (485 distinct timestamped
events across the initial captures). This matches the original exported log.

Actual decoder output bytes were not captured. Integer/float byte interpretation
is a suspected mechanism, not a demonstrated sample-level finding. Timestamp
errors alone do not prove the audible symptom or its precise cause.

## Compatibility change

`BakaCodecAdapterFactory` wraps the default Media3 codec adapter factory. Before
creating a Samsung FLAC codec (`c2.sec.flac.*` or `OMX.SEC.flac.*`, matched without
case sensitivity), it explicitly requests PCM16 in the codec configuration.
The guard also requires the source MIME to be FLAC. It does not relabel decoded
buffers, suppress timestamp errors, or alter the original source file.

The standard renderer factory uses this adapter wrapper for codec creation.
Other codecs, raw PCM from Rust, native surround renderers, and the sink's float
support retain their existing behavior. HPX can still process negotiated integer
PCM and produce float output. This compatibility path trades output precision
above 16 bits for integer decoder negotiation; it is not bit-perfect Hi-Res proof.

## Validation

- `android/gradlew.bat :just_audio:testDebugUnitTest --tests
  com.ryanheise.just_audio.BakaCodecAdapterFactoryTest --tests
  com.ryanheise.just_audio.BakaHpxAudioSinkTest --tests
  com.ryanheise.just_audio.BakaPvAudioSinkTest`: 7 tests passed.
- New tests verify the configuration seen by the underlying factory, legacy and
  mixed-case Samsung codec names, untouched other codecs/raw PCM, preserved rate
  and channels, adapter identity, and unchanged initialization failures.
- `D:/flutter/bin/flutter.bat build apk --release --target-platform
  android-arm64 --split-per-abi --build-number=5001`: passed. APK inspection
  confirmed only arm64 native libraries and the new negotiation code;
  `scripts/check-apk-compression.py` passed. SHA-256:
  `131ae3bc0725d65c21169efa2edbd40d66746d72e3d08707037a8e14eb890b6e`.
- The same phone verified that hash before `pm install -r`, which returned
  `Success`; package inspection confirmed versionCode 5001 and launch succeeded.
  No application data reset was performed. Transfer used a temporary HTTPS
  endpoint after ADB bulk transfer failures; the endpoint and server APK were
  removed after installation, and the music service health remained HTTP 200.
- After the user requested ADB-driven playback, dispatched the media play action
  and verified the original local track, `耿耿于怀` by `ccg`, in the active media
  session. At 22:59:37 UTC+8 the new process logged `Requesting PCM16 for
  c2.sec.flac.decoder`, followed by 48000 Hz, two channels, encoding 2 (PCM16),
  with HPX still disabled. A later media-session snapshot showed PLAYING,
  position 62920 ms, speed 1.0, and no error. The new process's captured audio
  log contained no audio-sink errors or timestamp discontinuities.
- The user then confirmed: "声音正常，炸音已消失". This verifies the same-device,
  same-track compatibility fix and supports the Samsung FLAC float path as the
  trigger. It does not establish the exact malformed PCM byte representation,
  validate every Samsung device/FLAC layout, or prove Hi-Res bit-perfect output.

Device logs, tunnel credentials, APKs and device identifiers remain outside Git.
No audio library migration, copying of local source music, or data reset is part
of this change.
