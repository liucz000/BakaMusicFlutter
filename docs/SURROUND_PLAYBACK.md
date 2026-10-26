# Surround decoding and evidence — 2026-09-16

## Scope and exact meanings

| Source | Preparation | What is preserved |
| --- | --- | --- |
| FLAC, known max frame <=32768, 1–8 channels | Platform decoder | Original compressed source |
| FLAC, larger/unknown max frame, 1–8 channels | Rust integer PCM | Samples, rate, bit depth, discrete channels |
| Ogg Vorbis, 1–8 channels | Platform decoder | Original compressed source |
| Ogg Vorbis, 9–18 channels | Rust lewton -> 24-bit integer PCM | Original discrete channel order by default; lossy source has no integer source bit-depth claim |

This is **not universal codec support**. Local `file:` sources do not enter the
HTTP proxy. Opus/AAC/Dolby bitstreams remain platform paths. PCM RIFF is limited
to <4 GiB. Unknown duration, invalid EOS, chained streams and unsupported rates
fail rather than inventing duration/channel positions. Vorbis extension is
currently limited to 384 kHz and 18 channels. Download sources remain unchanged.

Vorbis specifies speaker order only through eight channels. Twelve channels do
not establish 7.1.4: https://www.xiph.org/vorbis/doc/Vorbis_I_spec.html
The supplied `Q003001Jm1pR3cYxwH.ogg` is 12-channel 44100 Hz Vorbis with 11189721
samples. Its tags have no speaker mapping. FFmpeg's 7.1.4 layout is a guess.

## Explicit mapping and compatibility contract

Plugins may supply `pcmChannelMap`, one unique speaker name per **encoded channel**.
Supported names follow WAVE speaker bits: FL FR FC LFE BL BR FLC FRC BC SL SR TC
TFL TFC TFR TBL TBC TBR. Rust validates the list, reorders to ascending speaker
bits and writes WAVE_FORMAT_EXTENSIBLE. Mapping is labelled **provider-declared**,
not independently verified. Do not add a guessed mapping for a provider merely
because it uses an Atmos quality label.

Without a mapping, the primary WAV retains all discrete channels with a zero
speaker mask. The result additionally includes a `compatibilitySource`: all
source channels averaged at 1/N, then duplicated to L/R. This is a lossy spatial
compatibility mix, not stereo reconstruction, HRTF, Dolby rendering or 7.1.4.
It can suffer cancellation and altered balance; never describe it as transparent.
The Flutter loader attempts this fallback once only after an explicit renderer/
unsupported-format failure during preparation; HTTP/network/stale requests do
not trigger it. Runtime failures after successful preparation are surfaced,
not currently auto-retried. A declared mapping currently has no automatic mix
fallback. Physical multichannel output still depends on the platform/route.

`audioInfo` distinguishes source codec/channels/rate/bit depth (when meaningful),
decoder, PCM format, processing and mapping evidence. `outputVerified` remains
false. The playback quality sheet shows these facts alongside native renderer
observations; download quality sheets do not show playback observations.

## Platform observations, not hardware proof

### Playback details repair — 2026-10-15

Ordinary platform-decoded MP3/AAC and other sources do not necessarily carry
Rust preparation metadata. The details sheet now fills missing source facts
from the current Android renderer input format, rather than leaving a ready
source labelled as still being read. Explicit source facts remain authoritative;
Rust-converted PCM must not replace the original codec/channel count or imply a
lossy source bit depth. Unsupported platforms and genuinely unavailable fields
remain unknown; no output format is guessed from the requested quality.

Android diagnostics retain live AudioTrack/decoder observations across source
loads until their release callbacks, allowing Media3 resource reuse. Per-source
progress still resets. Source changes invalidate pending sheet inspection and
immediately retry after the stale response finishes; preparing/failed sources
do not display old renderer observations.

Host checks for this commit (all passed):
- `D:\flutter\bin\flutter.bat test test/audio_playback_details_test.dart test/track_quality_picker_test.dart test/audio_compatibility_test.dart test/android_audio_dependencies_test.dart`: 27 tests.
- `D:\flutter\bin\flutter.bat analyze lib/widgets/audio_playback_details.dart test/audio_playback_details_test.dart`: no issues.
- From `android`: `gradlew.bat :just_audio:compileReleaseJavaWithJavac :just_audio:testDebugUnitTest`: release Java compilation and 2 native unit tests.
- Native tests use Android stubs to check callback/state lifecycle, not hardware.
  New physical-device verification remains pending; previous device evidence
  below does not verify this repair.

