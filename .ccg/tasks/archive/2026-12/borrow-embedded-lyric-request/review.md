# Local review

The synchronous embedded lyric serializer cloned the entire JSON request before constructing its typed model. Deserialize directly from `&Value` and borrow `raw` with `#[serde(borrow)] Cow<str>`. The typed lines/output remain owned. No borrow escapes the call, and the original caller Value remains reusable. No changes to formatting strategies, bounds validation, error prefix, download ownership or file publication.

## Compatibility and findings

- Critical: none found in the final local review.
- A direct `&str` prototype failed the frozen-original differential test for null `raw`: Serde changed `expected a string` to `expected a borrowed string`. Borrowed Cow retains the original String diagnostic contract; the full comparison now passes. Added this nonobvious rule to the existing request-borrowing spec section.
- 48 valid format/order/timing combinations and 91 mixed edge fixtures compare exact output or error strings against the frozen original serializer. Covers null/wrong field types, absent fields, struct sequence input, unknown fields, defaults and duplicate/invalid/empty selections. Existing oversized-document and rich semantic tests also pass.
- The integration harness compiles the production serializer source with the same Cargo dependency features and uses the existing thread-local Rust requested-byte counter. A separate real C-ABI regression confirms routing in local and online workspaces.
- No external Claude analysis/review was invoked, per user instruction.
- Public behavior, API and dependencies are unchanged; no README change is required.

## Validation

- `cargo test --manifest-path rust/Cargo.toml -p baka-ffi --test embedded_lyric_request_alloc -- --nocapture --test-threads=1`: 9 passed. Includes six existing serializer tests and three new differential/allocation tests.
- `cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib embedded_lyrics -- --test-threads=1`: 7 passed, including the same six serializer tests and one actual C-ABI test. There are 10 distinct test scenarios across these two invocations, not 16.
- Scoped rustfmt and staged whitespace checks pass. Existing test-build unused `baka_reload_plugins` warning remains.
- verify-change passes with its known +0/-0 counting limitation; its generic suggestion to update README for a new internal test file is not applicable. Manual staged diff is authoritative. verify-quality scanned four Rust integration-test files with zero errors/warnings; existing long-line info messages were outside this change, and new long lines were shortened before the final scan.

## Allocation comparison

Debug host executable, same frozen original and candidate implementation, prebuilt input and both paths warmed before measurement. Counts sum requested Rust allocation/reallocation sizes on the current thread, including output serialization and readback validation, but excluding fixture construction.

| Fixture | Original requested bytes | Candidate requested bytes | Saved bytes |
| --- | ---: | ---: | ---: |
| 120 rich lines, ELRC | 7,547,085 | 2,749,260 | 4,797,825 |
| 120 rich lines, TTML | 33,502,334 | 28,704,509 | 4,797,825 |
| 120 rich lines, complex TTML | 33,502,413 | 28,704,581 | 4,797,832 |
| One repaired line, 1 MiB raw text | 1,080,998 | 30,578 | 1,050,420 |

The rich fixture includes original/romanization word clocks, ruby, word readings, translation and vocal flags. Its raw TTML has 395,216 bytes. Large-raw coverage verifies that serialization still follows the repaired model, not the original text.

These totals do not measure live/peak memory, RSS, C heaps, CPU speedup or device latency. No APK/device claim is made. No persistent cache or retained capacity was introduced.

Implementation committed as `3b7e9d5`. No push performed.
