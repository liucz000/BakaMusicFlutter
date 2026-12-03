# Local review

The complete local browse index cloned every title into a separate Vec<String>, cloned every sorted row into a temporary Vec<Value>, and serialized that Vec again through json! to build the returned object. Borrow titles only while computing the native permutation, then move each owned row into its final Value::Array. Move section values into the final object as well.

The public order(&[String]) signature remains unchanged and delegates to the same key/sort implementation over borrowed text. The SQL statement, bound parameters, visibility and filter semantics, count/byte validation and database state are unchanged. No new query, schema, write, authorization or original-file operation is introduced. The task is conservatively marked high risk because it sits in the database read path; review is local under the explicit external-Claude prohibition.

## Findings

- Critical: none found in local review.
- The native sort generates a unique dense permutation; each owned row is taken once. Tests assert complete equality against the frozen clone-based implementation plus nonnull/unique entries. All temporary title borrows end before row movement, and returned Values remain valid after the database owner is dropped.
- Actual in-memory SQLite fixture comparison covers empty libraries and 16 source/favorite/artist/album/folder/query/wrong-type scopes before and after marking a source offline. Includes Chinese simplified/traditional search, Unicode and duplicate labels, filename fallback, invalid query errors and exact encoded object ordering.
- Production-like serde_json/preserve_order is explicitly enabled in tests so direct object construction cannot hide field-order changes behind sorted maps.
- Existing count and encoded-size guards remain before ownership changes. Full library regressions cover original visibility, identities, pagination, display-order playback and budget failures.
- External Claude analysis/review was not invoked. No public documentation update or additional reusable spec rule is needed for this internal behavior-preserving change.

## Validation

- `cargo test --manifest-path rust/Cargo.toml -p baka-local-library --features serde_json/preserve_order --lib alphabetic -- --nocapture --test-threads=1`: 5 passed, 1 existing manual benchmark ignored.
- Complete `cargo test --manifest-path rust/Cargo.toml -p baka-local-library --features serde_json/preserve_order --lib -- --test-threads=1`: 100 passed, 1 existing manual benchmark ignored. The focus tests are included in that total.
- Scoped rustfmt and staged whitespace checks pass. verify-quality scanned 18 Rust source files with no errors and six existing oversized-file warnings outside the changed module. verify-change passes with its known +0/-0 counting limitation and generic suggestion to update README for an internal test addition; manual staged diff supplies actual scope evidence.

## Allocation result

Prebuilt in-memory SQLite library with 1,000 indexed songs, Unicode/duplicate labels and favorites. Both original and candidate complete browse reads are warmed before measuring, including the same SQL results, size validation, alphabetical sorting and output assembly. Fixture construction and final encoding for assertions are excluded.

| Original requested Rust bytes | Candidate requested Rust bytes | Saved bytes |
| ---: | ---: | ---: |
| 4,017,142 | 2,312,166 | 1,704,976 (42.4%) |

These are current-thread cumulative allocation/reallocation requests, not peak/live memory, SQLite C heap usage, CPU speedup, on-disk query latency or device/UI performance. No cache, device build or push was introduced.

Caller regression: `cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib collection_order -- --test-threads=1`: 4 passed, 1 manual benchmark ignored. The original public order interface compiles unchanged; the existing unused baka_reload_plugins test-build warning remains. Total distinct passes across the full library and caller runs: 104, with 2 manual benchmarks ignored.

Implementation committed as `83c2121`.
