# Native media proxy

Provides loopback HTTP Range sources for native decryption, source authorization
and bounded PCM decoding. Platform players consume ordinary encoded audio or
virtual WAV ranges; decoded audio never crosses Dart and no whole-track PCM file
is created.

`resolve_apple()` accepts a provider-neutral `apple-hls` v1 descriptor and an
owning-plugin key callback. It streams Temari-decrypted AAC as virtual MP4, or
reuses the existing Symphonia ALAC reader for virtual WAV. No FFmpeg is added.
See [Apple streaming](src/apple/README.md) for supported VOD layouts and tests.
Real provider/device verification remains separate from synthetic host tests.

`resolve_apple_download()` keeps clear encoded ALAC/AAC M4A under the download
task lease. Optional [download conversion](src/transcode/README.md) follows the
desktop off/auto policy: lossless MP4 audio becomes FLAC, AAC/MP3 becomes MP3,
and Dolby/DTS or native containers remain original. Rust streams FLAC or LAME
CBR/V0 into staging; conversion failures retain the completed original download.

`prepare_dtsx_playback()` accepts a supported original DTS UHD MP4 and produces
48 kHz native 5.1/5.1.4 float PCM. It restores complete history for seeks, preserves edit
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

Imported decoder sources are verified with `python scripts/sync-dtsx.py --check`
and `python scripts/sync-ac4-core.py --check` from the project root. Tests include
generated MP4 inputs, entity changes, edited ranges and optional local PCM
comparisons. Native decoder tests should use release builds.

## Extended Vorbis playback

`prepare_vorbis()` preserves 9–18 encoded channels as virtual PCM24 WAV.
Vorbis defines speaker order only through eight channels; a QQ Galaxy 7.1.4
quality label or a count of twelve does not establish encoded speaker positions.
Without `pcmChannelMap`, the WAV retains encoded order with a zero speaker mask.
A supplied map is validated and reordered into ascending WAVE speaker bits,
with evidence labelled provider-declared rather than independently verified.

For an unknown layout, preparation also returns a separate
`compatibilitySource`. It averages all channels at 1/N and duplicates the result
to L/R. This is mono content carried by two channels: it loses stereo direction
and may cause cancellation or altered balance. The shared playback loader only
selects it after an explicit renderer/format preparation failure. It is not the
default for every Galaxy track and is not binaural or spatial rendering.
Retaining twelve discrete channels likewise does not prove correct physical
speaker placement. The proxy has no QQ-specific HRTF or room renderer.

Analysis of QQ Music 20.9.8.8 (7608) on 2026-11-19 found a libvorbisfile Ogg
decoder producing signed little-endian PCM16 and separate SuperSound spatial
and device branches. The exact 714 resource's live effect chain and speaker
mapping remain unverified. Do not copy the AV3A adapter's 7.1.4 permutation
into this path solely because the advertised channel counts match.

The existing private `supplied_vorbis_sample` test passed on a caller-supplied
12-channel, 44100 Hz sample: 6130029 frames, full PCM/HEAD/range/seek consistency.
Against FFmpeg float32 at the same encoded indices, PCM24 maximum absolute
error was 2.980232238769531e-7 and RMSE was 3.6652862071695515e-8.
These are host decoder checks, not QQ renderer equivalence or listening proof.
To reproduce, set `BAKA_VORBIS_SAMPLE` and `BAKA_PCM_OUTPUT` to private paths,
then run from the project root:

```sh
cargo test --manifest-path rust/Cargo.toml -p baka-proxy --test vorbis_pcm supplied_vorbis_sample -- --ignored --exact
```

Media, signed URLs, generated PCM and raw device diagnostics stay outside Git.
