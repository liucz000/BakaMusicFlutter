# Plan

1. Implement V2 manifest validation, grouped dispatch, native adapter for current callers and isolated SDK in baka-plugin-host. Preserve legacy paths.
2. Integrate manifest identity and metadata with FFI activation, lazy snapshots and Flutter catalog. Preserve atomic independent update and rollback.
3. Produce a complete specification, types, runnable template and conformance checker covering all feature families. Inventory accessible provider sources; distinguish templates from migrated production providers.
4. Run targeted Rust and Flutter checks, review changes locally, resolve issues, document actual limits, archive and commit coherent changes.

Ownership: runtime worker owns baka-plugin-host; integration worker owns baka-ffi; authoring worker owns plugins/v2 and new docs/spec; root owns Flutter integration, task records and proposal decisions. No external Claude.
