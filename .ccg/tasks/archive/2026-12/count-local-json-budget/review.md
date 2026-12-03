# Local review

Budget-only checks encoded complete JSON values into temporary Vec<u8> buffers and discarded them after reading len(). A private checked counting writer now receives the same serde_json serializer output for the complete browse index, displayed-scope playback entries and collection overview entries. It retains no encoded bytes. All existing count/size predicates, errors, SQL parameters, transaction boundaries and result construction remain unchanged.

## Findings

- Critical: none found in local review. Conservatively high-risk classification reflects the database read/budget path; no database write/schema/authorization change was made.
- The counter adds actual serialized UTF-8 byte slices with checked_add, reports full writes and preserves serialization failures through the existing Error::Json conversion. It does not stop early, change validation order or approximate bytes from character counts.
- Exact-size tests compare the normal serializer for null/booleans/numbers, nested values, Unicode, controls, backslashes and quotes. String encodings at 8 MiB minus one byte, exactly 8 MiB and plus one byte retain the same strict-greater rejection predicate. Unsupported map keys and a deliberately failing Serialize implementation retain original errors.
- Frozen current index/playback functions retain the preceding row-move optimization, so the new full-snapshot allocation result is incremental to that baseline. Actual SQLite fixtures compare scope results, missing sources, favorites, Chinese search, artist selection, offline skips, order and encoded output bytes.
- Public interfaces, README/DESIGN contracts and dependencies are unchanged. Existing behavior-preservation and byte-budget conventions cover the change; no additional spec rule is needed.
- External Claude analysis/review was not invoked, per the user override.

## Validation

- Focus `cargo test --manifest-path rust/Cargo.toml -p baka-local-library --features serde_json/preserve_order --lib alphabetic::ownership_tests -- --nocapture --test-threads=1`: 5 passed (includes two earlier ownership scenarios).
- Full `cargo test --manifest-path rust/Cargo.toml -p baka-local-library --features serde_json/preserve_order --lib -- --test-threads=1`: 103 passed, 1 existing manual benchmark ignored. This includes the focus tests, complete browsing/playback budget rejection and recovery, collections, source visibility, offline identity, search and migration regressions.
- Scoped rustfmt and staged whitespace checks pass. verify-change passes with its known +0/-0 counting limitation; manual staged diff is authoritative. verify-quality scanned 18 source files with zero errors and six existing oversized-file warnings; no additional file crossed its length threshold.

## Requested allocation measurements

Current-thread cumulative Rust allocation/reallocation requests after warming both implementations. Fixture construction and verification encodings are excluded.

| Measurement | Current baseline bytes | Counted bytes | Saved bytes |
| --- | ---: | ---: | ---: |
| Budget check of 1 MiB JSON value | 3,145,883 | 0 | 3,145,883 |
| Complete displayed-scope snapshot of 1,000 tracks | 11,285,159 | 9,864,999 | 1,420,160 (12.6%) |

The full snapshot includes identical SQLite reads, index preparation, metadata parsing, byte checks and returned Value construction. The older index ownership comparison also now reports 4,017,142 versus 1,788,006 bytes; that older original includes previous cloning and is not the baseline for this commit's incremental result.

These totals are not live/peak memory, SQLite C heap usage, CPU speedup or device latency. No device build or push was performed.

Implementation committed as `f86d499`.
