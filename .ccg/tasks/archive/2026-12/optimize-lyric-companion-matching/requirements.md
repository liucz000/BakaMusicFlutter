# Scope

Review changes since release b96e097 (0.6.0), preserving completed startup optimizations. Optimize the repeated export and normalization in local lyric companion matching added by 2262927, shared by directory and Android document reads. This serves the existing original-file lyric playback journey; no new product scope.

Preserve structured-tag eligibility, stable rank/ties, exact body whitespace, recognized metadata filtering, edited-sidecar authority and unrelated-tag exclusion. No persistent cache or source writes. Compare against the original implementation with synthetic multi-tag documents and existing real-tag regressions. Report host CPU measurements separately from device latency.

Local analysis/review only: external Claude is disabled by user instruction. No public documentation change is required for an internal behavior-preserving optimization.
