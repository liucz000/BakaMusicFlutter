# PV audio analysis performance

## 2026-11-24: select the energy percentile without sorting the window

The native PCM analyzer refreshes its energy scale every 25 envelope frames
(about twice per second). It consumes only the 95th-percentile energy from its
window of up to 1,600 frames. `energy_p95` now selects that rank with
`select_nth_unstable_by` instead of sorting the whole window. An ordered-window
fast path preserves the existing inexpensive handling of silence and rising
envelopes. The copied scratch vector, percentile index, `f64::total_cmp` ordering,
empty-window default, and minimum scale are unchanged. Stored frame order and
PCM processing, beat estimation and rendered animation rules are unchanged.

Windows host, Rust 1.100.0, optimized standalone compilation of the production
module (`rustc --edition=2024 --test -O`): each timing includes copying the input
and selecting the percentile 10,000 times. Three warmups precede seven samples;
reference and production order alternates. The reference uses the previous full
sort implementation. Medians below are totals for 10,000 iterations, not a full
analyzer or device measurement.

| Window | Pattern | Full sort | Selection with ordered fast path |
| --- | --- | ---: | ---: |
| 25 | Mixed | 1.621 ms | 1.176 ms |
| 200 | Mixed | 16.072 ms | 2.971 ms |
| 1,600 | Mixed | 143.167 ms | 18.025 ms |
| 1,600 | Silence | 12.849 ms | 12.904 ms |
| 1,600 | Rising | 13.793 ms | 13.926 ms |

The mixed full-window percentile step takes about 87% less time in this host
fixture. Ordered inputs remain approximately equal; these timings do not imply
an equivalent improvement in total audio analysis, playback, battery use or FPS.
There is no timing assertion in automated tests.

Validation covers every window length from 0 through 1,600, sorted and reversed
inputs, duplicates, random floating-point bit patterns, signed zero, NaNs and
infinities. Percentiles match the original full sort bit for bit. A ring-buffer
test verifies the current window is used and retained frames remain unchanged.
Existing real PCM tests verify 120 BPM detection, silence, non-finite samples,
format changes and seeking. Validation of the final implementation:

- `cargo test --manifest-path rust/Cargo.toml -p baka-ffi realtime_pv --lib -- --test-threads=1`:
  30 passed, one manual benchmark ignored.
- `cargo clippy --manifest-path rust/Cargo.toml -p baka-ffi --lib --tests`:
  completed with existing warnings elsewhere; none reference the changed module.
- Targeted `rustfmt --check` and staged diff whitespace checks passed.
- Optimized standalone module tests: four passed, one manual benchmark ignored.

The manual benchmark is ignored by default. The recorded measurements used:

```powershell
rustc --edition=2024 --test -O rust/crates/baka-ffi/src/realtime_pv_audio.rs -o $env:TEMP/baka-pv-audio-test.exe
& $env:TEMP/baka-pv-audio-test.exe --ignored --nocapture
```

An initial full-crate release benchmark build was stopped after the optimized
standalone benchmark completed; no full-crate release benchmark result is claimed.

No native application library replacement, APK build or physical-device profiling
is included. Rebuild the application to include this native change.