The local just_audio 0.10.6 integration exposes the selected renderer input,
decoder and initialized AudioTrack mask/rate/encoding. Per-source progress resets
on load; live resource observations are cleared on release.
An AudioTrack configuration is the **sink input**, not the physical speaker
layout. Available device types are not this track's actual routed device.
Spatializer available/enabled are capability/settings, not proof that this track
is spatialized or that all height channels retain independent positions.

References:
- https://developer.android.com/reference/android/media/Spatializer
- https://developer.android.com/reference/android/media/AudioTrack
- https://github.com/androidx/media/blob/1.4.1/libraries/exoplayer/src/main/java/androidx/media3/exoplayer/analytics/AnalyticsListener.java

## Host validation

- `cargo test --manifest-path rust/Cargo.toml -p baka-proxy`: 18 passed,
  two private-sample tests ignored by default.
- Synthetic 12-channel sine fixture tests: discrete and declared mapping,
  explicitly selected compatibility mix, exact full-vs-range PCM (including
  far seek), HEAD, invalid EOS CRC/mapping, dropped-stream worker reclamation.
- Private Vorbis sample test run separately: full decode and exact byte-range
  seeks passed. Comparing 11189721 frames with FFmpeg float PCM: maximum absolute
  per-sample error 2.980232238769531e-7, RMSE 3.6358387384171e-8 (24-bit output).
  This is host numerical validation, not audible spatial validation.
- No user media, signed URLs or raw device logs checked in. The sine fixture is
  synthetic and has a regeneration recipe.

Small-frame surround FLAC system routing was restored in `bcac66f`; earlier
`f42a13f` routed all multichannel FLAC through Rust. The former policy is current.

## Physical-device procedure

`scripts/surround_fixture_server.py` serves only three explicitly supplied files
on loopback. Use `adb reverse tcp:18764 tcp:18764`, build the documented temporary
`tool/surround_device_probe.dart` entrypoint, install, then restore the production
APK. The probe constructs a separate in-memory FFI engine, touches no preferences,
plays at app-local volume 0.03, and records preparation path, initialized sink,
position, seek and pause behavior to the local report endpoint. This is runtime
evidence, not subjective listening or independent speaker-placement evidence.
Always remove the reverse rule and stop the fixture server afterward.

Device observations are recorded below. Online
provider-specific URL/header resolution and Bluetooth/speaker listening remain
separate checks from a loopback device test.

## Physical-device results — 2026-09-16

2512BPNDAC, Android 17, release ARM64, current workspace build, app-local volume
0.03. Probe routes use loopback HTTP through the real Android Rust FFI engine
and production just_audio/compatibility loader, not desktop transcoding.

| Case | Selected path | Observed AudioTrack | Start position after ~4s | After seek to 120s |
| --- | --- | --- | --- | --- |
| Small-frame 5.1 (derived 256-sample FLAC frames) | c2.android.flac.decoder | 6ch, 44100 Hz, PCM16 | 3739 ms | 5844 ms after a 2s seek on the 8s fixture |
| User large-frame 5.1 | rust-flac-pcm | 6ch, 44100 Hz, PCM16 | 3888 ms | 123885 ms |
| User 12-channel Vorbis | rust-vorbis-pcm, discrete, NO compatibility fallback | 12ch, 44100 Hz, PCM16 | 3907 ms | 123907 ms |

All three: pause position stable, seek advanced, renderer reported position
advancing. The 12-channel intermediate WAV is PCM24, but the observed platform
sink is PCM16: this configuration is NOT bit-perfect 24-bit output. The player
chooses a channel mask for 12-channel input despite the unknown source layout;
this does NOT verify source speaker positions. Spatializer available=true,
enabled=false; spatial playback is not claimed. Available output devices are
not actual-route proof. Raw JSON/logcat remain in host temporary files only.

Bluetooth listening, externally routed 7.1.4 speakers, source mapping validation,
provider-by-provider remote playback and runtime post-prepare fallback remain
unverified. A successful discrete run did not exercise an actual device failure
fallback; that branch is covered by host loader tests and explicit PCM mix tests.

