# Scope

Avoid transient timestamp and enhanced-LRC word-tag strings in the shared Rust lyric exporter. Format timestamps into the destination buffer, preserving numeric normalization, rounding/saturation, metadata, selection ordering and untimed prefix/suffix/fallback text. This serves existing playback companion and download/export paths; no format or interface expansion.

Compare exact full exported bytes against frozen original timestamp/word/ELRC formatting functions, including nonfinite/negative/very large clocks, Unicode, missing token matches, blank content and independent timing options. Warm both paths before counting Rust requested allocation bytes. Any CPU results must be labeled isolated host exporter measurements, not app/device latency.

Complexity M, medium risk. Local review and native regressions; external Claude remains disabled. No user-facing documentation change is needed for a behavior-preserving internal optimization.
