# Atmos playback triage — 2026-09-16

Status: investigation open; no playback fix or device acceptance claimed.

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
