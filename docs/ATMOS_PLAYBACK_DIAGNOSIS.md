# Atmos playback triage — 2026-09-16

Current policy and verified device results: [Surround playback](SURROUND_PLAYBACK.md).
`bcac66f` restored system decoding for known small-frame surround FLAC;
`533e60d` adds discrete 12-channel Vorbis decoding and source/sink diagnostics.
The all-multichannel Rust policy below records the earlier `f42a13f` fix, not
the current small-frame policy. The newer device probe verified advancing
6-channel system FLAC, 6-channel Rust FLAC, and 12-channel Rust Vorbis AudioTracks;
physical 7.1.4 speaker placement/spatialization remains unverified.

Status: Rust multichannel PCM fix implemented; host sample validation passed;
Android device acceptance pending. Initial observations below describe the
pre-fix implementation.

## Implementation — this commit

- Route all 3–8-channel HTTP FLAC through Rust regardless of compressed frame
  size. Keep small-frame mono/stereo and download behavior unchanged.
- Emit WAVE_FORMAT_EXTENSIBLE integer PCM with valid bits, PCM subtype and the
  canonical speaker mask matching Symphonia's FLAC channel order. Preserve
  every channel/sample, sample rate and bit depth; no stereo downmix.
- Use the actual 68-byte multichannel header (44 bytes for mono/stereo) for
  content length, RIFF size limits, header-only ranges and sample-accurate seek.
- Retain bounded streaming windows, worker backpressure and cancellation.
- Generated tests cover 3–8 channels, 8/16/24/32 bits, small/large frames,
  with/without seektable, exact PCM, header boundaries, unaligned byte ranges,
  HEAD and untouched download sources.

Validation:

- `cargo test --manifest-path rust/Cargo.toml -p baka-proxy`: 11 passed;
  optional private-file test ignored by default.
- Ran that optional test separately with `BAKA_FLAC_SAMPLE` and
  `BAKA_PCM_OUTPUT`: full supplied sample decoded successfully.
- FFmpeg 9.0.1 decoded both the original FLAC and Rust-generated WAV to raw
  pcm_s16le: identical SHA-256
  `a5d674f34043af87732bc838a5c5f467be4ab2a38a62e4191a599b14bded12b7`.
- No Android audibility or provider-by-provider acceptance claimed yet.

Deployment follow-up for `f42a13f`: `scripts/build-arm64-v8a.bat release`
completed Rust ARM64 and Flutter release builds successfully. Installed
`build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` with `adb install -r`:
Success, retaining app data. The APK reflects the current working tree,
including pre-existing uncommitted player/iOS-related work not included in the
audio fix commit. Installation is not playback acceptance; qq/kw `atmos_plus`
and kg `atmos` listening, seeking and Bluetooth checks remain pending.

Scope: this preserves discrete PCM, not Dolby object metadata or a guarantee of
spatial output. The decoder's canonical six-channel mask is 0x3f (rear surround);
FFmpeg labels the supplied original `5.1(side)`. Custom source channel-mask
metadata is not currently propagated; exact PCM hashes validate channel sample
order, not speaker placement. Physical output routing/mixing remains with the
platform, and Bluetooth stereo output requires separate listening verification.

## User-supplied 5.1 sample — confirmed incompatible preparation layout

Inspected `Q001003FdM3G4bfFVJ.flac` locally (media not added to Git).
Reading its 42-byte FLAC header directly gives:

| Field | Value |
| --- | --- |
| File size | 63411950 bytes |
| Sample rate / bit depth | 44100 Hz / 16 bit |
| Channels | 6 |
| Block size | 4096 samples |
| Minimum / maximum compressed frame | 5882 / 34021 bytes |
| Sample count | 11189721 |

`ffprobe` independently identifies FLAC, `5.1(side)`, and 253.735170 seconds.
Full-file `ffmpeg -v error -i SAMPLE -map 0:a:0 -f null -` completed with exit
code 0 and no decoder errors. This is host decode validation, not Android proof.

