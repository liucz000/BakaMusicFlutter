# Review
Local independent code review found and resolved: scope statistics to matching track identities, preserve the displayed count snapshot for both playback paths, and use canonical-key parameter batches instead of platform SQLite JSON functions. Final review: no blockers. External Claude was not invoked under the user override.

# Validation
- cargo test -p baka-local-library: 120 passed, 2 manual performance tests ignored.
- cargo build -p baka-ffi: passed; refreshed ignored host DLL and exercised actual C ABI.
- Flutter local catalog, local track list, local library service and play-count integration: 48 passed.
- After final scope/snapshot/SQLite compatibility corrections: focused catalog and real-FFI integration suite: 11 passed, including >1000 requested IDs across query batches.
- Targeted Flutter analyze --no-fatal-infos: passed; existing Material import deprecation info only.
- git diff --check: passed for this change.
- verify-change helper could not run due to its CommonJS/ESM and relative shared-module environment; reviewed scope, documentation and tests manually.
- No device verification performed or APK requested.

# Scope and design
No new count store: reuse cumulative local-provider statistics, keep sorting in Rust, preserve stable ties and zero defaults. Shared preference and translations cover both local catalog entries. Existing UI design description updated in place. No new general spec necessary; leave concurrently edited specs untouched.
Pre-existing staged archive and concurrent wallpaper changes are excluded from this commit.
