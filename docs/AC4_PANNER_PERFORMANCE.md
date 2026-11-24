# AC-4 A-JOC spread panner optimization

The application now consumes published `baka-ac4-core = 0.2.2` from
crates.io with a locked checksum. The previously imported source directory is
excluded from the Cargo workspace; it remains as the frozen integration fixture
and provenance snapshot described below. No second decoder core is compiled.

## Scope

This change optimizes the dynamic-object speaker renderer imported from the
local `baka-ac4` repository. It does not change supported stream types, speaker
layouts, channel masks, downmix policy, PCM precision, loudness or decoder
selection. The upstream revision and imported file hashes are recorded in
`rust/crates/baka-ac4-core/UPSTREAM.json`.

For an object with spatial width, the original spread panner probes each axis
at 48 interior positions and six boundaries. Each probe searches the same
speaker geometry and allocates a gain vector. The optimized implementation
prepares each axis's neighbor table once and stores its probe gains in one
contiguous buffer. The weighted reduction reads those buffers in the original
order. Multiplication, exponentiation, probe, speaker, summation and normalization
order remain unchanged. The point-source and divergence paths are unchanged.

The 54 temporary probe vectors become three neighbor tables and three contiguous
gain buffers, reducing that part by 48 allocations per spread target. This is not
an allocation-free renderer: targets, geometry and other gain vectors still
allocate. A deterministic allocation upper bound guards against reintroducing
per-probe arrays. The final warmed single-object 7.1.4 fixture records 24
allocations per metadata update.

## Host measurements

Windows, Rust 1.100.0, upstream release profile (thin LTO, one codegen unit).
The manual benchmark compares the frozen original implementation with production
in one executable. Each sample evaluates 1,000 moving object targets; three
warmups precede seven samples with alternating measurement order.

| Layout | Width | Original median | Optimized median |
| --- | --- | ---: | ---: |
| Stereo | 0.2 on all axes | 4.734 ms | 3.798 ms |
| 5.1 | 0.2 on all axes | 8.324 ms | 6.246 ms |
| 7.1 | 0.2 on all axes | 11.523 ms | 8.069 ms |
| 5.1.4 | 0.2 on all axes | 14.558 ms | 10.221 ms |
| 7.1.4 | 0.2 on all axes | 17.829 ms | 12.166 ms |
| 7.1.4 | 0.73 / 0.21 / 0.49 | 17.776 ms | 12.141 ms |

These are panner-only host timings, not full decoder or device speedups. Point
targets retain the original path (7.1.4: 0.617 / 0.599 ms for 1,000 calls).
No timing threshold is asserted. Reproduce from the upstream checkout with:

```powershell
cargo test -p baka-ac4-core --release --lib spread_preparation_measurement -- --ignored --nocapture
```

## Equivalence and limitations

A frozen test-only copy of the prior panner compares `f64` gain bits across all
five layouts, all zone masks, both elevation settings, representative positions,
spread scale boundaries and divergence values. A separate axis test compares
speaker coordinates and positions immediately beside them. The unit point-source
and divergent-source algorithms remain unchanged. Tests retain gain energy,
speaker ordering, ramp history and invalid-input coverage.

No installed application library, APK or device session is changed by the source
update. Rebuilding the native library is required. Host gain equivalence and
timings do not establish perceptual correctness, real-time device speed, power
consumption, physical twelve-channel output or headphone spatial rendering.

Validation of the final upstream implementation: `cargo test -p baka-ac4-core
--release` passed 71 tests with one manual benchmark ignored, including the
default 20,000-iteration-per-phase robustness test. `cargo clippy -p
baka-ac4-core --lib --tests -- -D warnings` passed without warnings.

The application import pins upstream commit
`0630c661e11a2878b1d800f9566180a914c42bbb`. `python scripts/sync-ac4-core.py --check`
passes. Application-side validation with
`cargo test --manifest-path rust/Cargo.toml -p baka-proxy --lib --test ac4_packet_adapter ac4`
passed 10 tests across proxy and production packet adapter. Two external A-JOC
acceptance tests were ignored because their sample directory was not configured;
they are not claimed as verified for this change. These checks cover existing
PCM interleaving/reset behavior, MP4 edits and byte ranges, remote source headers,
lazy original-file reads and workspace revocation.

After switching to published 0.2.1, the same application test command with
`--locked` passed 10 tests with the same two external-sample tests ignored.
`cargo check --locked -p baka-ffi --target aarch64-linux-android` also passed
with the configured NDK 29 toolchain. The dependency tree resolves one registry
AC-4 core. The published upstream workspace passed 82 release tests (five
optional tests ignored) and strict Clippy. These are host/build checks; no new
APK or device validation was performed for the release switch.

## 2026-11-24 published fixed-band mapping update

Published core 0.2.2 additionally resolves the decorrelator's fixed 15-band map
through a compile-time 64-byte table, removing 128 binary searches per time slot.
Filter, transient-ducking and PCM arithmetic are unchanged. Upstream release
validation passed 83 workspace release tests (six optional/manual ignored),
strict Clippy and Cargo package verification. Bitwise stateful output comparisons
and host timing remain documented in the upstream PERFORMANCE.md. Host timing
does not establish whole-decoder or device performance.

Application validation with downloaded 0.2.2 and the updated lockfile:

- `cargo test --locked -p baka-ac4-core --lib fixed_band_map`: the bitwise
  reference test passed; the manual benchmark was ignored.
- `cargo test --locked -p baka-proxy --lib --test ac4_packet_adapter ac4`: ten
  passed. Two external A-JOC sample tests remain ignored because their local
  sample directory was not configured; they are not claimed as verified here.
- Android arm64 `baka-ffi` locked check passed with NDK 29/API 24 configured.
  The dependency tree contains one registry AC-4 core 0.2.2; the frozen source
  snapshot remains excluded. No APK/device acceptance was performed.
