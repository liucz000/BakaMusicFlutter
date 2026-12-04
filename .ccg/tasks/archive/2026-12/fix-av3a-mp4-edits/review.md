# Review

Confirmed device evidence: eight iOS6022 Pro preparations fail with the exact
allowlisted av3a_edits_unsupported code. Prior blanket edts rejection is the
identified admission blocker. No changes to other codec policies are required.

Implementation maps bounded rate-1 v0/v1 presentation edits from selected AV3A
sound-track metadata to WAV frames. Movie and media clocks convert separately;
cumulative duration rounding avoids drift, final EOF overrun is bounded to half
a movie tick. Trimmed and repeated spans reconstruct coded history; pure gap
ranges emit bounded silence without media reads. Unsupported rates, malformed
metadata, nonzero initial DTS and inconsistent coded timelines fail explicitly.

Independent local review: no remaining Critical/Warning. The initial independent
media-timescale Warning was fixed with checked u128 conversion and clock-ratio
regressions. Static diagnostic code additions expose no raw provider text.
External Claude was not invoked.

Focused native validation: 14 passed, 1 optional corpus ignore. Explicit real
edited/fragmented/hybrid corpus acceptance passes in 2.98s, matching independent
prefix PCM and actual edited-file WAV length/EOF behavior. Full raw elementary
indexing is slow in debug and remains a separate existing performance limitation.
These host checks do not establish Apple compilation or repaired-device output.
Final full proxy regression passes 166 tests with 12 explicit external/manual
ignores. FFI diagnostic allowlist/redaction unit passes; FFI symbol check passes
61. Scoped Clippy succeeds with only two existing collapsible-if warnings;
format/whitespace checks pass. The new timeline quality scan reports no issues.
Build version advances to 0.6.2+6032 for the existing iOS-only repair/test flow;
Android is not dispatched. Apple compilation and device output remain pending.
