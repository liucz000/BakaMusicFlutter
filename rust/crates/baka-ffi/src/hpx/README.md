# Headphone spatial audio

Android music playback applies the Rust HPX renderer at the shared Media3 PCM
sink. Platform-decoded stereo music and native-decoded DTS/AC-4/AV3A use the same
effect. Flutter exposes controls, never PCM. The default is disabled.

Supported PCM rates are 44.1, 48 and 96 kHz; input layouts are mono (duplicated),
stereo, 5.1, 7.1 and 5.1.4. Output is stereo float32 for headphones. Unsupported
rates/layouts retain the original platform output. Explicit channel masks must
match a supported speaker order; the stereo output uses Android's channel mask.
Multichannel selects its
native bank; the four user modes apply to stereo/mono. Correction has in-ear,
on-ear and over-ear profiles. At 96 kHz the processor uses its 48 kHz low band.

## Ownership and bounds

`mod.rs` validates enums, restores a versioned file and atomically saves changes
before publishing them. Corrupt preferences remain on disk and fall back to
disabled defaults until the user saves. Both workspaces initialize this store
before playback restore. `models.rs` lazily caches validated bank templates and
validates bound selections; each sink owns a separate mutable processor.

`jni.rs` borrows direct buffers synchronously after checking capacities, frame
bounds and non-aliasing. No pointer is retained. At most eight sessions exist;
each call consumes at most 1024 input frames and emits at most 8192 bytes. Model
preparation uses a separate 8 MiB stack outside the write callback. `pcm.rs`
normalizes integer/float input, rejects invalid/nonfinite PCM, compensates initial
renderer latency and drains exactly the input duration. Encoding/layout errors
fail the active effect rather than reporting unprocessed samples as processed.

Media3 sink backpressure retains one output buffer and never processes the same
input twice on retries. Enabled effects disable encoded passthrough/offload.
Flush, discontinuity, seek and source replacement discard the previous DSP
history. These are fresh effect histories, not DTS+HPX joint-history checkpoint
reconstruction; the DTS decoder independently preserves its reconstruction
contract. Gapless uninterrupted effect history is not promised.

Changing settings reloads the current track at its position and actual quality,
preserving paused/playing intent. An in-progress source load, video playback, or
an online session retained while in the local workspace applies controls on its
next sink configuration instead of creating another source request.

## Models and reproducibility

All 40 assets are committed research outputs from `Zencok/baka-dtsx` revision
`82d40a945bfe825cd1810779dbc06f56c1ab19d3`. `MODELS.json` pins exact SHA-256
values. They include 12 complete banks, 21 bound selections, six correction
profiles and the original catalog. Required internal provenance stays here;
ordinary product screens show functional names only. No SDK, media or research
executables are bundled.

Run `python scripts/sync-hpx-models.py --check` from the repository root. Reimport
only committed bytes with `--upstream ../baka-dtsx --revision <commit>`.
`.gitattributes` preserves binary assets and the catalog's original CRLF bytes.

## Validation

Rust unit coverage checks all banks/presets, short-track duration, fragment
invariance, mode-dependent output, fresh state, integer normalization, invalid
input, persistence and corrupt restore. Java tests check partial writes, EOS
draining, reset and unsupported-format bypass. Flutter tests check serialized
saves, failed writes and current-track reload intent. See
`docs/DTSX_INTEGRATION.md` for build/device evidence. Desktop/iOS output sinks
are not integrated and do not expose the controls.
## PCM input conversion (2026-11-25)

`pcm_input.rs` selects the byte format once per input block, converts a flat
sample slice, and converts mono only once before duplicating it. Arithmetic,
endianness, amplitude/nonfinite rejection and all Session buffer checks remain
unchanged. No DSP model, mixing, gain or latency change is involved. Frozen
original conversion tests compare output bits for all nine encodings and five
input layouts, including signed zero, subnormals, invalid floats and untouched
output tails. An ignored optimized host benchmark lives beside these tests;
see [the performance review](../../../../../docs/PERFORMANCE_REVIEW.md) for measurements and device limitations.
