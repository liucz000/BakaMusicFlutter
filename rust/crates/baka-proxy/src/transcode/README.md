# Download conversion

Automatic conversion follows BakaMusic desktop `src/common/audio-transcode.ts`
and `src/renderer/core/downloader/index.ts` at commit `e11c352ef2823656a9c3c042208e986284852aad`.
The default is off; auto only inspects MP4/M4A/M4B/M4R downloads. Actual lossless
codecs select FLAC and AAC/MP3 select MP3. Existing native containers, unknown
codecs and Dolby/DTS audio remain original. There is no forced output format.

Symphonia decodes supported audio packet by packet. FLAC preserves the input
rate, channels and integer bit depth through 24 bits. LAME supports mono/stereo,
192/256/320 kbps CBR or V0 VBR (default), with internal resampling and a finalized
Xing/Info seek table. Unsupported decoders, layouts or bit depths retain the
original download with a conversion warning; tags and completion still follow.

Rust writes bounded encoder blocks into a caller-owned staging file without
FFmpeg, a subprocess or a full PCM file. The task-bound FFI publishes without
clobbering existing files. Flutter checkpoints the actual output, writes tags,
persists completion, then removes only the successfully converted download input.
Local source files and already completed downloads are outside this workflow.

`tests.rs` verifies ALAC/MP4-FLAC sample identity, automatic AAC selection, actual
CBR/VBR frame rates, seek tables, high-rate/mono duration, preserved codecs and
cancellation. FFI tests verify collision/revocation; Flutter integration tests
exercise real downloads, conversion failure, tagging, cleanup and restoration.
See DESIGN.md and THIRD_PARTY_NOTICES.md for lifecycle and dependencies.

## Scratch ownership

Each FLAC conversion owns and reuses a single interleaved 4096-frame block,
planar FrameBuf and encoded ByteSink. Packet tails fill the remaining input
capacity instead of growing beyond one block and shifting after each frame.
Filled-size tracking excludes stale samples in the final short frame; clearing
the sink resets its bit length while retaining capacity. The state is boxed once
per conversion, so scratch reuse does not enlarge every Encoder value on stack.
`flac_buffer_tests.rs` freezes the prior encoder, compares entire file bytes
across fragmentation/channel/depth boundaries and counts Rust allocations with
thread-local test-only System forwarding. No codec parameters or output format
change accompanies this reuse. See [the performance review](../../../../../docs/PERFORMANCE_REVIEW.md) for measured scope.
