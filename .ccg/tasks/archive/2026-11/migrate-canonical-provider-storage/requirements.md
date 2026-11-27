# Complete canonical entity storage

The user rejected retaining the old application storage model after the V2 plugin migration and explicitly included recent plays and other persistent surfaces. Complete the application model, database, queues, downloads, per-entity preferences and backup identity migration; do not describe a partial cutover as complete.

## Required behavior

- Current music/entity snapshots have one flat canonical identity: `providerId`, `kind`, typed `id`, plus provider metadata. Never write the root legacy `platform` alias alongside it.
- Rename application entity ownership APIs; do not retain a `Track.platform` compatibility getter. OS platform fields and collection ownership namespaces are distinct.
- Use a versioned, transactional library schema upgrade covering favorites, playlists/members, recent history and listening stats. Retain counts, timestamps, manual/import provenance, custom order and typed IDs.
- Move active/inactive queue drafts, lyric sources/offsets and artwork overrides to an explicit current snapshot version; retain progress/checkpoint semantics. Legacy decoding is confined to versioned readers.
- Keep the already canonical native download entity/job identity; migrate any legacy metadata snapshots without dropping provider fields or changing durable job IDs.
- Version per-entity saved selections/order. Current identity keys preserve kind and numeric/string ID types. Preserve legacy input for recovery where its former stringification is ambiguous.
- Emit a new backup version with canonical identity, preserve V1-V4 read compatibility, reject conflicting aliases rather than silently reassign ownership, retain unknown provider data and import provenance.
- Never recursively rewrite similarly named keys inside opaque provider-owned metadata. No guessed provider-family conversion or automatic successor selection.
- Native Rust owns new identity/normalization and migration logic where applicable; Flutter owns UI and thin persistence/bridge orchestration.
- Preserve reserved application-local namespaces without relaxing the strict public plugin package contract or changing Android original-file policy.
- No credentials or private input backup content in repository artifacts. No external Claude calls, per the machine-wide user override.

## Evidence so far

The supplied V4 backup contains 2 sheets and 75 song records; 39 duplicate `providerId` and `platform` with equal values, and 36 have only `platform`. Existing V4 parsing drops provider-only songs and accepts contradictory aliases. Existing 11 backup codec tests pass; this does not establish the new migration.
