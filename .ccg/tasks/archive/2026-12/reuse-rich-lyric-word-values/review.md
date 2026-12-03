# Local review

Rich-line transport constructed a background's word JSON before checking containment, auxiliary fields, occupied slots or empty content. Rejected backgrounds reconstructed it in rich_line. Admitted backgrounds passed the already-owned Vec<Value> through json! again, serializing and cloning its nested Values.

Check inexpensive admission conditions first, then construct word Values only when needed. Move admitted Values directly into Value::Array. Exact token-text validation now consumes borrowed string prefixes rather than allocating a concatenated String. Rejected untimed/mismatched content can still be checked twice, but that check allocates no token-text buffer or word Values. Public interfaces, source ordering, alignment, millisecond rules and vocal/auxiliary data are unchanged.

## Findings

- Critical: none found in local review.
- Frozen-original comparisons cover 1,536 side/clock/auxiliary/token combinations through four source sequence shapes, including standalone, attached, repeated-background and latest/opposite-primary cases. Another 64 token/text pairs cover empty tokens, empty source/text, Unicode scalar boundaries, decomposed versus composed text, whitespace, NUL and incomplete content. Each comparison checks both full JSON Values and encoded byte order.
- Background word clocks remain usable independently of has_word_timeline. Some(empty translation) still blocks attachment, the first secondary slot remains exclusive, and independent or additional vocals remain full rows. Same-clock untimed backgrounds remain eligible; empty lyrics remain independent.
- Moving the owned Vec<Value> preserves its order and fields while removing a second serializer traversal. No borrowed result escapes and no mutable cache is introduced.
- No new user-facing feature/interface/documentation contract or additional reusable spec rule is introduced. README/DESIGN remain unchanged.
- External Claude was not invoked, per the user override.

## Validation

- `cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --test lyricon_alloc -- --nocapture --test-threads=1`: 3 passed.
- `cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --lib lyric_native -- --test-threads=1`: 46 passed, 3 existing manual benchmarks ignored.
- `cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --test native_rich_lyrics --test desktop_lyric_parity --test amll_lyric -- --test-threads=1`: 16 passed, including actual plugin-boundary rich-line output.
- Scoped rustfmt and staged whitespace checks pass. verify-quality scanned 20 Rust integration-test files with zero errors/warnings; informational long-line messages are not failures. verify-change passes with its known +0/-0 counting limitation and generic suggestion to update README for an internal test addition. Manual staged diff is authoritative.

## Requested allocation comparison

Debug host executable, prebuilt model with 120 primary/background groups and 12 words per background. Both paths warmed before current-thread requested Rust allocation/reallocation bytes are counted. Frozen original and candidate return equal complete JSON and encoded bytes.

| Scenario | Original bytes | Candidate bytes | Saved bytes |
| --- | ---: | ---: | ---: |
| Contained, admitted background | 2,143,920 | 1,107,360 | 1,036,560 (48.3%) |
| Background has translation | 3,261,240 | 2,187,480 | 1,073,760 (32.9%) |
| Background extends beyond parent | 3,260,040 | 2,186,280 | 1,073,760 (32.9%) |
| Second background after occupied slot | 5,316,960 | 3,206,640 | 2,110,320 (39.7%) |

The occupied case has two backgrounds per primary. These sums do not measure live/peak memory, RSS, C heaps, CPU speedup or device latency. No device build or push was performed.

Local consumer validation: `cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib local_library::lyrics -- --test-threads=1`: 15 passed, 2 optional sample/manual benchmark tests ignored. Total across the four commands: 80 passed, 5 ignored. The existing unused baka_reload_plugins test-build warning remains.

Implementation committed as `2a6ef1a`.
