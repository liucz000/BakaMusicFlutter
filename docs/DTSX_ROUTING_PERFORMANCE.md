# HPX room routing optimization (2026-11-24)

The user requested a new performance pass over DTS:X and AV3A. This narrowly
reopens routing optimization without expanding codec support or changing the
pending M4/M5 device and product acceptance gates.

RoomProcessor previously scanned all 32 possible speaker bits for every sample.
It now extracts active bits once per 256-frame block into a bounded stack array
and visits those routes in ascending-bit order. There is no persistent route
cache, allocation, model-format change, altered gain or reassociated addition.
Profile replacement and layout updates naturally use the next block's mask.

A bitwise test compares routing and dry accumulation against the original loop,
including sparse/high speaker bits, signed zero, zero/negative gains and multiple
channels. Existing room, model replacement, reset, chunking, bypass and HPX tests
remain in the all-features core suite.

Validation (Windows, Rust 1.100.0):

- cargo test -p baka-dtsx-core --all-features: 375 passed, 19 ignored, after
  setting RUST_MIN_STACK=67108864. The initial default-stack run overflowed in
  an existing headphone compressed-session test. Ignored tests include external
  media/model gates and the new manual benchmark.
- cargo clippy -p baka-dtsx-core --all-features --lib --tests -- -D warnings:
  passed without warnings. Targeted rustfmt and staged whitespace checks pass.
- cargo test -p baka-dtsx-core --release --lib active_route_measurement --
  --ignored --nocapture: passed. Each sample routes 1000 blocks of 256 samples,
  three warmups and the median of seven alternating measurement rounds. Input
  construction and active-list preparation are outside the timer. No time
  threshold is asserted.

| Layout | Original route loop | Active route loop |
| --- | ---: | ---: |
| Stereo | 3.451 ms | 1.044 ms |
| 5.1 | 5.582 ms | 2.513 ms |
| 7.1 | 6.522 ms | 3.278 ms |
| 5.1.4 | 8.209 ms | 3.910 ms |

These are routing-only host timings, not full HPX, decoder, battery, FPS or
physical-device measurements. Convolution, reverb, EQ, metadata and compressed
audio handling are unchanged. No real-device or external SDK replay is claimed.
The unrelated untracked tools/oracle/ftoc_capability_probe.c is excluded.

Application import retains base revision 5c16ecf and overlays only room.rs and
room/tests.rs from upstream 3e3985beb79d79ed1344d9140d9c6db8969489bb.
python scripts/sync-dtsx.py --check passes. The imported core all-features suite
also passes 375 tests with 19 ignored and RUST_MIN_STACK=67108864. Application
core strict Clippy (--no-deps) passes. No dependency/model version upgrade,
output-channel change or other upstream source change is included.

Application proxy acceptance:
`cargo test --manifest-path rust/Cargo.toml -p baka-proxy --test dtsx_pcm`
with RUST_MIN_STACK=67108864 passed five tests; one caller-supplied real-media
fixture test was ignored. Cases cover lazy first PCM, byte ranges, MP4 edits,
source isolation, changed remote entities, encrypted sources and rejection of
unsupported input. An initial default-stack invocation overflowed a proxy test
thread; the successful rerun used the larger host stack. This does not claim
Android stack or device validation.
