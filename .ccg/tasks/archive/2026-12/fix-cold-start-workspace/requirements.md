# Requirements

- Resolve intermittent workspace failure after cold starts and upgrades, without changing saved workspace preferences, queue drafts or local sources.
- Supplied diagnostics repeatedly identify MissingPluginException for downloadStorageInfo during online download-producer startup; runtime cleanup succeeds and falls back to local. This explains the empty local entry without establishing data loss.
- Keep read-only storage metadata available before any Activity; keep interactive document operations on the Activity channel.
- Preserve storage permission checks, original-file indexing and failure propagation.
- Verify directory selection, native path contracts, workspace fallback and download startup. Host checks and compiled instrumentation do not establish device cold-start/upgrade proof.
- External Claude calls are explicitly disabled on this machine.
