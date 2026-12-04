# Android AV3A playback

The application links published `baka-av3a-core` and `baka-av3a-container` 0.1.2
from crates.io into `libbaka_ffi.so`. The workspace manifest pins both versions;
Cargo.lock pins their registry checksums. Release 0.1.2 includes the validated
per-line neural normalization and short-window IMDCT workspace optimizations.
No Git or sibling-checkout dependency is required.
Media3 keeps its existing source, loader, player/service lifetime, timestamps
and AudioSink. Compressed packets and PCM never cross Dart.

## Pipeline

1. `BakaAv3aExtractorsFactory` wraps the existing progressive extractor factory.
2. For finite MP4 input beginning with `ftyp`, `BakaAv3aExtractor` uses Rust's
   bounded sparse index. It requests source offsets through Media3 rather than
   downloading/copying the whole file. Non-AV3A tracks return to the original
   extractors; network and malformed-media failures retain their errors.
3. The selected `audio/av3a` track feeds a bounded `SimpleDecoder` queue.
   JNI passes direct compressed/float PCM buffers to the shared Rust packet
   decoder also used by iOS virtual-WAV playback. Frame validation, model parsing,
   history reset, speaker ordering and PCM conversion have one implementation.
4. PCM returns to the existing float AudioSink/PV observation path. The shared
   decoder permutes side/back surrounds into speaker order; the Android adapter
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
MCR codebook. The Android packet adapter does not accept raw elementary streams,
unknown-length live input or MP4 edit-list presentation mapping. The iOS virtual
WAV sink accepts finite raw streams and applies rate-1 MP4 edits, including trim,
empty gaps and repeated media spans. It converts movie and media clocks to PCM
frames and reconstructs coded history before emitting edited samples. Nonzero
fragmented decode origins and unsupported edit rates remain rejected.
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

## 2026-11-24 normalization dependency update

The initial dependency update used fixed Git revision `4908e42`; after publishing
0.1.1, both packages use the formal crates.io release. It shares normalization
input squares per spectral line while preserving float accumulation order.
Models, LSF assets, channel mapping and
JNI APIs are unchanged. This is a source/build integration; an installed app
continues using its existing library until rebuilt and installed.

Windows host, Rust 1.100.0, using the updated locked dependencies:

- `cargo test --locked --manifest-path rust/Cargo.toml -p baka-av3a-core --lib`:
  34 passed, two optional tests ignored, including the new float-bit/error-state
  normalization regression.
- `BAKA_AV3A_VALIDATION_ROOT` set to existing ignored local acceptance assets,
  `cargo test --locked --manifest-path rust/Cargo.toml -p baka-ffi --test av3a_packet_adapter -- --include-ignored --skip pcm_serialization_measurement`:
  four passed. The external 12-channel sample matches independent signed-16 PCM
  after Android reordering; reset reproduces original float bytes, and rejected
  input leaves the next decode consistent with a clean decoder.
- Locked workspace `cargo check` passed. Targeted Clippy completed with existing
  FFI warnings elsewhere. The dependency tree has a single AV3A core revision.
- `cargo check --locked -p baka-ffi --target aarch64-linux-android`, run from
  `rust/` with the same NDK 29 CC/AR/linker environment as
  `scripts/build-plugin-android.ps1`: passed. The initial shell lacked the NDK
  compiler variables; configuring them resolved that environment failure.
  This checks the production target without linking/installing a release library.

The upstream host normalization timing results are not an application decoding,
battery or device performance measurement. No new APK or installed-device
listening/performance evidence is claimed by this dependency update.

After switching to published 0.1.1, the four adapter tests above and the Android
arm64 locked check were rerun successfully. The dependency tree resolves one
registry core shared by the container and adapter. The published upstream
workspace passed 190 tests (34 optional tests ignored) and strict Clippy.

## 2026-11-24 published short-window workspace update

Core and container now use published 0.1.2 with exact manifest versions and
registry checksums. Short-window synthesis reuses 1.5 KiB of local workspace
across eight IMDCT blocks, removing 24 temporary allocations per channel/frame.
The float operation order, channel mapping, overlap/error/reset behavior and
checkpoint state remain unchanged. Models and codebooks are unchanged.

The upstream release passed 192 workspace tests (35 optional/manual ignored),
strict Clippy and Cargo package verification. Its six local release mode-matrix
tests had passed against the existing independent records before publication;
the version bump changes no runtime source.

Application validation using the registry packages, Windows / Rust 1.100.0:

- `cargo test --locked -p baka-av3a-core --test synthesis_workspace`: two passed,
  one manual benchmark ignored. The pre-change PCM bit hash and failure/reset
  tests pass from the downloaded package.
- The four `av3a_packet_adapter` tests listed above passed again, including the
  local multichannel acceptance sample and error-history checks.
- The dependency tree contains one registry core 0.1.2 shared with container
  0.1.2. No Git or local decoder override is used.
- `cargo check --locked -p baka-ffi --target aarch64-linux-android` passed with
  NDK 29/API 24 CC/AR/linker variables configured. No APK/device test was performed.
