# AC-4 integration boundaries

The standalone repository is the algorithm upstream. `UPSTREAM.json` records
its full commit, checksums and local patches (currently none). Import sources
are byte-identical; this directory's Cargo manifest, README and design notes
belong to the app. Immutable lookup/window tables initialize lazily once, while
each decoder owns transform workspace and mutable frame history.

Android's existing just_audio/Media3 backend owns source authorization, CENC
proxy URLs, original-file access, demuxing, timestamps, seeking, output routing,
notifications and playback state. `BakaAc4AudioRenderer` is an additional audio
renderer after platform renderers. It consults Media3's codec capabilities for
the actual format; it does not decode audio during capability queries. Unknown
capability retains the platform-first attempt. Clear compressed packets reach
Rust only after software selection. DRM encrypted packets are rejected.

`baka-ffi/src/ac4_decoder.rs` validates bounded input/output sizes and produces
interleaved little-endian f32 in ascending channel-mask order. `ac4_jni.rs`
validates direct-buffer addresses, capacity, ranges and disjointness before
constructing Rust slices. The Java decode call owns exclusive buffer use until
it returns. A bounded native handle registry and per-decoder lock isolate state;
releasing one handle does not invalidate another active decode call. Input is
limited to 1 MiB and output to 2048 samples x 12 channels x 4 bytes. Errors do
not become silent audio. Layout changes within one stream are rejected.

The Media3 decoder uses two input and two output buffers on its own thread.
Zero-output pre-iframe packets are skipped; packet timestamps remain with PCM.
Flush recreates native mutable state before decoding the next packet rather
than trusting upstream `flush` to clear every history array. Decoder release
joins the Java decode thread before freeing its native state. PCM does not
cross Dart or become a full-file WAV/cache copy. Full QMF stays enabled.

Platform codec failures allow one AC-4-only retry per source, disabling platform
audio renderers for that source and retaining its position/playWhenReady. Source
and sink errors are excluded. New loads and media-item transitions clear this
decision. No device-wide codec blacklist is persisted. Native Rust panics must
be prevented by validation and robustness tests: the production workspace uses
`panic=abort`, so `catch_unwind` is not an abort recovery mechanism.

Current integration is Android only. Other platforms keep their current
playback paths; no iOS decoder implementation or device parity is claimed.
Device evidence and outstanding limitations belong in the integration review.
