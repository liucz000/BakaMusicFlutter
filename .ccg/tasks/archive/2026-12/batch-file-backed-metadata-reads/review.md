# Local review

No Critical or Warning findings remain in the scoped change. External Claude
was not invoked, as required by the machine-wide user override.

The SQL remains constant, with IDs bound as data. Multi-ID input is serialized
as a JSON array and joined from json_each to indexed asset identity. Explicit
request ordinals preserve the caller's order and duplicates. Missing asset or
track rows are omitted as before; offline assets are not filtered. Reads do not
write, change schema or access original audio files.

Single-ID input retains a direct indexed query with no JSON serialization or
sort. Unique asset/track/metadata joins yield at most one result per requested
occurrence. The bounded cursor loop avoids an extra step for single-ID reads;
the empty request does not step the cursor. Both statement forms are cached,
and observed metadata is read fresh rather than retained across calls.

Native tests compare complete serialized values and error strings against the
frozen cached per-ID reader. Coverage includes randomized orders, 0/1/2/16/50/
63/64/65 IDs, repeated and missing IDs, quotes/backslashes/newlines/NUL strings,
cross-source identity, missing track and metadata rows, stale/favorite/available
flags, selected corrupt JSON and unselected corrupt payloads. Subsequent edits,
schema reprepare, statement-cache eviction and recovery after errors are covered.
The JSON bridge additionally exercises empty/single/multi/50/64 requests,
duplicates, omissions and rejection of 65 IDs through the actual native owner.

Tradeoff: multi-ID reads use a bounded request buffer and SQL sorting for at
most 64 rows. This may retain SQLite sort buffers in addition to output rows;
there is no claim of lower peak memory. One batch uses a single SQLite statement
snapshot instead of restarting the read for every ID. Existing playback snapshot
transactions and all write/availability policies remain unchanged.

# Validation

- `cargo test -p baka-local-library`: 113 passed; 2 manual timing tests ignored.
  Repeated with `--features serde_json/preserve_order`: 113 passed, 2 ignored.
- `cargo test -p baka-ffi local_library::tests --lib`: 16 passed. The pre-existing
  unused `baka_reload_plugins` warning remains; no new FFI warnings were added.
- `cargo clippy -p baka-local-library --all-targets --no-deps -- -D warnings`:
  passed. Replaced one existing test-only cloned singleton slice with from_ref.
  Repeated with `--features serde_json/preserve_order`: passed.
- `rustfmt --edition 2024 --config skip_children=true --check` on the three
  changed Rust files: passed. Package-wide baka-ffi formatting also reported
  existing unrelated formatting differences; those files were left untouched.
- `git diff --check`: passed.
- The verify-security scanner's file inventory excludes Rust and reported zero
  scanned files. Its output is not security evidence. Local SQL/input review
  and adversarial native comparisons above provide applicable verification.
- No Flutter test against an old DLL is claimed as validation of this change.
  The bridge tests compile and link the current Rust code. No APK/device build
  or Android profiling was performed; overall P0 device acceptance remains open.

# Release measurement

Command: `cargo test -p baka-local-library --features serde_json/preserve_order --release
metadata_statement_cpu_comparison -- --ignored --nocapture`.

Windows host, optimized workspace Release profile, with the production
serde_json/preserve_order feature enabled. Each database contains 130
indexed assets with parsed tags. Warm both readers, alternate execution order,
take seven samples of 300 calls per variant, and report each variant's median.
The baseline is the immediately preceding cached statement per ID. Times include
request preparation, query execution, metadata parsing, result allocation and
drop, excluding fixture construction. The file database uses the application's
normal Library::open policy and warmed SQLite/OS caches, not cold disk I/O.

| Database | IDs/call | Cached per-ID, 300 calls | Candidate, 300 calls |
| --- | ---: | ---: | ---: |
| Memory | 1 | 1.3159 ms | 1.2901 ms |
| Memory | 16 | 22.8489 ms | 20.6568 ms |
| Memory | 50 | 73.3495 ms | 64.1237 ms |
| Memory | 64 | 96.0057 ms | 84.0541 ms |
| File | 1 | 16.3831 ms | 15.2380 ms |
| File | 16 | 255.2143 ms | 36.1345 ms |
| File | 50 | 794.1280 ms | 83.4115 ms |
| File | 64 | 1039.5139 ms | 99.8291 ms |

The 50-ID file fixture is about 89.5% lower (about 9.5x throughput), while the
memory fixture is about 12.6% lower. This isolates host database-reader work;
it does not establish end-to-end UI, playback-start or Android latency gains.

The prior batch-local-metadata-reads archive records rejection of a JSON-table
prototype after an approximately 14% regression at 16 IDs in memory. That
archive remains unchanged. This version has a direct single-ID path, bounded
cursor stepping and output reservation, and is compared to the now-cached
baseline under both default and production feature configurations. The current
16-ID production-feature memory fixture improves about 9.6%; the added file
fixture establishes the larger benefit in the application's persisted-library
path. These results justify this separately recorded implementation without
rewriting the previous measurement or claiming a device result.

No listener behavior or authoring contract changed; README updates are not
needed. Existing spec guidance already requires preserving ordering, duplicates
and original diagnostics during query optimization, so no duplicate rule added.
