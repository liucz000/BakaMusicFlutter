# Baka AC-4 core

The application now uses published `baka-ac4-core = 0.2.2` from crates.io,
including the validated spread-panner and fixed-band mapping optimizations.
This directory is excluded from the Cargo workspace and is not the runtime
decoder dependency. Its frozen
fixtures, license and source provenance remain available for existing integration
tests; `sync-ac4-core.py --check` verifies this historical snapshot only.

## Historical source integration

Pure Rust packet decoder (upstream 0.2.0) imported from the standalone open-source
[baka-ac4 repository](https://github.com/Zencok/baka-ac4).
The app owns this Cargo manifest and integration adapters. Algorithm sources,
tests, fixtures and examples are imported unchanged and pinned in `UPSTREAM.json`.
The upstream GPL-3.0-or-later license and attribution are retained in `LICENSE`
and `NOTICE`.

```powershell
python scripts/sync-ac4-core.py --check
python scripts/sync-ac4-core.py --upstream ../baka-ac4
cargo +1.100.0 test --manifest-path rust/Cargo.toml -p baka-ac4-core --release
```

Run synchronization from the app checkout. It refuses to overwrite modified
imported files or import an uncommitted core. Make algorithm changes upstream,
validate and commit them there, then explicitly import that revision here.
No sibling checkout is needed to build this application.
Keep imported files byte-identical to upstream; do not reformat them with a
workspace-wide formatter. Git attributes preserve their original line endings.

The pinned revision includes spread-panner neighbor reuse and contiguous probe
buffers, with bitwise gain-equivalence and allocation regression tests. Host
measurements and validation limits are recorded in
[`docs/AC4_PANNER_PERFORMANCE.md`](../../../docs/AC4_PANNER_PERFORMANCE.md).

`decode_frame_into` consumes one compressed packet and reuses caller-owned
planar f32 buffers. Full QMF processing is the default. The imported core also
provides explicit opt-in dynamic A-JOC object reconstruction and speaker rendering
to stereo, 5.1, 7.1, 5.1.4 and 7.1.4. The application's Android packet adapter
and lazy PCM proxy use `baka_proxy::new_ac4_playback_decoder`: dynamic A-JOC
objects render to twelve 7.1.4 speaker feeds, while channel-coded streams retain
their original layout. WAVE mask `0x2d63f` and its Android equivalent `0xb58fc`
preserve FL/FR/FC/LFE/BL/BR/SL/SR/TFL/TFR/TBL/TBR order. Seeking clears history
and preserves this configuration. Platform decode still has precedence.

The PCM proxy accepts up to twelve channels and retains lazy source reads,
authorization and byte-accurate ranges. Android uses the decoded mask, and
capability checks account for A-JOC inputs advertising 21 object signals.
The current HPX banks do not accept 7.1.4; twelve-channel PCM bypasses that
effect. Speaker-feed rendering does not establish hardware spatial output,
headphone binaural rendering or perceptual correctness. No new limiter or
loudness normalization is applied to float PCM.
Bed/mixed object assignments remain unsupported; real-stream validation of
ACPL's success path remains pending.
Debug parsing has large temporary stack frames; upstream debug robustness
tests use a dedicated 64 MiB thread stack. Production Android native libraries
must use the optimized release build.

See the repository's root README for application platform status. A decoder
unit test does not establish playback support on a particular device.

Host checks (external acceptance media is not committed):

```powershell
cargo +1.100.0 test --manifest-path rust/Cargo.toml -p baka-proxy --release --lib --test ac4_packet_adapter ac4
$env:BAKA_AC4_IMMERSIVE_DIR = '<local sample directory>'
cargo +1.100.0 test --manifest-path rust/Cargo.toml -p baka-proxy --release --lib --test ac4_packet_adapter ajoc_714 -- --ignored --nocapture
```

Acceptance media uses `dolbyajoc448-first48.ac4` and
`dolbyajoc1500-first48.ac4`. Tests compare exact interleaved rendered PCM,
explicit masks, nonzero height feeds, seek/error resets and HTTP ranges.
See [the device probe](../../../tools/ac4-device-probe/README.md) for separate
system codec/JNI/AudioTrack evidence and its limits.
