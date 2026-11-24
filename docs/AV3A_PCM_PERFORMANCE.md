# AV3A Android PCM serialization

2026-11-24: the packet adapter detects whether the validated Android channel
mapping is identity once per packet. Identity layouts serialize contiguous
float32 samples to little-endian bytes in one pass. Layouts that require back/side
reordering retain the previous nested loop. Float values, speaker mapping,
finite-sample validation, reset behavior and output headroom are unchanged.
That serialization change initially used published `baka-av3a-core = 0.1.0`.
The subsequent dependency integration adds per-line neural normalization reuse,
first at upstream `4908e42` and then through published core/container 0.1.1.
Published core/container 0.1.2 additionally reuse short-window IMDCT workspace.
Model and codebook assets remain unchanged. Current dependency validation
is recorded in `third_party/just_audio/AV3A_INTEGRATION.md`.

The new independent integration target compiles the production adapter without
requiring every FFI unit test to compile:

```powershell
cargo test --manifest-path rust/Cargo.toml -p baka-ffi --test av3a_packet_adapter
cargo clippy --manifest-path rust/Cargo.toml -p baka-ffi --test av3a_packet_adapter --no-deps
```

Three tests pass. The new byte-equivalence test covers all eight Android speaker
mappings, 0/1/127/1024 frames, signed zero, subnormal floats, headroom and untouched
output suffixes. One external-media test and the manual benchmark are ignored by
default. The existing full FFI unit-test command initially could not compile
concurrent edits in `lyric_render.rs`; those files were left untouched.
Clippy completed with warnings elsewhere, none in the adapter or its test target.

Windows, Rust 1.100.0: the production adapter was compiled directly using
`rustc --edition=2024 --test -O` linked against the already-built published
AV3A host rlib. `pcm_serialization_measurement --ignored --nocapture` compares
the old and new serializers in one executable. Each sample converts 10,000
packets of 1024 frames, with three warmups and the median of seven alternating
measurements. PCM construction is outside the timer; serialization includes
the identity check. No elapsed-time threshold is asserted.

| Configuration | Channels | Original total | Optimized total |
| --- | ---: | ---: | ---: |
| 1 (identity) | 2 | 12.852 ms | 0.775 ms |
| 2 (identity) | 6 | 31.310 ms | 2.329 ms |
| 3 (reordered) | 8 | 41.430 ms | 41.465 ms |
| 8 (identity) | 10 | 51.879 ms | 8.992 ms |
| 10 (reordered) | 12 | 59.535 ms | 60.594 ms |

These results measure only byte serialization; they are not neural decoder,
end-to-end playback or physical-device performance measurements. No new APK,
device validation, or external-media decode acceptance is claimed.
