# Native media proxy

Provides loopback HTTP Range sources for native decryption, source authorization
and bounded PCM decoding. Platform players consume ordinary encoded audio or
virtual WAV ranges; decoded audio never crosses Dart and no whole-track PCM file
is created.

The shared AC-4 playback policy renders supported dynamic A-JOC objects to
explicit twelve-channel 7.1.4 float PCM; channel-coded streams keep their native
layout. Android packet playback and virtual WAV playback call the same packet decoder,
including frame validation, history reset and PCM interleaving. On iOS, identified
AC-4 uses the Rust WAV source directly; other platforms retain their existing
selection policies.
See [the decoder integration](../baka-ac4-core/README.md) for bounds, sample
tests and separate device evidence; current HPX banks bypass 7.1.4 input.

AV3A uses one shared packet decoder for Android and iOS, including model parsing,
CRC checks, speaker ordering and float PCM conversion. Android forwards packets
through JNI; iOS prepares a seekable virtual WAV from finite raw or supported MP4
input. The same versioned model and codebook are available in the native binary;
no device-side download is required. Supported channel beds retain their speaker
layout. Rate-1 MP4 edit lists apply start/end trimming, empty presentation gaps
and repeated media segments to the virtual WAV timeline. Movie/media timestamps
are converted independently to PCM frames; final movie-clock rounding is bounded
by one movie tick. Unsupported rates, malformed edits and nonzero fragmented decode
origins are rejected. Object/HOA rendering is not implemented.
Unknown-length live sources remain outside the AV3A adapter. Each seek reconstructs
decoder history from the beginning, so distant seeks cost more work. iOS admission
rejects recognized unsupported AC-4/AV3A instead of returning it to system decoding.
iOS Pro quality sources are inspected by actual encoding even when the URL has
a generic audio extension; supported AV3A, AC-4, ALAC and E-AC-3 use native PCM.
Pro FLAC uses Rust even when
its frames fit platform buffers. An explicitly returned lower quality retains
its identity. Host PCM tests do not establish Apple build or device playback acceptance.

`resolve_apple()` accepts a provider-neutral `apple-hls` v1 descriptor and an
owning-plugin key callback. It streams Temari-decrypted AAC as virtual MP4, or
decodes ALAC to virtual WAV. E-AC-3 stays encoded for the system player and
offers an optional native PCM fallback. No FFmpeg is added.
See [Apple streaming](src/apple/README.md) for supported VOD layouts and tests.
Real provider/device verification remains separate from synthetic host tests.

`resolve_apple_download()` keeps clear encoded ALAC/AAC/E-AC-3 M4A under the download
task lease. Optional [download conversion](src/transcode/README.md) follows the
desktop off/auto policy: lossless MP4 audio becomes FLAC, AAC/MP3 becomes MP3,
and Dolby/DTS or native containers remain original. Rust streams FLAC or LAME
CBR/V0 into staging; conversion failures retain the completed original download.

`prepare_eac3_playback()` retains the encoded system source and attaches an
optional native fallback using codec metadata or Dolby quality hints. Discovery
and decoding start only when the fallback is requested; a native failure cannot
block system playback. Ordinary programmes retain discrete channels; supported
JOC reconstructs twelve-channel 7.1.4 float PCM with explicit speaker positions.
The bounded reader replays decoder history from the start for nonsequential
ranges, so seek cost grows with the destination time. Only identity MP4 timeline
edits are accepted. Remote input requires Range and stable length; a strong ETag
is pinned when provided, but same-length changes without an ETag cannot be
detected reliably. Owned decryption parents and cancellation remain attached.
Downloads retain encoded audio. See [the adapter](../baka-eac3/README.md) for
supported profiles and renderer limits. PCM topology does not establish the
device's physical output or proprietary renderer equivalence.

`prepare_dtsx_playback()` accepts a supported original DTS UHD MP4 and produces
48 kHz native 5.1/5.1.4 float PCM through the pinned DTS playback worker.
A nonblocking sink stages one chunk and sends it outside the publication gate;
two queued worker packets and two HTTP chunks bound backpressure. Worker stop
interrupts pending remote reads even when the PCM receiver remains open. Numeric
first-PCM diagnostics report elapsed time and source bytes without URLs or keys.
It restores complete history for seeks, preserves edit
timing and handles byte-aligned HTTP ranges. External HTTP sources require strong
ETag, Range and stable length. Registered native QMC/CENC decryption sessions are
retained as the PCM session's parent and use their existing source authorization;
they do not require an ETag on the internal plaintext endpoint. Arbitrary loopback
URLs receive the same validation as other external sources. Original local files
are read directly under scope leases and checked for size/mtime changes. A failed
source follows the caller's existing quality fallback policy. Downloads keep
their original format.

The `dts` quality label describes the requested source. Output preserves six/ten discrete channels.
The extensible WAV uses sides for DTS Ls/Rs and top-front/top-back positions for
DTS Lh/Rh/Lhr/Rhr. The latter is an explicit platform topology approximation;
`audioInfo` retains both original DTS identities and platform speakers. There is
no automatic stereo downmix, object/HPX rendering or guarantee of hardware spatial
output. Media3 1.11.1 consumes the WAV's float subtype and explicit mask rather
than inferring surround speaker positions solely from the channel count.
The shared worker semaphore, bounded output channels and codec cancellation
prevent unbounded decoder/PCM queues; these limits do not establish whole-process
RSS or cold-seek latency guarantees.

