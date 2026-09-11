# wy master diagnosis — 2026-09-11

## Confirmed device failure

The connected physical device (model 2512BPNDAC) logged this sequence in the
BakaMusic process at 12:48:15. The emulator was excluded from collection.

```text
ComponentName: c2.android.flac.decoder
sample-rate = 192000
max-input-size = 65850
MediaCodec: memoryDecrease set audio max input size to 16384
CCodec: client requested max input size 16384 ... component recommended (32768)
max-input-size = 32768
MediaCodecAudioRenderer: Buffer too small (32768 < 43882)
MediaCodecAudioRenderer: Buffer too small (32768 < 61380)
```

The device media stack overwrites the player's requested input size. The final
32 KiB buffer is smaller than compressed FLAC frames. Repeated codec flush/start
cycles follow; the captured process log contains 257 buffer-too-small errors.
This is direct evidence of the playback stall, not an API/CDN denial and not proof
that the device rejects 192 kHz itself. The precise later atmos fallback event
was not captured, so its trigger remains to be correlated with playback timings.

Total file size does not predict compressed frame size. Other providers' larger
files can work when their frame layout fits the buffer. Do not special-case
the wy/master labels: other large-frame FLAC streams can encounter the same bug.

## Independent transport checks

For song 3427211241, the supplied endpoint returned master in 0.47 s. A ranged
request retrieved the first 2 MiB in 0.32 s. The response was HTTP 206 with a
valid Content-Range. The file begins with `fLaC`, not encrypted data, and its
first audio frame starts at byte 8288 (no enormous embedded-artwork prefix).

Partial local files inspected with ffprobe:

| Quality | Sample rate | Bit depth | FLAC block size |
| --- | ---: | ---: | ---: |
| master | 192000 | 24 | 16384 |
| flac | 48000 | 16 | 1024 |
| atmos | 96000 | 24 | 8192 |

The sample master STREAMINFO maximum compressed frame size is 77749 bytes.
The device log above belongs to the device's playing stream, whose maximum
frame size is 65850; these are separate observations, not asserted to be the
same song.

Running the unmodified local wy.js through the actual Rust PluginHost returned
master/flac/atmos URLs in 199/114/101 ms respectively. Both the user-supplied
request credential and the separate credential already in the sample plugin
returned successful URLs. Credentials and signed URLs are deliberately omitted.
These measurements describe the desktop network path, not the phone's network.

The CDN reports `audio/mpeg` even for these FLAC files. That is not the observed
failure: the device selected `audio/flac` and `c2.android.flac.decoder` correctly.

## Artwork is a separate confirmed defect

The same process logged an HTTP 403 loading its wy notification artUri.
Requesting that image with a Dart User-Agent returned 403; the shared player
image headers returned 200 (413297 bytes). See [notification fix](NOTIFICATION_ARTWORK.md).

## Playback remediation

Android playback now requests Rust software decoding for FLAC streams whose
STREAMINFO maximum compressed frame exceeds 32 KiB, or does not declare a
maximum. Increasing URL timeouts or merely requesting a larger codec input
buffer would not address the observed system rewrite.

`baka-proxy` probes only the 42-byte FLAC header, decodes with Symphonia in a
bounded blocking-worker pool and exposes a seekable PCM WAV loopback stream.
The original sample rate and integer bit depth are retained. Arbitrary WAV byte
ranges map to accurate FLAC sample seeks; HTTP Range, cancellation and two-chunk
backpressure prevent whole-file buffering. Downloads continue to receive the
original FLAC source. Selection is based on actual FLAC metadata, not provider
or quality labels. Android documents the FLAC library extractor versus platform
decoder distinction:
https://developer.android.com/media/media3/exoplayer/supported-formats

Automated coverage uses generated 8/16/24/32-bit FLAC fixtures and includes
byte-exact PCM, unaligned/suffix ranges, seeks with and without a seek table,
far seeks, truncation, ignored origins, worker cancellation and the pre-existing
encrypted proxy suite. The affected physical device was subsequently verified:
wy master starts and advances through this path without the former decoder loop.

## Repeatable host-only check

Create a local JSON file containing the track object (for example
`{"id":"3427211241"}`), then run from `rust/`:

```powershell
cargo run -p baka-plugin-host --example diagnose_media_source -- PATH_TO_PLUGIN PATH_TO_TRACK_JSON
```

This prints quality, elapsed milliseconds, outcome and URL presence, not signed
URLs. It isolates plugin resolution; it does not test the platform decoder or
the playback coordinator's concurrent metadata work and three-second deadline.
Device logs and partial media are kept only under ignored `artifacts/tmp/`.
