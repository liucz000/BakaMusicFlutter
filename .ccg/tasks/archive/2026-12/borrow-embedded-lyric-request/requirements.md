# Scope

Remove the full JSON Value clone in embedded lyric export introduced by the post-0.6.0 semantic export work. Deserialize the typed model directly from the immutable caller request and borrow raw text for the synchronous serializer. Preserve exported ELRC/TTML bytes, selected content/timing, bounds validation and existing error diagnostics, including malformed requests. No download authorization or publication changes.

Use the frozen original implementation as a differential reference and compare Rust requested allocation bytes for realistic rich-word fixtures after warmup. Requested-byte totals are not peak RSS, C allocations or device latency. This improves the existing local/manual and download lyric export journey without adding product scope.

Complexity M, medium risk; local analysis/review and native tests only. External Claude remains disabled. No interface or user-visible behavior changes require README updates.