For this exact STREAMINFO, the current preparation branch is deterministic:
34021 > 32768, so it does not return the original source; six channels then
trigger the explicit unsupported-layout error. This confirms the existing
Rust preparation limitation affects this sample when served as a probed HTTP
FLAC source. It does not prove the local-file loading path invokes that method.
The maximum frame also exceeds the previously observed platform input ceiling
by 1253 bytes; bypassing preparation is therefore not a sufficient remedy.
No memory corruption has been demonstrated.

The earlier captured six-channel stream declared 32481 bytes, so it must not
be conflated with this sample. Small-frame multichannel platform playback still
needs separate investigation. A fix must address multichannel routing as well
as supported PCM channel layout, not just delete the `channels > 2` guard.
If stereo downmix is chosen for compatibility, explicitly disclose the loss of
discrete surround channels rather than describing it as preserved 5.1/Atmos.

## Collection

- Read existing physical-device buffers with `adb logcat -d -v threadtime`
  and `adb logcat -b all -d -v threadtime`; neither buffer was cleared.
- Device model: 2512BPNDAC; Android 17. Installed app: 0.1.0 (2001),
  last updated 2026-09-14 23:31:20. Installed source revision is unverified.
- Raw logs remain outside Git in the host temporary directory as
  `baka_audio_logcat.txt` and `baka_audio_all.txt`. They contain private metadata
  and signed media URLs; do not commit them.

## Observed evidence

- No `Buffer too small`, `BufferOverflowException`, or ExoPlayer playback-error
  stack was found in the collected buffers. This does not exclude failures
  outside retained logs or errors handled before ExoPlayer source loading.
- At 14:26:54.154 the app configures FLAC at 44100 Hz, **6 channels**, with
  requested max-input-size **32481**. The configured input buffer is **32768**;
  an AudioTrack with channelMask `0x3f` is created at 14:26:54.171.
  This event alone is not evidence of input truncation or successful audibility.
- Other captured FLAC configurations request 12576, 12992, 13869 and 22395 bytes.
- At 14:26:48.594 an earlier stereo AudioTrack logs a one-second zero-data
  interval. This alone does not establish persistent silence or its cause.
- From 14:27:57 through 14:28:32, a 192000 Hz stereo AudioTrack reports repeated
  nonzero amplitudes. This is output evidence for that interval, not proof that
  any of the three reported Atmos quality selections succeeded.
- The logs do not unambiguously associate the reported qq/kw `atmos_plus` and
  kg `atmos` selections with individual preparation errors. Do not assign the
  six-channel event to a particular quality based on its name alone.

## Confirmed code limitation, not yet a confirmed incident root cause

`rust/crates/baka-proxy/src/flac.rs`, `Layout::parse`:

1. Known FLAC maximum compressed frames <= 32768 return the original source.
2. Larger or unknown frame sizes enter Rust PCM preparation.
3. That path rejects `channels > 2` with
   `Unsupported FLAC PCM layout or unknown sample count`.

Therefore a valid multichannel large-frame FLAC is rejected before platform
playback; a small-frame multichannel FLAC still uses the platform codec.
The observed 32481-byte six-channel configuration fits the latter case, not
the former. Enlarging an input buffer alone does not address both cases.

Android playback requests enable `softwareFlac` in `player_service.dart`.
Preparation errors propagate through `playback.rs::try_track`; fallback policy
may obscure the original quality's failure. Existing uncommitted iOS/player
work was left untouched during this investigation.

## Next evidence and acceptance

- Correlate each of the three explicit quality selections with preparation
  diagnostics and timestamps; retain the first error before any fallback.
- Inspect each actual source's magic and STREAMINFO: frame size, channel count,
  bit depth and sample count. Do not infer codec from the Atmos label.
- If the multichannel rejection is confirmed, implement/test the Rust PCM
  channel layout and output policy rather than silently downgrading quality.
- Verify original-quality playback, advancing position, audible output,
  seek/pause/resume and track cancellation on the physical device; distinguish
  Bluetooth output checks from speaker checks.

Validation for this diagnostic-only commit: existing log inspection, source
branch review and `git diff --check`. No application code changed or playback
regression suite/device acceptance run.
