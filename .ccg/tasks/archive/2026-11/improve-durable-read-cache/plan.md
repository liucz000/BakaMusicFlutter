# Plan

1. Parent owns read_cache.rs: separate retained entries from live admissions, bounded execution, stale/refresh semantics, seed hydration and publication fence; native regressions.
2. durable_store worker owns new read_store.rs: parameterized SQLite persistence, typed hashed keys, freshness, bounded durable bytes, account invalidation.
3. read_integration worker owns metadata_request.rs, remote_read.rs, lazy_plugin.rs: guarded hydration/publication and account invalidation. Both workers know shared APIs and may not spawn.
4. Parent integrates and adds real-host/SQLite regression tests in existing metadata_request_tests.rs, inspects revocation/auth failure handling and memory/disk fence ordering, runs relevant checks.
5. Review locally (Claude unavailable per explicit user override), commit only task changes, archive with validation and any learned spec conventions.

Completed: account/cache locking required the parent to move lyric request admission before Cache::join as well. Final production scope is the planned six native files plus that small shared-callsite guard; existing Flutter and queue edits were preserved.
