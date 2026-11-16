# Android AV3A playback

The application links `baka-av3a-core` and `baka-av3a-container` 0.1.0 from
crates.io into `libbaka_ffi.so`. Cargo.lock pins the registry checksums.
Media3 keeps its existing source, loader, player/service lifetime, timestamps
and AudioSink. Compressed packets and PCM never cross Dart.

## Pipeline

1. `BakaAv3aExtractorsFactory` wraps the existing progressive extractor factory.
2. For finite MP4 input beginning with `ftyp`, `BakaAv3aExtractor` uses Rust's
   bounded sparse index. It requests source offsets through Media3 rather than
   downloading/copying the whole file. Non-AV3A tracks return to the original
   extractors; network and malformed-media failures retain their errors.
3. The selected `audio/av3a` track feeds a bounded `SimpleDecoder` queue.
   JNI passes direct compressed/float PCM buffers to the Rust decoder.
4. PCM returns to the existing float AudioSink/PV observation path. The native
   adapter permutes side/back surrounds into Android position-mask order and
   sets Media3's explicit channel mask. Height beds with the same channel count
   remain distinct; no downmix, padding or spatial effect is applied.

Immutable model assets are loaded once, lazily on decoder selection. Each
stream owns synthesis/noise/metadata history. Flush resets that history and
release joins the decoder thread before dropping its native handle.

AV3A seek requires codec history replay. The SeekMap returns the first audio
packet; Media3 marks pre-target output decode-only while Rust rebuilds history.
Long seeks are not constant-time random-access decoding.

## Build

The required `model.bin`, `lsf.bin` and checksum manifest are versioned under
`android/app/src/main/assets/av3a/`. A clean checkout includes the assets needed
for local and GitHub Actions builds; no separate download or staging is required.
To update the assets from a compatible source directory:

```sh
python scripts/prepare-av3a-assets.py --source PATH_TO_ASSETS
```

The source directory must contain `model.bin` and `lsf.bin`. Commit both updated
files and the generated `assets.json` together. Gradle rejects missing assets
and native libraries without the required decoder/extractor JNI exports.

`scripts/build-plugin-android.ps1` builds ARM64 by default. Use `-Targets` to
explicitly build another installed Rust target. Manual Flutter test APKs use
`--target-platform android-arm64 --split-per-abi` as usual.

## Scope

This integration handles finite regular/fragmented MP4 and supported channel
beds, including multichannel float PCM. It does not reinterpret object/HOA
transport components as physical speakers. Those profiles need explicit
mapping and are rejected here. The current asset adapter does not supply an
MCR codebook. Raw elementary streams, unknown-length live input and MP4 edit
list presentation mapping are outside this adapter's supported input path.
No room acoustics, binaural processing or head tracking is enabled.

## Validation

Rust adapter tests cover PCM interleaving, asset/input limits, reset/error
history and sparse packet indexing. Tests using external media/assets are
explicitly ignored by default and use `BAKA_AV3A_VALIDATION_ROOT` when run.
Java tests cover direct-buffer offsets, PCM layout, timestamps, flush and
native-handle release. The dedicated fixture-only Android instrumentation
runner exercises JNI PCM equality and native Media3 file/HTTP playback and
seek; private fixtures live in ignored Android-test assets.

`BakaAv3aReleaseJniInstrumentation` calls the retained native entry points by
reflection in an installed R8 release APK. It verifies actual asset loading,
12-channel PCM after Android channel mapping, nonzero input offsets and reset.
It does not rely on un-obfuscated renderer/decoder Java constructors.

The normal AC-4 renderer/policy remains separate. Flutter only adds a codec
label to the existing playback-details display.