## Final validation and deployment

- Flutter: 31 tests passed across compatibility, playback details, quality picker,
  localization, loading, restore and persistence suites. Targeted analysis passed.
- Full strict Clippy initially found pre-existing baka-crypto warnings. Scoped
  command `cargo clippy -p baka-proxy --all-targets --no-deps -- -D warnings
  -A clippy::collapsible_if` passes; the allowance covers the existing nested
  user-agent header branch, not a blanket clean-workspace claim.
- ARM64 release built and installed. Temporary probe entrypoint was replaced by
  the ordinary production main entrypoint; fixture server stopped and adb reverse
  removed. Existing app data retained. No personal media/logs in Git.
- Builds include existing uncommitted player/iOS work in the working tree; those
  edits are excluded from the audio commit. Darwin vendored code is unchanged
  except whitespace; no Apple build/device verification was performed here.
- UI observes intermediate PCM24 vs sink PCM16 explicitly and warns of bit-depth
  reduction; it does not describe the path as bit-perfect or verified spatial.

## Consumer playback details (2026-09-16)

- The quality picker shows choices only. Its title-right waveform button opens
  a separate adaptive details sheet; download quality has no details button.
- Details use a format summary and source/current-playback cards. Decoder names,
  intermediate PCM and spatial-output caveats live in collapsed technical details.
  System input is explicitly labelled, not presented as physical speaker output.
- Inspection starts only on opening details and stops on dismissal. Closing details
  preserves the quality list without refetching.
- Validation: 46 Flutter tests passed (details, picker, localization and all three
  navigation regression suites), including narrow/landscape light/dark layouts
  at 1.8 text scale. Targeted static analysis passed. This UI revision has not yet
  been installed or visually verified on a device.


## Apple observation parity (2026-10-26)

Darwin now exposes the shared playback observation channel: enabled current audio-track ASBD facts, AVPlayer/item state, sanitized failure codes, source kind and (iOS) current audio-session output rate/channels/port categories. Track-format loading is asynchronous and stale/reset results cannot replace a newer source. Multiple/ambiguous sample formats remain unknown. AAC/AC-4 decoded sample precision is never treated as encoded source bit depth.

The quality sheet distinguishes `outputScope=audio-session` from Android AudioTrack sink observations. AVPlayer is shown as the playback backend, not a verified decoder implementation. Session output does not establish physical speaker placement, per-track discrete channel delivery, hardware decoding, bit-perfect output or actual spatialization. Port categories exclude names/UIDs. The AC-4 Rust PCM path retains its source codec and exposes intermediate PCM without inventing encoded source precision.

Host Flutter regression and localization checks cover the shared details sheet, including source-vs-session rate/channel differences and the AC-4 intermediate-PCM boundary. Apple native format/privacy/reset XCTest cases are included but await Xcode execution. See `IOS_ANDROID_PARITY.md` and `IOS_STATUS.md` for current implementation gaps and device verification.


## Apple AC-4 MP4 edit timeline (2026-10-26)

The native fallback now accepts one rate-1 media edit, optionally preceded by one
empty edit, in version-0 or version-1 `elst`. Segment durations use the movie
scale; media start uses the audio media scale, following Apple's
[edit-list model](https://developer.apple.com/documentation/quicktime-file-format/edit_list_atom).
Rust rounds cumulative movie boundaries and the media start to the nearest PCM
sample with integer arithmetic. The WAV length/fact/data fields and all Range
responses use that edited timeline. Movie-scale rounding at the final media
boundary may be clamped by at most one movie tick; it never creates trailing audio.

Leading empty edits stream bounded zero-filled chunks. Trimmed media retains
initial-iframe pre-roll for QMF/overlap history; independent requests reproduce
the same PCM as slicing a continuous decode. Original files and native HTTP
headers remain in place. Discovery still performs no decode and AVPlayer still
tries the original source first.

Multi-segment/repeated edits, non-unit rates, variable frame timing, fragmented
MP4 and improved long-distance seek remain unsupported. Windows host checks cover
actual trimmed PCM, edited authenticated HTTP playback, forward/backward and
concurrent byte ranges, header/empty/audio/EOF boundaries and invalid/overflowing
edits. This does not establish Apple WAV acceptance or device playback.
