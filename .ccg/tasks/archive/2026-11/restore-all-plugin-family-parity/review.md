# Cross-repository completion review

Reviewed 121 internal and 109 public callable exports against each family's own V1 baseline. See docs/design/plugin-v2/ALL_PROVIDER_PARITY_RESTORATION.md and the corresponding archived tasks in LyraMesh and baka-plugins.

Repair commits: LyraMesh f264c41 and baka-plugins d236761, both pushed. Internal tests: 269 Node passed; Rust 342 passed, 32 ignored; fmt/check/clippy passed. Public tests: 180 passed, 24 optional bundle tests skipped, 0 failed. Independent local cross-review completed; external Claude prohibited by the user and not invoked.

Published all seven shared templates through the admin template API on 2026-11-28. Four production origins passed health/readiness checks, 44 personalized distribution downloads matched their rendered bytes and SHA-256, and seven downloaded variants loaded in the real lean QuickJS host. All three temporary verification credentials were deleted. The server binary remains at 414862a; no service restart was needed. Soda-K raw-template readback and local rendered-host checks passed; its owner-only personalized download was not exercised.

Public Vercel versions verified; Netlify mirror remains on previous versions at verification time. Version carry rule recorded as 1.0.9 -> 1.1.0. No client application code belongs to this task. Other concurrent client UI/migration edits are excluded from its commits.