The AC-4 decoder uses published `baka-ac4-core = 0.2.2` with a locked registry
checksum. DTS sources are verified with `python scripts/sync-dtsx.py --check`
from the project root. `sync-ac4-core.py --check` verifies only the retained
historical source/fixture snapshot, which is excluded from the workspace. Tests
include generated MP4 inputs, entity changes, edited ranges and optional local PCM
comparisons. Native decoder tests should use release builds.

## Extended Vorbis playback

Every 16-channel Vorbis source uses the application's 16-to-12 policy, regardless
of provider, quality label, filename or `pcmChannelMap`. Native decoding feeds
this matrix in encoded PCM index order:

```text
y0  = x0 + 0.875880063*x8       y1  = x1 + 0.875880063*x9
y2  = x2                      y3  = x3
y4  = x4 + 0.482418120*x8       y5  = x5 + 0.482418120*x9
y6  = x6                      y7  = x7
y8  = x10 + 0.707106769*x12     y9  = x11 + 0.707106769*x13
y10 = x14 + 0.707106769*x12     y11 = x15 + 0.707106769*x13
```

Output is PCM24 at the original sample rate, in
`FL FR FC LFE BL BR SL SR TFL TFR TBL TBR` order. The extensible WAV carries
mask `0x2D63F` (Android Java mask `0xB58FC`). This is an application policy,
not a claim that all 16-channel Vorbis has a standardized authored layout.
`audioInfo` records the neutral processing policy and output speakers.

After mixing, one linked peak limiter applies the same gain to all twelve
channels, including LFE and heights. It preserves polarity and relative levels
and leaves quiet audio at unity gain outside the peak envelope. Its ceiling is
0.999, with finite linear attack ramps over 5 ms and release ramps over 100 ms.
For each frame's required gain `g[k]`, output gain at `n` is the minimum of 1,
`g[n]`, preceding `g[k]+(n-k)/release`, and following
`g[k]+(k-n)/attack` inside those windows. Monotonic deques keep processing
amortized O(1) per frame. This is sample-peak protection, not oversampled
true-peak protection or a recreation of a proprietary limiter.

Lookahead changes delivery latency only. EOS drains every retained frame without
adding silence or changing duration. Each HTTP range restores two seconds of
Vorbis overlap and finite limiter history, processes skipped packets, and returns
the same PCM bytes as sequential playback. Buffers and workers remain bounded;
this does not establish cold-seek latency or whole-process RSS guarantees.
Playback discovery is independent of the software FLAC setting. Downloads keep
the original format.

Other 9-18-channel counts retain encoded order with a zero speaker mask unless
`pcmChannelMap` supplies explicit positions; supplied maps are validated and
sorted into ascending WAVE speaker bits. Unknown layouts also provide a separate
`compatibilitySource`, averaging all channels at 1/N and duplicating mono to L/R.
The shared loader selects that source only after a renderer preparation failure.
This fallback can cancel content and loses directional information. Sixteen
channels use the explicit 12-channel layout and do not generate this fallback.

The output layout permits platform surround/spatial rendering but does not add
an application HRTF, room model or head tracking. Correct WAV topology and host
numerical checks do not establish headphone listening improvement or the actual
physical output route. Device and listening verification remain separate.

Validation covers all sixteen independently measured impulse routes, reversed
polarity, isolated LFE/heights, shared overloaded gain, finite-history recovery,
nonfinite sanitization, and EOF. A generated 16-channel fixture checks native
source discovery with software FLAC disabled, brute-force reference gain/mixing,
PCM24 peak bounds, full length, HEAD and unaligned ranges across peaks, seeks and
EOS. The FFI test exercises the real playback resolver without source labels.

```sh
cargo test --manifest-path rust/Cargo.toml -p baka-proxy --release --lib surround::tests
cargo test --manifest-path rust/Cargo.toml -p baka-proxy --release --test vorbis_pcm --test flac_pcm -- --test-threads=1
cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib playback_tests -- --test-threads=1
```

Media, signed URLs, generated research PCM and raw device diagnostics stay outside
Git. Checked-in audio fixtures are original synthetic signals only.

## PCM packet allocation and byte ranges

FLAC playback retains one interleaved integer scratch vector per GET worker.
Local ALAC/FLAC readers likewise retain one scratch vector across packet reads.
Decoder/math, sample order, packet seek/gap validation and original-file bounds
remain unchanged. Scratch capacity follows the largest decoded packet and is
released with the worker/reader. This removes allocation churn; it does not
promise lower paused-reader RSS, because scratch can remain allocated between
reads. It is packet storage, not a complete-track PCM or source-file copy.

The FLAC worker packs only the requested WAV byte interval into the one owned
buffer transferred to the response queue. It no longer builds a full temporary
PCM byte vector and then clones a range from it. Partial first/last samples,
unsigned PCM8 and signed little-endian PCM16/24/32 remain byte-identical. Queue
ownership, cancellation, backpressure, RIFF headers/padding and ranged source
transport remain unchanged. `flac_pcm_bytes.rs` includes exhaustive short-range
and large-packet frozen-original checks; existing original-file/range/seek and
workspace-revocation integrations cover the whole playback path. Independent
packing timings and their limits are in [the performance review](../../../docs/PERFORMANCE_REVIEW.md).
