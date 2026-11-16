# Conversion dependencies

- Symphonia 0.6.1, MPL-2.0: https://github.com/pdeljanov/Symphonia
  Existing decoder; AAC, MP3 and PCM features enabled for conversion/tests.
- flacenc 0.5.1, Apache-2.0: https://github.com/yotarok/flacenc-rs
  Vendored in `rust/vendor/flacenc` with original LICENSE. BAKA_PATCHES.md
  documents the sample-rate verification patch for 176.4/192 kHz.
- mp3lame-encoder 0.3.0 and mp3lame-sys 0.2.0, LGPL-3.0:
  https://github.com/DoumanAsh/mp3lame-encoder and
  https://github.com/DoumanAsh/mp3lame-sys
  Native LAME C sources bundled by mp3lame-sys (`lame-4.0`) are compiled by cc
  into the Rust library; no external executable is required. Preserve both
  wrapper licenses (LAME_WRAPPER_LICENSE) and bundled LAME LGPL-2.0 license
  (LAME_LICENSE). Exact source archives are available at:
  https://crates.io/api/v1/crates/mp3lame-encoder/0.3.0/download and
  https://crates.io/api/v1/crates/mp3lame-sys/0.2.0/download
  Cargo.lock and the normal native build scripts permit rebuilding/relinking
  with modified libraries. Distributors must preserve the relevant notices
  and comply with LGPL source/relinking obligations.
