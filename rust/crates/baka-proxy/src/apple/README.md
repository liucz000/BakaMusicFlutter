# Apple audio streaming

Provider-neutral SAMPLE-AES playback for `apple-hls` version 1 descriptors.
Business API calls are implemented by the registered plugin, through `KeyProvider`.
The adapter returns a loopback MP4 for AAC or WAV for ALAC. Symphonia's existing
ALAC reader accepts this virtual seekable MP4; local FD handling is unchanged.

Files: `playlist.rs` validates VOD byte ranges; `prepare.rs` downloads bounded
layouts and indexes fragments; `mp4.rs` and `mp4/` parse boxes and rebuild tables;
`mod.rs` owns validated templates, decryption and a 24 MiB fragment cache;
`session.rs` exposes HTTP Range through the existing proxy and bounded workers.

Tests: `cargo test -p baka-proxy apple --lib`. Synthetic AAC/ALAC audio and a
synthetic template exercise crypto, decoding, seeking, refresh and revocation.
See DESIGN.md for supported layouts and unresolved device validation.
