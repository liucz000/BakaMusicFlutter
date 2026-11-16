# flacenc 0.5.1 provenance

Source: crates.io flacenc 0.5.1, https://crates.io/crates/flacenc/0.5.1
Upstream: https://github.com/yotarok/flacenc-rs (Apache-2.0; LICENSE retained).

The crate source, manifest, build script and upstream README are retained.
Local changes:

1. `src/component/verify.rs`: permit sample rates 1..=384000 instead of <=96000.
   Upstream's frame sample-rate enumeration already supports 176.4/192 kHz and
   explicit rate encodings. Baka bounds source rate to 384 kHz, retains the real
   rate and verifies high-rate PCM through decode/roundtrip tests. This removes
   a subset restriction; it does not resample lossless output.
2. Remove the manifest's package-local release profile; the application workspace
   owns build profiles. Exclude this vendor package from workspace test discovery.

No algorithm or SIMD changes. Use stable Rust with default features disabled.
