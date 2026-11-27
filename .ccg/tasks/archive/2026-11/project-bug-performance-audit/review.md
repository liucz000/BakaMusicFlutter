# Audit round: persistence and asynchronous entry points

This is a bounded cross-project audit round, not a claim that all possible defects are eliminated. The full Flutter suite, core/FFI tests and local cross-reviews cover library/history/statistics, plugins, playback/queue, downloads, backup/restore, preferences and shared UI. External Claude was not called.

## Confirmed changes

Canonical migration findings and measured identity-copy optimization are documented in CANONICAL_STORAGE.md and the associated migration task review.

Settings external backup confirmations previously left manual backup actions enabled; incoming files could be stranded while another import was busy, and leaving Settings could discard the rest of an already-drained batch. The common guard now includes external processing, resumes the inbox after completion (including manual restore), and returns the complete unhandled batch on disposal. New widget regressions reproduced the original failures and verify those journeys.

The plugin-network layout test expected retired tooltip labels. It now targets the actual network-settings and batch-management actions; layout/rotation/IME assertions remain intact.

## Tool limits and remaining candidates

- verify-quality scanned 433 Rust-crate source files: no blocking errors, 64 file-size warnings; these are review candidates, not confirmed bugs. It does not parse Dart.
- verify-security does not meaningfully scan Dart or Rust vulnerabilities (2 supported files under lib, 10 under Rust crates). Its empty findings are not a clean security audit. Manual review checked FFI allocation/free paths, bounded backup admission, source ownership, SQL parameter binding and durable rollback boundaries.
- verify-change omits Dart from code classification and reports inaccurate line totals. Git diff, analyzer, tests and manual ownership review supply the actual evidence.
- Library overview artwork fallback can issue a query per playlist and scan several bounded pages when no cover exists. Backup builds whole snapshots and uses synchronous codec calls. These are profiling candidates; no measured whole-app performance improvement is claimed.
- External plugin open-in handling has analogous inbox/disposal concerns and warrants its own reproduction; the completed backup fix is not proof that the plugin path is correct.
- Physical Android upgrades on older API levels, iOS linking/XCTest/device playback and device frame/memory/power measurements remain separate acceptance work.

## Final verification

Full Flutter: 2513 passed / 13 skipped. Analyzer: 0 errors / 0 warnings / 385 informational lints. Core Rust: 92 passed / 4 ignored; FFI: 456 passed / 17 ignored. Plugin-host workspace transport: 17 passed; proxy workspace streaming: 11 passed. Native check, Android ARM64 release build and both standalone exported symbols passed; Apple production inventory check covered 57 symbols. Three navigation suites and the final affected regressions passed (96 tests). No physical-device or Apple execution result.
