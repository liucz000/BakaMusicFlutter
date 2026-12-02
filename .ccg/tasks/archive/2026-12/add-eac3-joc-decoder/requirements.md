# Native decoder requirements

Support supported E-AC-3 and JOC media in the existing playback pipeline using Rust. Preserve ordinary discrete layouts and reconstruct supported JOC to explicit 7.1.4 PCM. Use immutable open-source dependencies and retain required attribution. Keep AAC, ALAC, AC-4/A-JOC and unrelated quality fallbacks working; quality labels alone are not codec evidence.

Retain original encoded downloads, scoped source authorization, cancellation, bounded buffers and exact HTTP byte ranges. Validate synthetic ordinary PCM against an independent reference and JOC container output against core output. Use authorized local acceptance media without committing audio, URLs, credentials or raw device logs.

E-AC-3 JOC and AC-4 A-JOC are separate tools. Existing AC-4 support remains separate. Unsupported profiles must fail visibly rather than silently stripping objects. Device decoding is separate from verified physical output or listening quality.
