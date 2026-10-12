# Symphonia FLAC 0.6.1 — local seek correction

Source: crates.io `symphonia-bundle-flac` 0.6.1, from
https://github.com/pdeljanov/Symphonia (MPL-2.0). Source copyright headers retained.
Only `src/demuxer.rs` is modified; the decoder is upstream code.

The binary seeker assumed maximum compressed frame size 8096 bytes. For larger
frames, seeking near the end probes inside the last frame and fails with EOF.
Use the actual STREAMINFO maximum (16 MiB format bound if unknown); treat EOF
during binary probing as an upper-bound refinement, not a valid final seek result.
Final sequential scanning still reports actual truncation.

Regression coverage is in `baka-proxy/tests/flac_pcm.rs`: >32 KiB frames, exact
unaligned WAV ranges, EOF suffixes, and seeks with/without a FLAC seek table.
On dependency upgrades, check upstream's seek implementation and rerun those
tests before removing this patch. This directory is the source distribution
for the modified MPL-covered component.
