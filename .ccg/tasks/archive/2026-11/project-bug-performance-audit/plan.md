# Audit plan

1. Complete canonical identity integration and resolve full-suite failures, distinguishing stale fixtures from production regressions. Keep genuine legacy migration fixtures.
2. Lead inspects backup/restore concurrency, native codec limits and FFI lifecycle. Storage worker measures identity validation/allocation and reviews library history/statistics. Native worker reviews current-command admission, queued ownership, download boundaries and cancellation. App worker reviews preferences, model ingress, shared UI and asynchronous state.
3. Once implementations stabilize, cross-review another worker's changes. Findings must name trigger, impact, evidence and disposition; fix critical findings and add targeted regression tests.
4. Run Rust suites, host rebuild, Flutter full suite and required navigation regressions serially. Check analyzer, exported Android symbols and Apple generated ABI inventory. Run quality/security/change tools, documenting their language limitations.
5. Record verified fixes, measured results, remaining candidates and device evidence gaps in review documentation. Inspect staging, create atomic commits, update task status and archive completed work. Do not push.
