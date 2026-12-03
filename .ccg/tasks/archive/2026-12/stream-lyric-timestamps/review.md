# Local review

Shared enhanced-LRC serialization allocated a String for each timestamp, then another temporary String for each word tag before appending it to the line. Timestamp now stores the same normalized u64 milliseconds and implements Display into the destination formatter. Word tags, endpoints and untimed prefixes/suffixes write directly into the owned line String. Unmatched word text reuses its already-created line prefix instead of formatting it a second time.

The only production change is in the shared lyric exporter; its public signatures, selection behavior, formats and timeline calculations are preserved. String's fmt::Write implementation cannot fail, and the private Display wrapper only forwards integer formatting into that same destination. The existing infallible String-write unwrap convention is used. No cache, file I/O, dependency or runtime state is introduced.

## Findings

- Critical: none found in local review.
- Full-byte comparisons against frozen original ELRC functions cover 720 clock/text/token/legacy combinations, including NaN/infinity, signed zero, negative clocks, millisecond ties, minute/hour rollover, extreme saturation, Unicode, unmatched/empty tokens and untimed text. A further 264 selection/timing/metadata cases compare legacy, embedded and empty-document outputs.
- The original timestamp unit assertions now call to_string on the private Display wrapper. Their expected bytes are unchanged. Additional full-export comparisons test both native public export entrypoints.
- Test-only allocation instrumentation reuses the existing FFI support file through an explicit source path; this creates no production crate dependency.
- External Claude analysis/review was not invoked, per user override.
- README/DESIGN interfaces and responsibilities are unchanged; no public documentation edits or additional reusable spec rules are needed.

## Validation

- `cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --test lyric_timestamp_alloc -- --nocapture --test-threads=1`: 3 passed.
- `cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --lib lyric_native -- --test-threads=1`: 46 passed, 3 existing manual benchmarks ignored.
- `cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --test native_rich_lyrics --test desktop_lyric_parity --test amll_lyric -- --test-threads=1`: 16 passed, including actual plugin-boundary export and corpus comparisons.
- `cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib embedded_lyrics -- --test-threads=1`: 7 passed, including limits and real local/online C-ABI routing. Existing unused baka_reload_plugins test-build warning remains.
- 72 tests passed across these commands, with 3 manual benchmarks ignored. Scoped rustfmt and staged whitespace checks pass.
- verify-quality scanned 19 integration-test Rust files with zero errors/warnings and informational long-line messages. The added long diagnostic line was shortened. verify-change passes with its known +0/-0 counting limitation and generic README suggestion for a new test file; manual staged diff supplies the actual scope evidence.

## Requested allocation result

Debug host, prebuilt 120-line model with 12 words in each original and romanization track plus translations, using the same options and metadata. Both implementations are warmed before measuring. The frozen original and candidate produce identical complete bytes.

| Export contract | Original requested bytes | Direct writes | Reduction |
| --- | ---: | ---: | ---: |
| Embedded ELRC | 532,177 | 296,737 | 235,440 (44.2%) |
| Legacy/download ELRC | 532,177 | 296,737 | 235,440 (44.2%) |

These are current-thread cumulative Rust allocation/reallocation requests for export alone, not peak/live memory, RSS, parser work, CPU speedup or device latency. No device build or push was performed.

Implementation committed as `338a237`.
