# Design and lifecycle

## Desktop behavior and native boundary

Reference: BakaMusic `e11c352ef2823656a9c3c042208e986284852aad`,
`src/common/audio-transcode.ts`, `src/webworkers/audio-transcode.ts`, and
`src/renderer/core/downloader/index.ts`. This is source comparison; the desktop
application was not run during this correction.

Only MP4-family downloads are candidates. Off is the default. Auto uses the
actual codec to select lossless FLAC or lossy MP3; native containers, unknown
codecs and surround/object codecs remain untouched. ALAC, MP4-FLAC, AAC and MP3
have native decoders; integer PCM is also available. Other recognized lossless
codecs need an available decoder or retain the original. No lossy-to-FLAC choice
is exposed. FLAC integer depths above 24 and multichannel MP3 are unsupported
and retain the input. Broader desktop libmpv decoder coverage remains a limit.

The converter accepts an input path, staging handle, mode, MP3 rate and task
check/progress callbacks. The FFI job owns cancellation, workspace admission and
publication. Flutter owns options, tags and queue state. Codec/staging failures
are optional conversion failures: the original is tagged and the download still
completes with a warning. Cancellation/revocation stop processing and cannot
publish a partial output. Diagnostics crossing FFI use fixed error codes.

## Bounded encoding

Decoding consumes one packet at a time. FLAC uses 4096-frame blocks and repairs
STREAMINFO to report a fixed block size, excluding the short final block. Signed
integer samples retain their scale; ALAC bit depth comes from its codec cookie.
The STREAMINFO MD5 is unspecified (zero); tests independently compare every
lossless sample. Decoder layout changes, invalid layouts and empty output fail.

MP3 uses LAME via the Rust mp3lame-encoder wrapper, not a subprocess. Default V0
uses MTRH VBR quality 0; 192/256/320 kbps use explicit CBR. Full-scale i32 input
avoids a preliminary PCM16 truncation. LAME owns bounded resampling; high input
rates choose 44.1/48 kHz. No hidden multichannel downmix or gain normalization
occurs. Flushing completes audio and replaces the reserved first frame with the
Xing/Info frame, including seeking and encoder delay/padding, before tagging.

## Publication and recovery

Jobs stage beside the source, sync, recheck source length/mtime and publish
without overwriting existing files. Cancellation and revocation are checked
between decode packets and at publication. Native conversion never deletes its
input. Flutter records the output checkpoint, writes metadata/cover/lyrics,
persists completion and only then removes the transferred input. Failed or
interrupted conversion retains the source; interrupted cleanup may leave both
files. Finalized output survives cancellation and can resume postprocessing.

Settings apply to both ordinary native downloads and the iOS postprocessing
path. They default to original/V0 and do not alter existing completed downloads.
Legacy integer MP3 rate preferences are restored where supported. iOS linking,
background conversion and device verification remain pending.

## Change history

### 2026-11-16 - Align automatic conversion with desktop downloads

Replaced forced FLAC/MP3 selection and fatal conversion errors with off/auto,
codec-based selection and original-file fallback. Replaced Shine CBR/Rubato with
LAME CBR/V0 and finalized seek metadata. Added real file and queue regressions;
kept task admission, collision-safe publication and durable output cleanup.

### 2026-11-25 - Reuse FLAC encoder scratch

Retain one input block, planar FrameBuf and ByteSink per encoder. Fill only
remaining block capacity and clear completed blocks to avoid tail copies.
Keep exact frame boundaries, final filled size and STREAMINFO repair; compare
complete bytes to the original across 180 fragmentation/layout/depth cases.
Box state once per conversion to keep the enum compact. Allocation accounting
is test-only; compression, task admission/publication and source handling stay
unchanged. Measurements are host Rust allocation counts, not device throughput.
