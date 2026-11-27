# Private download ledger

`download_coordinator.rs` owns validated commands, identities, scheduler claims,
CAS mutations, generation fences, event deduplication and legacy mappings.
This module opens the private SQLite database and its versioned `dl2_` tables.
`dl2_artifact_cleanup` retains audio artifact retirement intents across failures
and task deletion; cleanup runs after the accepting transaction commits.
Connections remain cached across progress events and close only after writers
drain. The JSON C ABI is `baka_download_coordinator`.

See [DESIGN.md](DESIGN.md). Validation from `rust/`:
`cargo test -p baka-ffi --lib download_coordinator`.
