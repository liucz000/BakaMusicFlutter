# Scope

Reuse the prepared point-query statement across existing at-most-64 metadata calls. Preserve the original SQL and per-ID read order, duplicate requests, omission of missing IDs, metadata/favorite/stale/availability fields, error behavior and 64-ID cap. Enable rusqlite's bounded connection-local statement cache; retain query plans rather than row results. No schema, write, authorization or public signature changes.

This serves complete local browsing and display-order playback acceptance. Compare actual SQLite results and errors to the frozen per-ID reader, including unusual IDs and malformed selected/unselected metadata. Verify data edits, schema reprepare, binding reset after errors and operation with cache capacity zero. Measure complete read/parse CPU time separately from device/disk latency. Local analysis/review only, with external Claude disabled.
