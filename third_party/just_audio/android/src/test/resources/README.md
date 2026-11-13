# DTS WAV platform fixtures

`dtsx51.wav` and `dtsx514.wav` are original synthetic 48 kHz float32 WAVs,
with two frames and six/ten channels. For channel c (zero-based), their values
are `(c + 1) / 32` in the first frame and its negative in the second.
The extensible headers have speaker masks 0x60f and 0x2d60f, respectively.

The Rust proxy unit test compares its actual generated headers against these
fixtures. `BakaDtsxWavTest` runs the real Media3 1.11.1 extractor under Robolectric
and checks float encoding, channel counts, explicit AudioTrack masks and PCM
bytes. These are parser/format tests, not audio hardware or listening evidence.

The 5.1.4 adapter explicitly maps DTS Lh/Rh/Lhr/Rhr to WAVE TFL/TFR/TBL/TBR.
This retains separate height channels and topology, not exact DTS speaker angles.
