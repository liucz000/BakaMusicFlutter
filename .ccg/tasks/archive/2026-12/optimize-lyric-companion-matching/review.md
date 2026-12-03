# Local review

Reviewed the post-0.6.0 commit sequence from b96e097 through a87ceb2. Existing startup improvements af12101, 73716a6, b75bf92 and 07127d8 are baseline behavior. Selected a new cost in 2262927: rich embedded/companion matching exports already-tested candidates again after the first match, repeatedly normalizes the sidecar, and constructs up to four metadata-prefix Strings per nonblank line per normalization.

Production now evaluates each structured candidate once and compares borrowed, filtered line iterators. No new persistent cache or source mutation. Both directory and tree-document reads use this helper. Empty sidecar sets still return all valid embedded candidates directly. Unmatched sidecars retain authority. Filter order, original nonblank whitespace, case-sensitive recognized metadata headers, stable candidate order, rank/ties and exclusion of unrelated rich tags remain intact.

## Findings

- Critical: none found in local review.
- Warning: no device timing, RSS, energy or audio-output proof; isolated synthetic CPU measurements do not establish those outcomes.
- Info: the original Windows test-build unused `baka_reload_plugins` warning remains.
- Info: verify-quality scanned 13 Rust files and reported four existing oversized-file warnings. No scope expansion to address unrelated files.
- Info: skill scripts initially failed under the machine's parent `type: module` package. Executed their unchanged source with a process-local CommonJS loader instead. verify-change passed but reported +0/-0 despite actual Git changes; its line-count/doc-existence heuristics are not authoritative. Manual staged diff, rustfmt and native regression results are the primary evidence. Internal test-only additions do not require user-facing README changes.
- External Claude analysis/review was not invoked, per the machine-wide user override.

## Validation

- Debug `cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib local_library:: -- --test-threads=1`: 73 passed, 2 ignored (optional external sample and explicit CPU comparison).
- Differential tests compare exact candidate raw text, parsed rich models and chosen source for 42 combinations of sidecars/tag sets, including mixed plain/matching/unrelated structured tags and reversed tag order. Normalization equivalence covers 324 input pairs, including CRLF, blank lines, Unicode, case, unknown/incomplete metadata, text whitespace and timing edits.
- Scoped rustfmt and staged whitespace checks passed.

## Release CPU comparison

`cargo test --manifest-path rust/Cargo.toml -p baka-ffi --release --lib companion_matching_cpu_comparison -- --ignored --nocapture --test-threads=1`: passed. Original and candidate run in the same executable with warmup, five batches per path and alternating execution order. Each batch includes parsing and selecting 100 synthetic 300-line documents with four embedded tags; no disk or device I/O is measured.

| Scenario | Original median | Candidate median | Reduction |
| --- | ---: | ---: | ---: |
| Generated companion matches | 673.3484 ms | 568.1172 ms | 15.6% |
| Companion text edited | 603.6051 ms | 552.7382 ms | 8.4% |

These are medians of whole batches, not tail latencies or app-wide speedups. Parsing remains part of the measured cost. No measured RSS/allocation-byte reduction is claimed. Release dependency compilation and LTO took 7m41s; the benchmark itself took 14.32s.

No additional reusable spec rule is needed; existing behavior-preservation and semantic-companion conventions cover this change.

Release lyric regression run: 15 passed, 2 deliberately ignored (same fixtures as the debug scope, not additional distinct tests). Implementation committed as `28de8b2`. No push or device build was performed.
