# Canonical entity persistence

Current music snapshots contain one flat identity: `{providerId, kind: "music", id, ...metadata}`. Numeric `7` and string `"7"` remain distinct; safe integral JSON numbers normalize to integers. Root identity is authoritative. Nested provider data is opaque, including nested fields called `platform`, `providerId` or `id`.

Collection ownership uses `ownerId` and SQL `owner_id`. A locally owned imported playlist can retain remote collection metadata and import sources; remote provenance must not be compared with local SQL ownership. The internal `__local_library__` provider is separate from public plugin package IDs and original asset IDs. Public V2 plugin validation remains strict.

## Durable boundaries

| Surface | Current version and behavior |
| --- | --- |
| Library | Schema 7; `provider_id` for favorites, history, listening statistics and playlist members; `owner_id` for collections. |
| Queue drafts | Snapshot 2; flat tracks and canonical lyric/artwork override identities in active and inactive workspaces. Original checkpoints are consulted before canonical rewrites invalidate them. |
| Downloads | Metadata snapshot 2; transactional rewrite preserves job/file IDs, generations, counters and existing files. Existing credential exclusions remain at admission. |
| Saved selections/order | Version 2; typed collection/member IDs, explicit current values take precedence over retained legacy keys. |
| Portable backup | Version 5; V1–V4 readers convert known roots once. Contradictory aliases fail; V5 rejects legacy aliases. |

Rust owns snapshot validation, legacy normalization, backup conversion and native queue/download migration. Dart exposes canonical models and coordinates SQLite/UI work. Standalone codecs avoid starting a second engine or writer while the library upgrade transaction is active.

## Upgrade and recovery

Library upgrades preserve original rows in `canonical_storage_migration_backup`, including timestamps, statistics, order and provenance. Invalid/conflicting records retain a recovery reason and leave active tables; original files are not deleted. Exact typed duplicates can coalesce legacy counters and membership once within the same transaction. An interrupted upgrade rolls back both schema/data and recovery records and can retry safely.

Column changes rebuild tables in the existing upgrade transaction. They preserve rowids, indexes, triggers, default SQL strings and AUTOINCREMENT high-water marks. This avoids depending on `RENAME COLUMN`, unavailable in older supported Android system SQLite versions. See [SQLite ALTER TABLE](https://www.sqlite.org/lang_altertable.html) and [Android SQLite versions](https://developer.android.com/reference/android/database/sqlite/package-summary).

Legacy aliases remain only in explicit readers/recovery evidence. Operating-system platform APIs, display terminology and the existing download filename placeholder `{platform}` are separate contracts. No application `Track.platform` compatibility getter remains.

## Validation and limits

The supplied private V4 backup converted 2 sheets / 75 songs to V5, preserving typed IDs and provider metadata. Its contents are not tracked. Regression fixtures cover genuine schema upgrades, transaction rollback/retry, local asset-only records, remote import provenance, conflicting identities, current-format rejection and both queue drafts. Actual Settings local/WebDAV export tests use file I/O and a loopback server.

The standalone codec exports are included in the 57-symbol Apple inventory and the built Android ARM64 shared library. Host tests and Android symbol inspection do not establish Apple linking, XCTest, physical-device upgrade/playback or device performance. Pending iOS parity and free-account signing/renewal gates remain open.

Identity extraction now validates borrowed fields rather than cloning complete metadata. A paired Windows debug measurement with equal output vectors and seven alternating samples measured 50,000 identities at 142.408 ms (clone) versus 49.828 ms (borrowed). This measures identity extraction, not whole-app startup, frame time or memory. Reproduce with `cargo test -p baka-core entity_identity_borrowing_measurement -- --ignored --nocapture` from `rust`.

Final host verification: full Flutter 2513 passed / 13 skipped; analyzer 0 errors / 0 warnings (385 informational lints); Rust core 92 passed / 4 ignored, FFI 456 passed / 17 ignored, plugin-host transport 17 passed and proxy streaming 11 passed. The final 96-test integration/navigation run also passed.
